import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/features/ai_local/domain/local_model_status.dart';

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
  str('Synthetic Model');
  return b.toBytes();
}

/// 状态机是这块功能的"承诺"，这一组测试逐条盯死它：
/// **文件检查通过 ≠ 能加载 ≠ 能推理**，只有最后一级才叫"可用"。
void main() {
  late Directory root;
  late Directory sourceDir;
  late LocalModelStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('ai_local_controller_');
    sourceDir = Directory('${root.path}${Platform.pathSeparator}src');
    await sourceDir.create(recursive: true);
    store = LocalModelStore(
      directoryProvider: () async =>
          Directory('${root.path}${Platform.pathSeparator}models'),
    );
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

  test('没有任何模型时是 absent，且不可用', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(),
    );
    await controller.initialize();

    expect(controller.status.stage, LocalModelStage.absent);
    expect(controller.status.usable, isFalse);
  });

  test('导入成功只到 fileOk：文件在位、检查通过，但**不算可用**', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(),
    );
    await controller.initialize();
    final File src = await writeSource('m.gguf', _gguf());

    final ModelImportResult result =
        await controller.importFrom(src, availableBytes: null);

    expect(result.success, isTrue);
    expect(controller.status.filePresent, isTrue);
    expect(controller.status.fileChecked, isTrue);
    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.stage, LocalModelStage.fileOk);
    expect(controller.status.usable, isFalse);
    // 这句话不能出现"可用"两个字，否则界面会跟着说错。
    expect(controller.status.label, isNot(contains('可用')));
  });

  test('加载失败：状态是 failed，文件还在，绝不可用', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(loadFailure: '上下文创建失败：可用内存不足'),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );

    final EngineLoadResult load = await controller.loadEngine();

    expect(load.success, isFalse);
    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.usable, isFalse);
    expect(controller.status.failure, contains('内存不足'));
    expect(await store.modelFile.exists(), isTrue);
    expect(store.phase, LocalModelPhase.failed);
  });

  test('加载成功只到 engineReady：还不能说可用，要跑通一次推理', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );

    await controller.loadEngine();

    expect(controller.status.engineLoaded, isTrue);
    expect(controller.status.inferenceVerified, isFalse);
    expect(controller.status.stage, LocalModelStage.engineReady);
    expect(controller.status.usable, isFalse);
  });

  test('跑通一次合成推理之后才变 verified / usable', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(generateTokens: <String>['收', '到']),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();

    final GenerateResult result = await controller.runSmokeTest();

    expect(result.failed, isFalse);
    expect(controller.status.inferenceVerified, isTrue);
    expect(controller.status.stage, LocalModelStage.verified);
    expect(controller.status.usable, isTrue);
  });

  test('推理一个 token 都没产出：不算验证通过', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(generateTokens: <String>[]),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();

    final GenerateResult result = await controller.runSmokeTest();

    expect(result.completionTokens, 0);
    expect(controller.status.inferenceVerified, isFalse);
    expect(controller.status.usable, isFalse);
  });

  test('推理报错：状态回落到"已加载但未验证"', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(generateFailure: '推理中断（解码失败）'),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();

    final GenerateResult result = await controller.runSmokeTest();

    expect(result.failed, isTrue);
    expect(controller.status.usable, isFalse);
    expect(controller.status.engineLoaded, isTrue);
    expect(controller.status.failure, contains('解码失败'));
  });

  test('测试推理成功时把耗时记进状态（供界面显示）', () async {
    final FakeLocalInferenceEngine engine = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();
    expect(controller.status.inferenceMillis, 0);

    await controller.runSmokeTest();

    expect(controller.status.usable, isTrue);
    expect(controller.status.inferenceMillis, greaterThan(0),
        reason: '跑通了却没有耗时，界面只能写"还没验证"');
  });

  test('卸载：文件保留，状态退回 fileOk，可用性归零', () async {
    final FakeLocalInferenceEngine engine = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();
    await controller.runSmokeTest();
    expect(controller.status.usable, isTrue);

    await controller.unload();

    expect(engine.unloadCount, greaterThan(0));
    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.inferenceVerified, isFalse);
    expect(controller.status.stage, LocalModelStage.fileOk);
    expect(await store.modelFile.exists(), isTrue);
    // 卸载之后不能再留着加载耗时：界面上会出现
    // 「引擎加载成功 · 耗时 xx ms」旁边一个没勾的圆圈，自相矛盾。
    expect(controller.status.loadMillis, 0);
    // 同理，上一次测试推理的耗时也不能留：圆圈已经不勾了，
    // 还写着「耗时 644 ms」就是自相矛盾。
    expect(controller.status.inferenceMillis, 0);
    // 上下文也回到"文件声明值"（夹具没写 context_length，所以是 0），
    // 不能把加载时的 2048 当成模型声明的窗口继续报出去。
    expect(controller.status.contextLength, 0);
  });

  test('换模型前必须先卸引擎，避免 mmap 的旧权重被换掉', () async {
    final FakeLocalInferenceEngine engine = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await controller.initialize();
    await controller.importFrom(
      await writeSource('a.gguf', _gguf()),
      availableBytes: null,
    );
    await controller.loadEngine();
    expect(engine.isLoaded, isTrue);

    await controller.importFrom(
      await writeSource('b.gguf', _gguf(architecture: 'qwen3')),
      availableBytes: null,
    );

    expect(engine.unloadCount, greaterThan(0));
    expect(engine.isLoaded, isFalse);
    expect(controller.status.engineLoaded, isFalse);
  });

  test('坏文件导入失败：旧模型还在，状态退回 fileOk 而不是"没有模型"', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(),
    );
    await controller.initialize();
    await controller.importFrom(
      await writeSource('good.gguf', _gguf()),
      availableBytes: null,
    );
    final int before = await store.modelFile.length();

    final ModelImportResult bad = await controller.importFrom(
      await writeSource('bad.gguf', utf8.encode('definitely not a gguf')),
      availableBytes: null,
    );

    expect(bad.success, isFalse);
    expect(await store.modelFile.length(), before);
    expect(controller.status.filePresent, isTrue);
    expect(controller.status.fileChecked, isTrue);
    expect(controller.status.stage, LocalModelStage.fileOk);
    expect(controller.status.failure, isNotNull);
    expect(controller.status.usable, isFalse);
  });

  test('空间不足被拦下时，磁盘上不会多出半个模型', () async {
    final LocalModelController controller = LocalModelController(
      store: store,
      engine: FakeLocalInferenceEngine(),
    );
    await controller.initialize();

    final ModelImportResult result = await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: 1024,
    );

    expect(result.success, isFalse);
    expect(await store.modelFile.exists(), isFalse);
    // 没有模型 + 有一次失败：对用户来说是"这次导入失败了"，不是"从来没有过"。
    expect(controller.status.stage, LocalModelStage.failed);
    expect(controller.status.failure, contains('空间'));
  });

  // ---------------------------------------------------------------------------
  // P7：加载与验证必须是一次操作；重启/切后台后状态要与原生、与意图对齐
  // ---------------------------------------------------------------------------

  /// 导入一个模型，返回可用的 store（同一目录）。
  Future<void> prepareModel(LocalModelController controller) async {
    await controller.initialize();
    await controller.importFrom(
      await writeSource('m.gguf', _gguf()),
      availableBytes: null,
    );
  }

  LocalModelStore newStore() => LocalModelStore(
        directoryProvider: () async =>
            Directory('${root.path}${Platform.pathSeparator}models'),
      );

  test('点一次「加载」就完成加载 + 验证：不会停在"已加载但助手用不了"', () async {
    final FakeLocalInferenceEngine engine = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await prepareModel(controller);

    final ModelPrepareResult result = await controller.loadAndVerify();

    expect(result.loaded, isTrue);
    expect(result.verified, isTrue);
    expect(result.usable, isTrue);
    expect(controller.status.stage, LocalModelStage.verified);
    expect(controller.status.usable, isTrue);
    // 验证推理是**真的**跑了一次，不是把状态位改成了 true。
    expect(engine.generateCount, 1);
    expect(controller.status.inferenceMillis, greaterThanOrEqualTo(0));
  });

  test('加载成功但验证不通：如实返回"已加载 / 未验证"，不谎称可用', () async {
    final FakeLocalInferenceEngine engine =
        FakeLocalInferenceEngine(generateTokens: <String>[]);
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await prepareModel(controller);

    final ModelPrepareResult result = await controller.loadAndVerify();

    expect(result.loaded, isTrue);
    expect(result.verified, isFalse);
    expect(result.usable, isFalse);
    expect(result.failure, isNotNull);
    expect(controller.status.stage, LocalModelStage.engineReady);
    expect(controller.status.usable, isFalse);
  });

  test('进程被回收后重启：按上次的意图恢复模型（加载 + 验证）', () async {
    final FakeLocalInferenceEngine first = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: first);
    await prepareModel(controller);
    expect((await controller.loadAndVerify()).usable, isTrue);

    // 模拟"应用被杀后重新打开"：Dart 状态全部重建，文件和记录还在。
    final LocalModelStore store2 = newStore();
    addTearDown(store2.dispose);
    final FakeLocalInferenceEngine second = FakeLocalInferenceEngine();
    final LocalModelController restarted =
        LocalModelController(store: store2, engine: second);
    addTearDown(restarted.dispose);
    await restarted.initialize();

    expect(restarted.status.usable, isFalse);
    expect(store2.wantsLoaded, isTrue, reason: '加载过就应该记住"要留在内存里"');

    final bool restored = await restarted.restoreIfNeeded();

    expect(restored, isTrue);
    expect(restarted.status.usable, isTrue);
    expect(second.loadCount, 1);
    expect(second.generateCount, 1);
  });

  test('用户按过卸载：重启后不自动装回来，也不偷偷吃内存', () async {
    final FakeLocalInferenceEngine first = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: first);
    await prepareModel(controller);
    await controller.loadAndVerify();
    await controller.unload();
    expect(store.wantsLoaded, isFalse);

    final LocalModelStore store2 = newStore();
    addTearDown(store2.dispose);
    final FakeLocalInferenceEngine second = FakeLocalInferenceEngine();
    final LocalModelController restarted =
        LocalModelController(store: store2, engine: second);
    addTearDown(restarted.dispose);
    await restarted.initialize();

    final bool restored = await restarted.restoreIfNeeded();

    expect(restored, isFalse);
    expect(second.loadCount, 0);
    expect(restarted.status.usable, isFalse);
  });

  test('原生已随 Activity 释放、Dart 还写着"已加载"：对账后退回真实状态，再恢复', () async {
    final FakeLocalInferenceEngine engine = FakeLocalInferenceEngine();
    final LocalModelController controller =
        LocalModelController(store: store, engine: engine);
    await prepareModel(controller);
    expect((await controller.loadAndVerify()).usable, isTrue);

    // 系统销毁 Activity：原生桥释放模型，Dart 侧的 isLoaded 不会自己变。
    engine.detachForTest();
    expect(controller.status.usable, isTrue,
        reason: '这正是 P7 的矛盾来源：Dart 状态没有跟着原生变');

    final bool synced = await controller.resyncWithEngine();

    expect(synced, isFalse);
    expect(controller.status.stage, LocalModelStage.fileOk);
    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.usable, isFalse);

    // 对账后按意图恢复，助手才能继续用本地模型。
    expect(await controller.restoreIfNeeded(), isTrue);
    expect(controller.status.usable, isTrue);
  });
}
