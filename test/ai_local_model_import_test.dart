import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/domain/gguf_metadata.dart';
import 'package:taskflow/features/ai_local/domain/model_import_check.dart';

/// 合成 GGUF 构造器。
///
/// 用字节拼一个最小合法文件头，不依赖任何真实模型权重——
/// 这些测试必须在没有 `D:\ai-models` 的机器上也能绿。
class _GgufBuilder {
  final BytesBuilder _body = BytesBuilder();

  void u8(int v) => _body.addByte(v);

  void u32(int v) {
    final ByteData d = ByteData(4)..setUint32(0, v, Endian.little);
    _body.add(d.buffer.asUint8List());
  }

  void u64(int v) {
    final ByteData d = ByteData(8)..setUint64(0, v, Endian.little);
    _body.add(d.buffer.asUint8List());
  }

  void str(String s) {
    final List<int> bytes = utf8.encode(s);
    u64(bytes.length);
    _body.add(bytes);
  }

  void head({int version = 3, int tensorCount = 0, required int metadataCount}) {
    u8(0x47);
    u8(0x47);
    u8(0x55);
    u8(0x46);
    u32(version);
    u64(tensorCount);
    u64(metadataCount);
  }

  void kvString(String key, String value) {
    str(key);
    u32(8);
    str(value);
  }

  void kvUint32(String key, int value) {
    str(key);
    u32(4);
    u32(value);
  }

  /// 写一个数组的开头（元素类型 + 数量），之后由调用方自己塞元素。
  void kvArrayHead(String key, int elementType, int count) {
    str(key);
    u32(9);
    u32(elementType);
    u64(count);
  }

  Uint8List build() => _body.toBytes();
}

/// 标准三字段模型：架构 + 名称 + 上下文长度。
Uint8List _standardGguf({int version = 3}) {
  final _GgufBuilder b = _GgufBuilder();
  b.head(version: version, metadataCount: 3);
  b.kvString('general.architecture', 'qwen35');
  b.kvString('general.name', 'Qwen3.5 2B');
  b.kvUint32('qwen35.context_length', 32768);
  return b.build();
}

Future<File> _tempFile(String name, List<int> bytes) async {
  final Directory dir = await Directory.systemTemp.createTemp('gguf_test_');
  final File f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(bytes);
  addTearDown(() async {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });
  return f;
}

void main() {
  group('GgufReader 解析文件头', () {
    test('合法 GGUF 读出架构、名称、上下文长度', () {
      final GgufMetadata m = GgufReader.readBytes(_standardGguf());
      expect(m.version, 3);
      expect(m.architecture, 'qwen35');
      expect(m.name, 'Qwen3.5 2B');
      expect(m.contextLength, 32768);
      expect(m.summary, contains('qwen35'));
    });

    test('GGUF v2 也接受（老转换产物仍是 v2）', () {
      final GgufMetadata m = GgufReader.readBytes(_standardGguf(version: 2));
      expect(m.version, 2);
      expect(m.architecture, 'qwen35');
    });

    test('前四字节不是 GGUF → badMagic', () {
      final Uint8List bytes = Uint8List.fromList(<int>[
        0x50, 0x4b, 0x03, 0x04, // "PK\x03\x04"，即一个 zip
        ...List<int>.filled(64, 0),
      ]);
      expect(
        () => GgufReader.readBytes(bytes),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.badMagic,
        )),
      );
    });

    test('版本 4 → unsupportedVersion', () {
      final _GgufBuilder b = _GgufBuilder();
      b.head(version: 4, metadataCount: 1);
      b.kvString('general.architecture', 'qwen35');
      expect(
        () => GgufReader.readBytes(b.build()),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.unsupportedVersion,
        )),
      );
    });

    test('文件不足 4 字节 → truncated', () {
      expect(
        () => GgufReader.readBytes(Uint8List.fromList(<int>[0x47, 0x47])),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.truncated,
        )),
      );
    });

    test('元数据在写到架构字段前就断了 → truncated（判为损坏，不是"没有架构"）', () {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 2);
      b.kvString('general.name', 'Broken');
      final Uint8List bytes = b.build();
      // 砍掉尾部 9 字节：下一条字符串的「长度字段」（8 字节 u64）读不全，
      // 得到 truncated 而不是"长度荒谬"——两种都算损坏，但要分别验证。
      final Uint8List cut = Uint8List.sublistView(bytes, 0, bytes.length - 9);
      expect(
        () => GgufReader.readBytes(Uint8List.fromList(cut)),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.truncated,
        )),
      );
    });

    test('字符串长度荒谬 → corruptedValue', () {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 1);
      // 手工写一个声称有 2^40 字节的字符串
      b.u64(1 << 40);
      b.u8(0x41);
      expect(
        () => GgufReader.readBytes(b.build()),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.corruptedValue,
        )),
      );
    });

    test('元数据数量字段溢出（高位置 1）→ corruptedValue', () {
      final _GgufBuilder b = _GgufBuilder();
      b.u8(0x47);
      b.u8(0x47);
      b.u8(0x55);
      b.u8(0x46);
      b.u32(3);
      b.u64(0);
      b.u64(0xFFFFFFFFFFFFFFFF); // 作为有符号 64 位是 -1
      expect(
        () => GgufReader.readBytes(b.build()),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.corruptedValue,
        )),
      );
    });

    test('拿到架构与名称就提前收工，不读后面的巨大数组', () {
      final _GgufBuilder b = _GgufBuilder();
      // 声称有 4 条元数据，但只写前两条（架构 + 名称）
      b.head(metadataCount: 4);
      b.kvString('general.architecture', 'qwen3');
      b.kvString('general.name', 'Qwen3 1.7B');
      final Uint8List bytes = b.build();
      // 若实现没有提前 break，这里会因为读到文件尾而抛异常
      final GgufMetadata m = GgufReader.readBytes(bytes);
      expect(m.architecture, 'qwen3');
      expect(m.name, 'Qwen3 1.7B');
    });

    test('数组类型能被正确跳过（分词器词表就藏在数组里）', () {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 3);
      // 第一条是字符串数组：3 个元素
      b.kvArrayHead('tokenizer.ggml.tokens', 8, 3);
      b.str('你');
      b.str('好');
      b.str('世界');
      b.kvString('general.architecture', 'qwen35');
      b.kvString('general.name', 'Array Skipper');
      final GgufMetadata m = GgufReader.readBytes(b.build());
      expect(m.architecture, 'qwen35');
    });

    test('完全没有架构字段 → missingArchitecture', () {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 1);
      b.kvString('general.name', 'No Arch');
      expect(
        () => GgufReader.readBytes(b.build()),
        throwsA(isA<GgufFormatException>().having(
          (GgufFormatException e) => e.problem,
          'problem',
          GgufFormatProblem.missingArchitecture,
        )),
      );
    });
  });

  group('ModelImportValidator 导入前检查', () {
    const ModelImportValidator validator = ModelImportValidator();
    const int plenty = 8 * 1024 * 1024 * 1024;

    test('合法模型文件通过，并在体积偏小时给出提醒', () async {
      final File f = await _tempFile('qwen3.5-2b.gguf', _standardGguf());
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: plenty);
      expect(r.acceptable, isTrue);
      expect(r.metadata!.architecture, 'qwen35');
      // 这个合成文件只有几百字节，必须被标记为"偏小"
      expect(r.warnings, isNotEmpty);
      expect(r.warnings.first, contains('明显小于'));
      expect(r.rejectMessage, isNull);
    });

    test('0 字节文件 → empty', () async {
      final File f = await _tempFile('empty.gguf', <int>[]);
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: plenty);
      expect(r.acceptable, isFalse);
      expect(r.reject, ModelRejectReason.empty);
      expect(r.rejectMessage, contains('空的'));
    });

    test('文件不存在 → notFound', () async {
      final Directory dir = await Directory.systemTemp.createTemp('gguf_missing_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final ModelImportCheck r = await validator.check(
        file: File('${dir.path}${Platform.pathSeparator}nope.gguf'),
        availableBytes: plenty,
      );
      expect(r.reject, ModelRejectReason.notFound);
    });

    test('zip 改名成 .gguf → notGguf，且说明里点明格式问题', () async {
      final File f = await _tempFile(
        'fake.gguf',
        <int>[0x50, 0x4b, 0x03, 0x04, ...List<int>.filled(128, 0)],
      );
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: plenty);
      expect(r.reject, ModelRejectReason.notGguf);
      expect(r.rejectMessage, contains('GGUF'));
    });

    test('空间不足 → insufficientSpace，且不继续解析', () async {
      final File f = await _tempFile('big.gguf', _standardGguf());
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: 1024);
      expect(r.reject, ModelRejectReason.insufficientSpace);
      expect(r.rejectMessage, contains('剩余空间'));
    });

    test('损坏文件 → damaged', () async {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 2);
      b.kvString('general.name', 'Broken');
      final Uint8List bytes = b.build();
      final File f = await _tempFile(
        'broken.gguf',
        Uint8List.sublistView(bytes, 0, bytes.length - 5),
      );
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: plenty);
      expect(r.acceptable, isFalse);
      expect(r.reject, ModelRejectReason.damaged);
    });

    test('缺架构字段 → noArchitecture', () async {
      final _GgufBuilder b = _GgufBuilder();
      b.head(metadataCount: 1);
      b.kvString('general.name', 'No Arch');
      final File f = await _tempFile('noarch.gguf', b.build());
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: plenty);
      expect(r.reject, ModelRejectReason.noArchitecture);
    });

    test('空间刚好够 + 余量不足时仍然拒绝（防止复制到一半失败留下半个文件）', () async {
      final File f = await _tempFile('tight.gguf', _standardGguf());
      final int length = await f.length();
      // 恰好等于文件大小：没有余量，必须拒绝
      final ModelImportCheck r =
          await validator.check(file: f, availableBytes: length);
      expect(r.reject, ModelRejectReason.insufficientSpace);
    });
  });
}
