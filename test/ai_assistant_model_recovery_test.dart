import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_model_status.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';

/// P7 回归：模型"已加载"和助手"能用"必须是同一件事。
///
/// 真机现场：模型页点完「加载模型」显示「已加载」，助手页却写「演示模式」。
/// 根因不是显示，是状态机——加载只到 engineReady，助手只认 verified。
/// 这组测试盯死三条路径：
/// 1. 已加载但未验证时发送：先真实验证，再走本地模型；
/// 2. 进程被回收 / 原生释放后：状态对账 + 按意图恢复，页头不撒谎；
/// 3. 用户明确卸载过：不自动装回来。
void main() {
  final DateTime fixedNow = DateTime(2026, 12, 5, 14, 0);

  late Directory temp;
  late FakeLocalInferenceEngine engine;
  late LocalModelController controller;

  setUp(() async {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    temp = await Directory.systemTemp.createTemp('tf_p7_');
    engine = FakeLocalInferenceEngine();
    controller = LocalModelController(
      store: LocalModelStore(directoryProvider: () async => temp),
      engine: engine,
    );
    LocalModelRuntime.useForTest(controller);
  });

  tearDown(() async {
    controller.dispose();
    LocalModelRuntime.resetForTest();
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    try {
      if (await temp.exists()) {
        await temp.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows 上偶尔还有句柄没放开；临时目录留给系统清理，不影响断言。
    }
  });

  /// 导一个真文件，但"加载 / 推理"走替身。
  Future<void> adoptModel() async {
    await controller.initialize();
    final String target = await controller.store.preparedTempPath();
    await File(target).writeAsBytes(_gguf());
    await controller.store.adoptPrepared(
      displayName: 'Qwen3.5 0.8B',
      availableBytes: 1 << 30,
    );
    // 导入只到"文件已检查"；重新读一次，让 controller 的状态跟 store 对齐。
    await controller.initialize();
  }

  Future<void> pumpAssistant(WidgetTester tester) async {
    // 先把冷启动检查跑完（真实文件 I/O 只能在 runAsync 里跑），
    // 页面的 initializeOnce 之后会因幂等直接返回。
    await tester.runAsync(controller.initializeOnce);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AiAssistantPage())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('已加载但未验证：打开助手就补验证，发送时直接用本地模型',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await adoptModel();
      // 模拟"只加载、没验证"的旧状态（旧版本页面、或验证结果丢失）。
      await controller.loadEngine();
    });
    expect(controller.status.stage, LocalModelStage.engineReady);

    await pumpAssistant(tester);
    // 打开页面就会补一次验证（1 次引擎调用），页头切到本地模型；
    // 不能停在"演示模式"——模型就在内存里，只是差一次验证。
    expect(controller.status.usable, isTrue);
    expect(engine.generateCount, 1);
    expect(find.textContaining('当前模型：本地 ·'), findsOneWidget);
    expect(find.textContaining('演示模式'), findsNothing);

    await tester.enterText(find.byType(TextField).first, '你好');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    // 第二次引擎调用是真正的对话推理。
    expect(engine.generateCount, 2);
    expect(controller.status.usable, isTrue);
    expect(find.textContaining('当前模型：本地 ·'), findsOneWidget);
  });

  testWidgets('恢复完成后：页头写本地模型，开场白不再说演示模式',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await adoptModel();
      await controller.loadAndVerify();
      // 模拟进程被杀后重新打开：Dart 状态重建，文件与"想留着"的记录还在。
      final LocalModelStore store =
          LocalModelStore(directoryProvider: () async => temp);
      engine = FakeLocalInferenceEngine();
      controller.dispose();
      controller = LocalModelController(store: store, engine: engine);
      LocalModelRuntime.useForTest(controller);
      await controller.initialize();
      expect(controller.status.usable, isFalse);
      // 页面打开后做的那件事：按上次意图恢复。
      expect(await controller.restoreIfNeeded(), isTrue);
    });

    await pumpAssistant(tester);

    expect(controller.status.stage, LocalModelStage.verified);
    expect(find.textContaining('当前模型：本地 · Qwen3.5 0.8B'), findsOneWidget);
    expect(find.textContaining('演示模式'), findsNothing);
  });

  testWidgets('用户按过卸载：不自动加载，页头显示尚未加载',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await adoptModel();
      await controller.loadAndVerify();
      await controller.unload();
      expect(controller.store.wantsLoaded, isFalse);
    });

    final LocalModelStore store =
        LocalModelStore(directoryProvider: () async => temp);
    engine = FakeLocalInferenceEngine();
    controller.dispose();
    controller = LocalModelController(store: store, engine: engine);
    LocalModelRuntime.useForTest(controller);
    await tester.runAsync(() async {
      await controller.initialize();
      expect(await controller.restoreIfNeeded(), isFalse);
    });

    await pumpAssistant(tester);

    expect(engine.loadCount, 0, reason: '用户卸载过，不能偷偷装回来');
    expect(controller.status.usable, isFalse);
    expect(find.textContaining('尚未加载'), findsWidgets);
  });

  testWidgets('原生引擎被系统释放：对账 + 恢复后仍是本地模型，不留假"已加载"',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      await adoptModel();
      await controller.loadAndVerify();
      // Activity 销毁：原生释放模型，Dart 状态还没收到通知。
      engine.detachForTest();
      expect(controller.status.usable, isTrue, reason: '这正是 P7 的矛盾现场');
      // 回前台时页面做的事：先对账，再按意图恢复。
      await controller.resyncWithEngine();
      expect(controller.status.stage, LocalModelStage.fileOk);
      expect(await controller.restoreIfNeeded(), isTrue);
    });

    await pumpAssistant(tester);

    expect(controller.status.usable, isTrue);
    expect(find.textContaining('当前模型：本地 ·'), findsOneWidget);
    expect(find.textContaining('演示模式'), findsNothing);
  });

  testWidgets('页面打开时会请求恢复，回到前台会先对账再恢复',
      (WidgetTester tester) async {
    final _SpyController spy = _SpyController(
      store: LocalModelStore(directoryProvider: () async => temp),
      engine: FakeLocalInferenceEngine(),
    );
    LocalModelRuntime.useForTest(spy);
    await tester.runAsync(spy.initializeOnce);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AiAssistantPage())),
    );
    await tester.pump();

    expect(spy.restoreCalls, 1, reason: '打开助手就应该试一次恢复');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(spy.resyncCalls, 1, reason: '回前台先和原生对账');
    expect(spy.restoreCalls, 2, reason: '对账之后再恢复一次');
    spy.dispose();
  });
}

/// 只数调用次数，不做任何 I/O：用来验证页面在正确的时机请求了恢复。
/// 恢复本身的行为由 [LocalModelController] 的单元测试盯。
class _SpyController extends LocalModelController {
  _SpyController({required super.store, required super.engine});

  int restoreCalls = 0;
  int resyncCalls = 0;

  @override
  Future<bool> restoreIfNeeded() async {
    restoreCalls++;
    return false;
  }

  @override
  Future<bool> resyncWithEngine() async {
    resyncCalls++;
    return false;
  }
}

/// 最小可解析 GGUF：魔数 + 版本 3 + 3 条元数据。
Uint8List _gguf() {
  final BytesBuilder body = BytesBuilder();

  void u32(int v) => body
      .add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(int v) => body
      .add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
  void str(String s) {
    final List<int> bytes = s.codeUnits;
    u64(bytes.length);
    body.add(bytes);
  }

  body.add(<int>[0x47, 0x47, 0x55, 0x46]);
  u32(3);
  u64(0);
  u64(3);
  str('general.architecture');
  u32(8);
  str('qwen35');
  str('general.name');
  u32(8);
  str('Qwen3.5 0.8B');
  str('qwen35.context_length');
  u32(4);
  u32(4096);

  return body.toBytes();
}
