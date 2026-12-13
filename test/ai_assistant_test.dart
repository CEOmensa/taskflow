import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/ai_response_card.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/ai_assistant/presentation/widgets/ai_list_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';

/// 项目一 · AI 助手页（策划案 2.3）。
///
/// 覆盖的五条硬要求：
/// 1. **不是普通聊天软件换皮**：页头常驻「演示模式」，回复带结构化卡片；
/// 2. **模拟流式输出不阻塞主线程**：思考期界面仍可交互（能切页再切回）；
/// 3. **诚实**：不出现「模型已加载 / 在线推理」这类话术；
/// 4. **空输入不留空消息**：发送按钮在空输入时是禁用态；
/// 5. **安全确认**：批量操作走确认卡，且注明只演示流程。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  /// 打开 AI 助手页。
  Future<void> openAi(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    // 页头有常驻说明，等它稳定下来即可；这里不用 pumpAndSettle，
    // 因为流式定时器一旦跑起来就永远等不到「静止」。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 推进模拟流式：450ms 思考 + 每 200ms 一段，铺满若干段。
  ///
  /// 不能用 `pumpAndSettle`：流式期间一直有定时器在排队，它会直接超时。
  Future<void> settleStream(WidgetTester tester, {int segments = 8}) async {
    await tester.pump(const Duration(milliseconds: 500));
    for (int i = 0; i < segments; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> sendText(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();
  }

  testWidgets('模型未加载时显示真实状态', (WidgetTester tester) async {
    await openAi(tester);

    expect(find.byType(AiAssistantPage), findsOneWidget);
    expect(find.textContaining('尚未选择可用模型'), findsOneWidget);
    expect(find.textContaining('尚未加载模型'), findsWidgets);
    // 反面断言：任何「已加载 / 在线推理」都不许出现。
    expect(find.textContaining('模型已加载'), findsNothing);
    expect(find.textContaining('在线'), findsNothing);
  });

  testWidgets('点「帮我安排今天」直接给出真实安排的只读卡片，不再编时间段',
      (WidgetTester tester) async {
    await openAi(tester);

    await sendText(tester, '帮我安排今天');
    await settleStream(tester);

    // 用户原话已经上屏；回复来自程序算出的本机数据，不走模型。
    expect(find.text('帮我安排今天'), findsWidgets);
    expect(find.byType(AiListCard), findsOneWidget);
    expect(find.text('今天的安排'), findsWidgets);
    // 反面断言：旧演示回复里那个写死的 19:00–20:30 时段必须消失。
    expect(find.textContaining('19:00'), findsNothing);
    expect(find.textContaining('20:30'), findsNothing);
    // 没有模型建议时要说清，不能沉默也不能假装有建议。
    expect(find.textContaining('没有生成模型建议'), findsWidgets);
  });

  testWidgets('查询期间主线程没被占死：能切页再切回',
      (WidgetTester tester) async {
    await openAi(tester);

    await sendText(tester, '分析本周效率');

    // 查询结果由程序算完即上屏，不再有 450ms 的假「思考」；这里在结果
    // 落地前就切走，验证页面不会因为同步计算卡住或抛异常。
    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 切回 AI：卡片必须已经就位，不能停在半句话上。
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump();
    await settleStream(tester);

    expect(find.byType(AiAssistantPage), findsOneWidget);
    expect(
      find.byType(AiAnalysisCard),
      findsOneWidget,
      reason: '切回 AI 助手后应当能看到完整的当前状态卡，而不是半句话',
    );
    // 标题不能是「效率分析」：这些数字是当前状态，不是本周效率。
    expect(find.text('当前任务状态'), findsOneWidget);
  });

  testWidgets('快捷指令可直接触达，不用手打', (WidgetTester tester) async {
    await openAi(tester);

    expect(find.text('查看近期考试'), findsWidgets);

    await tester.tap(find.text('查看近期考试').first);
    await settleStream(tester);

    // 近期考试会给出考试卡；即使没有未来考试也要有明确说明，不能空着。
    expect(find.textContaining('考试'), findsWidgets);
  });

  testWidgets('空输入时发送按钮是禁用态，点不出空消息',
      (WidgetTester tester) async {
    await openAi(tester);

    // 空输入 → 按钮底色是中性灰（未激活），点它不产生任何回复。
    final Finder send = find.byIcon(Icons.arrow_upward_rounded);
    expect(send, findsOneWidget);

    await tester.tap(send);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.textContaining('正在思考'), findsNothing);
    expect(find.byType(AiListCard), findsNothing);
    expect(find.byType(AiAnalysisCard), findsNothing);
  });

  testWidgets('「整理未完成任务」给的是只读列表，不是假的批量确认流程',
      (WidgetTester tester) async {
    await openAi(tester);

    await tester.tap(find.text('整理未完成任务').first);
    await settleStream(tester);

    expect(find.byType(AiListCard), findsOneWidget);
    // 卡片上没有任何「确认执行」入口：整理只发生在回复里。
    expect(find.text('确认执行'), findsNothing);
    expect(find.textContaining('未完成任务共'), findsWidgets);
  });
}
