import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/domain/model_import_check.dart';

/// 合成一个最小合法 GGUF，并用 [padding] 把体积撑到指定大小。
///
/// 撑大小是为了让复制跨多个块——否则测不出"取消"和"进度"。
Uint8List _gguf({String architecture = 'qwen35', int padding = 0}) {
  final BytesBuilder b = BytesBuilder();
  void u32(int v) =>
      b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(int v) =>
      b.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
  void str(String s) {
    final List<int> bytes = utf8.encode(s);
    u64(bytes.length);
    b.add(bytes);
  }

  b.add(<int>[0x47, 0x47, 0x55, 0x46]); // "GGUF"
  u32(3); // version
  u64(0); // tensor count
  u64(2); // metadata count
  str('general.architecture');
  u32(8);
  str(architecture);
  str('general.name');
  u32(8);
  str('Synthetic Model');
  if (padding > 0) {
    b.add(Uint8List(padding));
  }
  return b.toBytes();
}

void main() {
  late Directory root;
  late Directory sourceDir;
  late LocalModelStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ai_local_store_');
    sourceDir = Directory('${root.path}${Platform.pathSeparator}src');
    await sourceDir.create(recursive: true);
    store = LocalModelStore(
      directoryProvider: () async =>
          Directory('${root.path}${Platform.pathSeparator}app_models'),
    );
    await store.initialize();
  });

  tearDown(() async {
    store.dispose();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<File> writeSource(String name, List<int> bytes) async {
    final File f = File('${sourceDir.path}${Platform.pathSeparator}$name');
    await f.writeAsBytes(bytes);
    return f;
  }

  test('导入成功后：文件落地为固定名、记录可读、状态为 imported（不是 ready）', () async {
    final File src = await writeSource('Qwen3.5-2B-Q4_K_M.gguf', _gguf());
    final ModelImportResult result = await store.importModel(
      src,
      availableBytes: 8 * 1024 * 1024 * 1024,
    );

    expect(result.outcome, ModelImportOutcome.imported, reason: result.message);
    expect(store.phase, LocalModelPhase.imported);
    // 关键断言：导入 ≠ 可用。引擎没加载过，就不能说 ready。
    expect(store.isReady, isFalse);
    expect(store.hasModel, isTrue);

    expect(await store.modelFile.exists(), isTrue);
    expect(store.modelFile.uri.pathSegments.last, 'model.gguf');
    expect(store.record!.displayName, 'Qwen3.5-2B-Q4_K_M.gguf');
    expect(store.record!.architecture, 'qwen35');
    expect(store.record!.modelName, 'Synthetic Model');

    // 临时文件必须已被改名，不能留残留
    final File temp = File(
      '${root.path}${Platform.pathSeparator}app_models'
      '${Platform.pathSeparator}${LocalModelStore.tempFileName}',
    );
    expect(await temp.exists(), isFalse);
  });

  test('落地文件名不采用用户原始文件名（防路径穿越/超长名）', () async {
    final File src = await writeSource('../../evil name with spaces.gguf', _gguf());
    await store.importModel(src, availableBytes: null);
    expect(store.modelFile.uri.pathSegments.last, 'model.gguf');
    // 原始名只作为展示字段保留
    expect(store.record!.displayName, contains('evil name with spaces'));
  });

  test('非 GGUF 文件被拒：不落地、状态不变成 imported', () async {
    final File src = await writeSource(
      'not-a-model.gguf',
      <int>[0x50, 0x4b, 0x03, 0x04, ...List<int>.filled(4096, 0)],
    );
    final ModelImportResult result =
        await store.importModel(src, availableBytes: null);

    expect(result.outcome, ModelImportOutcome.rejected);
    expect(result.message, contains('GGUF'));
    expect(store.hasModel, isFalse);
    expect(store.phase, LocalModelPhase.none);
    expect(await store.modelFile.exists(), isFalse);
  });

  test('已有可用模型时导入坏文件：旧模型不受影响，只记录失败原因', () async {
    final File good = await writeSource('good.gguf', _gguf());
    await store.importModel(good, availableBytes: null);
    expect(store.phase, LocalModelPhase.imported);

    final File bad = await writeSource(
      'bad.gguf',
      <int>[0x00, 0x00, 0x00, 0x00, ...List<int>.filled(256, 0)],
    );
    final ModelImportResult result =
        await store.importModel(bad, availableBytes: null);

    expect(result.outcome, ModelImportOutcome.rejected);
    // 旧模型还在，状态不能被这次失败打掉
    expect(store.phase, LocalModelPhase.imported);
    expect(store.hasModel, isTrue);
    expect(store.failureMessage, isNotNull);
    expect(await store.modelFile.exists(), isTrue);
    expect(store.record!.displayName, 'good.gguf');
  });

  test('复制中途取消：不落地、临时文件被清理、状态回退', () async {
    final File src = await writeSource(
      'big.gguf',
      _gguf(padding: 4 * 1024 * 1024),
    );

    // 第一个进度回调就取消，模拟用户点「取消导入」
    void canceller() {
      if (store.isImporting && store.progress > 0) {
        store.cancelImport();
      }
    }

    store.addListener(canceller);
    final ModelImportResult result =
        await store.importModel(src, availableBytes: null);
    store.removeListener(canceller);

    expect(result.outcome, ModelImportOutcome.cancelled);
    expect(store.phase, LocalModelPhase.none);
    expect(await store.modelFile.exists(), isFalse);

    final File temp = File(
      '${root.path}${Platform.pathSeparator}app_models'
      '${Platform.pathSeparator}${LocalModelStore.tempFileName}',
    );
    expect(await temp.exists(), isFalse);
  });

  test('已有可用模型时替换导入中途取消：原模型文件与记录都不变', () async {
    final File original = await writeSource('original.gguf', _gguf());
    await store.importModel(original, availableBytes: null);
    expect(store.phase, LocalModelPhase.imported);

    // 记下"取消前"的原模型字节，取消后必须逐字节一致。
    final List<int> before = await store.modelFile.readAsBytes();
    final String beforeName = store.record!.displayName;

    final File replacement = await writeSource(
      'replacement.gguf',
      _gguf(architecture: 'llama', padding: 4 * 1024 * 1024),
    );

    void canceller() {
      if (store.isImporting && store.progress > 0) {
        store.cancelImport();
      }
    }

    store.addListener(canceller);
    final ModelImportResult result =
        await store.importModel(replacement, availableBytes: null);
    store.removeListener(canceller);

    expect(result.outcome, ModelImportOutcome.cancelled);
    // 替换被取消 ≠ 没有模型：状态要退回 imported，而不是 none。
    expect(store.phase, LocalModelPhase.imported);
    expect(store.hasModel, isTrue);
    expect(store.failureMessage, isNull, reason: '取消不是失败，不该留失败原因');
    expect(store.record!.displayName, beforeName);
    expect(await store.modelFile.exists(), isTrue);
    expect(await store.modelFile.readAsBytes(), before, reason: '原模型被覆盖了');

    final File temp = File(
      '${root.path}${Platform.pathSeparator}app_models'
      '${Platform.pathSeparator}${LocalModelStore.tempFileName}',
    );
    expect(await temp.exists(), isFalse, reason: '半截临时文件必须清掉');
  });

  test('并发导入第二次直接返回 busy，不会两个一起写同一个临时文件', () async {
    final File src = await writeSource(
      'big.gguf',
      _gguf(padding: 3 * 1024 * 1024),
    );
    final Future<ModelImportResult> first =
        store.importModel(src, availableBytes: null);
    final ModelImportResult second =
        await store.importModel(src, availableBytes: null);
    final ModelImportResult firstResult = await first;

    expect(second.outcome, ModelImportOutcome.busy);
    expect(firstResult.outcome, ModelImportOutcome.imported);
  });

  test('删除模型：文件与记录一起清掉，状态回到 none', () async {
    final File src = await writeSource('m.gguf', _gguf());
    await store.importModel(src, availableBytes: null);
    await store.deleteModel();

    expect(store.phase, LocalModelPhase.none);
    expect(store.hasModel, isFalse);
    expect(await store.modelFile.exists(), isFalse);
  });

  test('重启后能读回记录；但模型文件被外部删掉时必须如实显示"没有模型"', () async {
    final File src = await writeSource('m.gguf', _gguf());
    await store.importModel(src, availableBytes: null);

    final LocalModelStore reopened = LocalModelStore(
      directoryProvider: () async =>
          Directory('${root.path}${Platform.pathSeparator}app_models'),
    );
    await reopened.initialize();
    expect(reopened.phase, LocalModelPhase.imported);
    expect(reopened.record!.displayName, 'm.gguf');

    // 外部把文件删了（用户清缓存、系统清理），记录还在
    await reopened.modelFile.delete();
    reopened.dispose();
    final LocalModelStore afterDelete = LocalModelStore(
      directoryProvider: () async =>
          Directory('${root.path}${Platform.pathSeparator}app_models'),
    );
    await afterDelete.initialize();
    expect(afterDelete.phase, LocalModelPhase.none);
    expect(afterDelete.hasModel, isFalse);
    afterDelete.dispose();
  });

  test('记录 JSON 损坏时当作没有模型，不抛异常', () async {
    final Directory dir =
        Directory('${root.path}${Platform.pathSeparator}app_models');
    await dir.create(recursive: true);
    await File('${dir.path}${Platform.pathSeparator}${LocalModelStore.recordFileName}')
        .writeAsString('{ 这不是合法 JSON');

    final LocalModelStore fresh = LocalModelStore(
      directoryProvider: () async => dir,
    );
    await fresh.initialize();
    expect(fresh.phase, LocalModelPhase.none);
    fresh.dispose();
  });

  test('引擎状态只能由推理层推进：markReady 才等于可用，卸载后回到 imported', () async {
    final File src = await writeSource('m.gguf', _gguf());
    await store.importModel(src, availableBytes: null);

    store.markLoading();
    expect(store.phase, LocalModelPhase.loading);
    expect(store.isReady, isFalse);

    await store.markReady();
    expect(store.isReady, isTrue);
    expect(store.wantsLoaded, isTrue);

    await store.markUnloaded();
    expect(store.phase, LocalModelPhase.imported);
    expect(store.isReady, isFalse);
    expect(store.wantsLoaded, isFalse);
    expect(await store.modelFile.exists(), isTrue);

    store.markFailed('内存不足');
    expect(store.phase, LocalModelPhase.failed);
    expect(store.failureMessage, '内存不足');
    expect(store.isReady, isFalse);
  });

  test('空间不足在检查阶段就被挡住，不进入复制', () async {
    final File src = await writeSource('m.gguf', _gguf(padding: 1024));
    final ModelImportResult result =
        await store.importModel(src, availableBytes: 1024);

    expect(result.outcome, ModelImportOutcome.rejected);
    expect(result.check!.reject, ModelRejectReason.insufficientSpace);
    expect(await store.modelFile.exists(), isFalse);
  });
}
