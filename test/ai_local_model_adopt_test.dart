import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/model_file_picker.dart';

/// 合成最小合法 GGUF。
Uint8List _gguf({String architecture = 'qwen35'}) {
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

  b.add(<int>[0x47, 0x47, 0x55, 0x46]);
  u32(3);
  u64(0);
  u64(2);
  str('general.architecture');
  u32(8);
  str(architecture);
  str('general.name');
  u32(8);
  str('Picked Model');
  return b.toBytes();
}

void main() {
  late Directory root;
  late LocalModelStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ai_local_adopt_');
    store = LocalModelStore(
      directoryProvider: () async =>
          Directory('${root.path}${Platform.pathSeparator}models'),
    );
    await store.initialize();
  });

  tearDown(() async {
    store.dispose();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  Future<File> sourceFile(String name, List<int> bytes) async {
    final File f = File('${root.path}${Platform.pathSeparator}$name');
    await f.writeAsBytes(bytes);
    return f;
  }

  test('原生直接写入临时路径后，adoptPrepared 校验并改名落地', () async {
    final File src = await sourceFile('Qwen3.5-2B-Q4_K_M.gguf', _gguf());
    final ModelFilePicker picker = FakeModelFilePicker(source: src);

    // 正式流程：先清残片，再让原生写到临时路径
    await store.clearPreparedTemp();
    final String target = await store.preparedTempPath();
    expect(target, endsWith(LocalModelStore.tempFileName));

    final PickResult picked = await picker.pick(targetPath: target);
    expect(picked, isA<PickCopied>());
    final PickedModelFile file = (picked as PickCopied).file;
    // 原生写的还是临时文件，此刻 store 里还没有模型
    expect(store.hasModel, isFalse);

    final ModelImportResult result = await store.adoptPrepared(
      displayName: file.name,
      availableBytes: await picker.freeBytes(),
    );

    expect(result.outcome, ModelImportOutcome.imported, reason: result.message);
    expect(store.phase, LocalModelPhase.imported);
    expect(store.record!.displayName, 'Qwen3.5-2B-Q4_K_M.gguf');
    expect(store.record!.architecture, 'qwen35');
    expect(store.record!.bytes, file.bytes);
    expect(await store.modelFile.exists(), isTrue);
    // 临时文件已被 rename 掉
    expect(await File(target).exists(), isFalse);
  });

  test('用户取消选择后：不 adopt、不留模型，状态不变', () async {
    final ModelFilePicker picker = FakeModelFilePicker(source: null);
    await store.clearPreparedTemp();
    final String target = await store.preparedTempPath();
    final PickResult picked = await picker.pick(targetPath: target);

    // 取消不是错误：它不是异常，而是一种明确的结局。
    expect(picked, isA<PickCancelled>());
    expect((picked as PickCancelled).duringCopy, isFalse);
    final ModelImportResult result = await store.adoptPrepared(
      displayName: 'x',
      availableBytes: null,
    );

    expect(result.outcome, ModelImportOutcome.failed);
    expect(result.message, contains('没有收到'));
    expect(store.hasModel, isFalse);
    expect(store.phase, LocalModelPhase.none);
  });

  test('上次失败的残片必须先清掉，否则会冒充成这次的选择', () async {
    final String target = await store.preparedTempPath();
    // 模拟上次残留：临时文件里有一份完整合法模型
    await File(target).writeAsBytes(_gguf());

    // 用户这次点了选择又取消（原生什么都没写）
    final ModelFilePicker picker = FakeModelFilePicker(source: null);
    await picker.pick(targetPath: target);

    // 如果没清残片，下面这一步会把旧文件当成新选择接进来
    await store.clearPreparedTemp();
    final ModelImportResult result = await store.adoptPrepared(
      displayName: 'stale.gguf',
      availableBytes: null,
    );

    expect(result.outcome, ModelImportOutcome.failed);
    expect(store.hasModel, isFalse);
  });

  test('绕过原生 magic 检查的坏文件仍被拒：adoptPrepared 自己会验', () async {
    final File bad = await sourceFile(
      'fake.gguf',
      <int>[0x1f, 0x8b, 0x08, 0x00, ...List<int>.filled(2048, 0)],
    );
    final ModelFilePicker picker = FakeModelFilePicker(source: bad);
    final String target = await store.preparedTempPath();
    await picker.pick(targetPath: target);

    final ModelImportResult result = await store.adoptPrepared(
      displayName: 'fake.gguf',
      availableBytes: null,
    );

    expect(result.outcome, ModelImportOutcome.rejected);
    expect(result.message, contains('GGUF'));
    expect(store.hasModel, isFalse);
    // 坏的临时文件必须被清掉，不能留着占空间
    expect(await File(target).exists(), isFalse);
  });

  test('已有模型时选到坏文件：旧模型继续可用，只记录失败原因', () async {
    final File good = await sourceFile('good.gguf', _gguf());
    final ModelFilePicker goodPicker = FakeModelFilePicker(source: good);
    final String target = await store.preparedTempPath();
    await goodPicker.pick(targetPath: target);
    await store.adoptPrepared(displayName: 'good.gguf', availableBytes: null);
    expect(store.phase, LocalModelPhase.imported);

    final File bad = await sourceFile(
      'bad.gguf',
      <int>[0, 0, 0, 0, ...List<int>.filled(1024, 0)],
    );
    final ModelFilePicker badPicker = FakeModelFilePicker(source: bad);
    await store.clearPreparedTemp();
    await badPicker.pick(targetPath: target);
    final ModelImportResult result = await store.adoptPrepared(
      displayName: 'bad.gguf',
      availableBytes: null,
    );

    expect(result.outcome, ModelImportOutcome.rejected);
    expect(store.phase, LocalModelPhase.imported);
    expect(store.record!.displayName, 'good.gguf');
    expect(store.failureMessage, isNotNull);
  });

  test('已有模型时点「取消导入」：原模型不被覆盖，状态退回"已导入"', () async {
    // 先放一个能用的旧模型
    final File good = await sourceFile('good.gguf', _gguf());
    final String target = await store.preparedTempPath();
    await FakeModelFilePicker(source: good).pick(targetPath: target);
    await store.adoptPrepared(displayName: 'good.gguf', availableBytes: null);
    expect(store.phase, LocalModelPhase.imported);
    final List<int> before = await store.modelFile.readAsBytes();

    // 这次选了另一个文件，但在"正在导入"时点取消
    final File other = await sourceFile('other.gguf', _gguf(architecture: 'llama'));
    await store.clearPreparedTemp();
    await FakeModelFilePicker(source: other).pick(targetPath: target);

    void canceller() {
      if (store.phase == LocalModelPhase.importing) {
        store.cancelImport();
      }
    }

    store.addListener(canceller);
    final ModelImportResult result =
        await store.adoptPrepared(displayName: 'other.gguf', availableBytes: null);
    store.removeListener(canceller);

    expect(result.outcome, ModelImportOutcome.cancelled, reason: result.message);
    // 取消 ≠ 没模型：状态必须退回导入前，而不是 none。
    expect(store.phase, LocalModelPhase.imported);
    expect(store.hasModel, isTrue);
    expect(store.record!.displayName, 'good.gguf');
    expect(store.failureMessage, isNull, reason: '取消不是失败');
    expect(await store.modelFile.readAsBytes(), before, reason: '旧模型被覆盖了');
    // 这次选中的半截文件不能留下
    expect(await File(target).exists(), isFalse);
  });

  test('上一次取消留下的标志不会让下一次导入直接失败', () async {
    final File first = await sourceFile('first.gguf', _gguf());
    final String target = await store.preparedTempPath();
    await FakeModelFilePicker(source: first).pick(targetPath: target);

    void canceller() {
      if (store.phase == LocalModelPhase.importing) {
        store.cancelImport();
      }
    }

    store.addListener(canceller);
    final ModelImportResult cancelled =
        await store.adoptPrepared(displayName: 'first.gguf', availableBytes: null);
    store.removeListener(canceller);
    expect(cancelled.outcome, ModelImportOutcome.cancelled);

    // 第二次导入没点取消，必须正常落地
    final File second = await sourceFile('second.gguf', _gguf());
    await store.clearPreparedTemp();
    await FakeModelFilePicker(source: second).pick(targetPath: target);
    final ModelImportResult result =
        await store.adoptPrepared(displayName: 'second.gguf', availableBytes: null);

    expect(result.outcome, ModelImportOutcome.imported, reason: result.message);
    expect(store.phase, LocalModelPhase.imported);
    expect(store.record!.displayName, 'second.gguf');
  });

  test('选文件器报错时把原因原样交给界面', () async {
    final ModelFilePicker picker =
        FakeModelFilePicker(throwsMessage: '选中的文件不是 GGUF 模型文件。');
    await expectLater(
      picker.pick(targetPath: await store.preparedTempPath()),
      throwsA(isA<ModelPickerException>().having(
        (ModelPickerException e) => e.message,
        'message',
        contains('GGUF'),
      )),
    );
  });
}
