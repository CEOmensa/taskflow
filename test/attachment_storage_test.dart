import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';

/// 附件存储层的单元测试（项目二，P4a）。
///
/// ## 为什么用假 cipher
///
/// 真实加密走 Android Keystore，`flutter test` 里没有它。但**这一层真正要守的
/// 不是密码学**（那是 Kotlin `AttachmentCipherBridge` 的职责，靠模拟器实测），
/// 而是「文件与数据库行绝不能不一致」这套编排逻辑：
///
/// - 导入失败不能留下孤儿密文；
/// - 写库失败必须回滚文件；
/// - 读出来的内容必须能和记录对上，对不上宁可报损坏也不能显示错图；
/// - 删除后记录和文件都要消失，且重复删除不能报错。
///
/// 所以这里注入一个「可逆 XOR」的假 cipher：字节变换足够证明"存的不是明文"，
/// 又能精确控制失败时机与返回的 nonce / 哈希。
void main() {
  late Directory tempDir;
  late Directory attachmentsDir;
  late _FakeRepository repo;
  late _FakeCipher cipher;
  late AttachmentService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('taskflow_att_');
    attachmentsDir = Directory('${tempDir.path}/attachments');
    repo = _FakeRepository();
    cipher = _FakeCipher();
    service = AttachmentService(
      repository: repo,
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentsDir,
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 造一个"相册里的明文图片"，内容可辨认，方便断言密文里不含明文。
  Future<File> makeSource([String content = 'PLAIN-IMAGE-BYTES']) async {
    final File file = File('${tempDir.path}/src_${content.hashCode}.jpg');
    await file.writeAsBytes(utf8.encode(content), flush: true);
    return file;
  }

  group('导入', () {
    test('成功时写入元数据，且密文文件不含明文', () async {
      final File source = await makeSource();

      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'screenshot.jpg',
        mimeType: 'image/jpeg',
        arrangementId: 'arr-1',
      );

      // 元数据
      expect(record.fileName, 'screenshot.jpg');
      expect(record.mimeType, 'image/jpeg');
      expect(record.arrangementId, 'arr-1');
      expect(record.cipherVersion, 1);
      expect(record.nonce, isNotEmpty);
      expect(record.sha256, _FakeCipher.digestOf(utf8.encode('PLAIN-IMAGE-BYTES')));
      // 存的是明文大小，不是密文大小
      expect(record.byteSize, utf8.encode('PLAIN-IMAGE-BYTES').length);
      // 相对路径：不能出现绝对路径，否则重装后全部失效
      expect(record.storagePath, startsWith('$kAttachmentDirName/'));
      expect(record.storagePath, isNot(contains(tempDir.path)));
      expect(record.storagePath, endsWith(kAttachmentExtension));

      // 文件确实落盘了
      final File stored = await service.fileOf(record);
      expect(await stored.exists(), isTrue);

      // 磁盘上不是明文
      final List<int> onDisk = await stored.readAsBytes();
      expect(utf8.decode(onDisk, allowMalformed: true), isNot(contains('PLAIN-IMAGE')));

      // 入库了
      expect(repo.rows.length, 1);
      expect(repo.rows.values.first.id, record.id);
    });

    test('超过 20 MB 直接拒绝，不落盘也不入库', () async {
      final File source = File('${tempDir.path}/big.jpg');
      // 稀疏写入，不真的占 20 MB 内存
      await source.writeAsBytes(Uint8List(kMaxAttachmentBytes + 1), flush: true);

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'big.jpg',
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.tooLarge,
        )),
      );

      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('非图片 MIME 拒绝', () async {
      final File source = await makeSource();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'a.pdf',
          mimeType: 'application/pdf',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.unsupportedType,
        )),
      );
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('源文件不存在时报 notFound', () async {
      await expectLater(
        service.importImage(
          sourcePath: '${tempDir.path}/missing.jpg',
          fileName: 'missing.jpg',
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.notFound,
        )),
      );
    });

    test('加密失败不留孤儿文件，也不入库', () async {
      cipher.failEncrypt = true;
      final File source = await makeSource();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'x.jpg',
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<AttachmentException>()),
      );

      expect(repo.rows, isEmpty);
      expect(await _filesIn(attachmentsDir), isEmpty);
    });

    test('写库失败回滚已写下的密文文件', () async {
      repo.failSave = true;
      final File source = await makeSource();

      await expectLater(
        service.importImage(
          sourcePath: source.path,
          fileName: 'x.jpg',
          mimeType: 'image/jpeg',
        ),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.database,
        )),
      );

      // 关键：文件必须被删掉，否则磁盘上躺着一份没人认识的密文
      expect(await _filesIn(attachmentsDir), isEmpty);
      expect(repo.rows, isEmpty);
    });
  });

  group('读取', () {
    test('正常往返：解出来的字节与原始一致', () async {
      final File source = await makeSource('ROUND-TRIP');
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'r.jpg',
        mimeType: 'image/jpeg',
      );

      final Uint8List bytes = await service.readBytes(record);
      expect(utf8.decode(bytes), 'ROUND-TRIP');
    });

    test('记录里的 nonce 与文件头不符时报损坏（防止显示错图）', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'n.jpg',
        mimeType: 'image/jpeg',
      );

      final AttachmentRecord tampered = record.copyWith(nonce: 'AAAAAAA=');
      await expectLater(
        service.readBytes(tampered),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.corrupt,
        )),
      );
    });

    test('明文哈希与记录不符时报损坏', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'h.jpg',
        mimeType: 'image/jpeg',
      );

      // 模拟"记录指向了另一张图"：哈希对不上
      final AttachmentRecord mismatch = AttachmentRecord(
        id: record.id,
        arrangementId: record.arrangementId,
        fileName: record.fileName,
        mimeType: record.mimeType,
        byteSize: record.byteSize,
        sha256: 'deadbeef',
        nonce: record.nonce,
        cipherVersion: record.cipherVersion,
        storagePath: record.storagePath,
        createdAt: record.createdAt,
      );

      await expectLater(
        service.readBytes(mismatch),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.corrupt,
        )),
      );
    });

    test('文件已被清掉时报 notFound', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'gone.jpg',
        mimeType: 'image/jpeg',
      );
      final File stored = await service.fileOf(record);
      await stored.delete();

      await expectLater(
        service.readBytes(record),
        throwsA(isA<AttachmentException>().having(
          (AttachmentException e) => e.failure,
          'failure',
          AttachmentFailure.notFound,
        )),
      );
    });
  });

  group('删除', () {
    test('记录与文件同时消失', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'd.jpg',
        mimeType: 'image/jpeg',
      );
      final File stored = await service.fileOf(record);
      expect(await stored.exists(), isTrue);

      await service.delete(record);

      expect(repo.rows, isEmpty);
      expect(await stored.exists(), isFalse);
    });

    test('记录已不存在时重复删除不抛异常', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'idem.jpg',
        mimeType: 'image/jpeg',
      );

      await service.delete(record);
      await service.delete(record); // 第二次
      expect(repo.rows, isEmpty);
    });
  });

  group('孤儿清理', () {
    test('未被引用的旧文件被删，被引用的保留', () async {
      final File source = await makeSource();
      final AttachmentRecord record = await service.importImage(
        sourcePath: source.path,
        fileName: 'keep.jpg',
        mimeType: 'image/jpeg',
      );
      final File kept = await service.fileOf(record);

      // 造一个没人引用的旧文件
      final File orphan = File('${attachmentsDir.path}/att-orphan.enc');
      await orphan.writeAsBytes(<int>[1, 2, 3], flush: true);
      await _ageFile(orphan, const Duration(days: 2));

      final int removed = await service.purgeOrphans();

      expect(removed, 1);
      expect(await kept.exists(), isTrue);
      expect(await orphan.exists(), isFalse);
    });

    test('保护窗口内的新文件不删（可能是正在导入的）', () async {
      await attachmentsDir.create(recursive: true);
      final File fresh = File('${attachmentsDir.path}/att-fresh.enc');
      await fresh.writeAsBytes(<int>[1, 2, 3], flush: true);

      final int removed = await service.purgeOrphans(
        minAge: const Duration(hours: 1),
      );

      expect(removed, 0);
      expect(await fresh.exists(), isTrue);
    });

    test('残留的 .part 半成品在保护期后被清掉', () async {
      await attachmentsDir.create(recursive: true);
      final File part = File('${attachmentsDir.path}/att-x.enc.part');
      await part.writeAsBytes(<int>[9, 9], flush: true);
      await _ageFile(part, const Duration(days: 1));

      final int removed = await service.purgeOrphans();

      expect(removed, 1);
      expect(await part.exists(), isFalse);
    });

    test('附件目录不存在时返回 0，不抛异常', () async {
      if (await attachmentsDir.exists()) {
        await attachmentsDir.delete(recursive: true);
      }
      expect(await service.purgeOrphans(), 0);
    });
  });
}

/// 把文件修改时间往前推，绕过孤儿清理的保护窗口。
Future<void> _ageFile(File file, Duration age) async {
  final DateTime target = DateTime.now().subtract(age);
  // Dart 没有直接改 mtime 的 API；`File.setLastModified` 是有的。
  await file.setLastModified(target);
}

Future<List<FileSystemEntity>> _filesIn(Directory dir) async {
  if (!await dir.exists()) {
    return const <FileSystemEntity>[];
  }
  return dir.list().toList();
}

/// 假加密器：可逆 XOR，行为可控。
///
/// 不是密码学，只是"能把明文字节变成另一串字节并且能变回来"，
/// 用来验证存储层的编排，而不是验证加密强度。
class _FakeCipher implements AttachmentCipher {
  static const int _key = 0x5A;

  bool failEncrypt = false;
  bool failDecrypt = false;

  /// 记录每个文件"应有的" nonce，用于模拟文件被替换。
  final Map<String, String> nonces = <String, String>{};

  int _seq = 0;

  /// 确定性的"摘要"：真实 SHA-256 在 Dart 标准库没有，
  /// 而本项目坚持零第三方依赖，所以用一个足够区分内容的替代品。
  static String digestOf(List<int> bytes) {
    int a = 0x811c9dc5;
    for (final int b in bytes) {
      a = ((a ^ b) * 0x01000193) & 0xFFFFFFFF;
    }
    return a.toRadixString(16).padLeft(8, '0') +
        bytes.length.toRadixString(16).padLeft(8, '0');
  }

  @override
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
  }) async {
    if (failEncrypt) {
      throw const AttachmentException(AttachmentFailure.io, 'encrypt failed');
    }
    final Uint8List plain = await File(sourcePath).readAsBytes();
    final Uint8List cipherBytes = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      cipherBytes[i] = plain[i] ^ _key;
    }
    await File(targetPath).writeAsBytes(cipherBytes, flush: true);

    _seq++;
    final String nonce = base64Encode(List<int>.filled(12, _seq & 0xFF));
    nonces[targetPath] = nonce;

    return EncryptedAttachment(
      nonce: nonce,
      sha256: digestOf(plain),
      plainSize: plain.length,
      cipherSize: cipherBytes.length,
    );
  }

  @override
  Future<DecryptedAttachment> decryptFile(String path) async {
    if (failDecrypt) {
      throw const AttachmentException(AttachmentFailure.corrupt, 'corrupt');
    }
    final Uint8List cipherBytes = await File(path).readAsBytes();
    final Uint8List plain = Uint8List(cipherBytes.length);
    for (int i = 0; i < cipherBytes.length; i++) {
      plain[i] = cipherBytes[i] ^ _key;
    }
    return DecryptedAttachment(
      bytes: plain,
      nonce: nonces[path] ?? '',
      sha256: digestOf(plain),
    );
  }
}

/// 内存里的附件仓储。
class _FakeRepository implements AttachmentRepository {
  final Map<String, AttachmentRecord> rows = <String, AttachmentRecord>{};
  bool failSave = false;

  @override
  Future<List<AttachmentRecord>> loadAll() async => rows.values.toList();

  @override
  Future<List<AttachmentRecord>> forArrangement(String arrangementId) async =>
      rows.values.where((AttachmentRecord r) => r.arrangementId == arrangementId).toList();

  @override
  Future<AttachmentRecord?> findById(String id) async => rows[id];

  @override
  Future<void> save(AttachmentRecord record) async {
    if (failSave) {
      throw StateError('db write failed');
    }
    rows[record.id] = record;
  }

  @override
  Future<void> delete(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> deleteForArrangement(String arrangementId) async {
    rows.removeWhere((_, AttachmentRecord r) => r.arrangementId == arrangementId);
  }
}
