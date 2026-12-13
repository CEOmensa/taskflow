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
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';

/// AI 助手页开头那句自述，必须跟着**真实**模型状态走。
///
/// 这里守的是一条硬口径：界面不能一边跑本地模型一边说"演示模式"，
/// 也不能反过来在没加载时暗示"由本地模型生成"。两句话都只描述此刻为真的事。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  late Directory temp;
  late LocalModelController controller;
  late FakeLocalInferenceEngine engine;

  setUp(() async {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    temp = await Directory.systemTemp.createTemp('tf_greeting_');
    engine = FakeLocalInferenceEngine();
    controller = LocalModelController(
      store: LocalModelStore(directoryProvider: () async => temp),
      engine: engine,
    );
    LocalModelRuntime.useForTest(controller);
  });

  tearDown(() async {
    LocalModelRuntime.resetForTest();
    controller.dispose();
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  Future<void> pumpAssistant(WidgetTester tester) async {
    await tester.runAsync(controller.initializeOnce);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AiAssistantPage())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 把模型推到"可用"：导入真文件 → 加载 → 跑通一次推理。
  Future<void> makeModelUsable(WidgetTester tester) async {
    await tester.runAsync(() async {
      final String target = await controller.store.preparedTempPath();
      await File(target).writeAsBytes(_gguf());
      await controller.store.adoptPrepared(
        displayName: 'Qwen3.5 0.8B',
        availableBytes: 1 << 30,
      );
      await controller.initialize();
      await controller.loadEngine();
      await controller.runSmokeTest();
    });
  }

  testWidgets('模型不可用时：开头写演示模式，不暗示本地模型在跑',
      (WidgetTester tester) async {
    await pumpAssistant(tester);

    expect(find.textContaining('演示模式'), findsWidgets);
    expect(find.textContaining('本地模型已加载'), findsNothing);
  });

  testWidgets('模型可用时：开头改成"本地模型已加载"，不再出现演示模式',
      (WidgetTester tester) async {
    await makeModelUsable(tester);
    expect(controller.status.usable, isTrue);

    await pumpAssistant(tester);

    expect(find.textContaining('本地模型已加载'), findsOneWidget);
    expect(find.textContaining('演示模式'), findsNothing);
  });

  testWidgets('页面活着时模型加载完成：开头那句跟着改，不需要重开页面',
      (WidgetTester tester) async {
    await pumpAssistant(tester);
    expect(find.textContaining('演示模式'), findsWidgets);

    // 用户去模型页加载完、回到助手页（这里是同一页实例，模型自己变可用）。
    await makeModelUsable(tester);
    await tester.pump();

    expect(find.textContaining('本地模型已加载'), findsOneWidget);
    expect(find.textContaining('演示模式'), findsNothing);
  });

  testWidgets('用户已经说过话：不回头篡改历史里的开场白',
      (WidgetTester tester) async {
    await pumpAssistant(tester);

    await tester.enterText(find.byType(TextField).first, '帮我安排今天');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
    // 演示回复有 450ms 思考期 + 逐段吐字，这里只求"用户消息已入列"。
    await tester.pump(const Duration(milliseconds: 600));

    await makeModelUsable(tester);
    await tester.pump();

    // 开场白保留当时的真实状态：那时确实没有模型。
    expect(find.textContaining('演示模式'), findsWidgets);
    expect(find.textContaining('本地模型已加载'), findsNothing);
  });
}

/// 最小可解析 GGUF：魔数 + 版本 3 + 3 条元数据。
Uint8List _gguf() {
  final BytesBuilder body = BytesBuilder();

  void u8(int v) => body.addByte(v);
  void u32(int v) =>
      body.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(int v) =>
      body.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
  void str(String s) {
    final List<int> bytes = s.codeUnits;
    u64(bytes.length);
    body.add(bytes);
  }

  u8(0x47);
  u8(0x47);
  u8(0x55);
  u8(0x46);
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
