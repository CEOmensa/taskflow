import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/dashboard/presentation/dashboard_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'support/workbench_nav.dart';

/// 第三轮验收整改的回归测试：
/// - 首页与任务页共用一份演示数据（增删勾选后另一页同步变）；
/// - 快速添加不编造截止时间；
/// - 应用一直开着时，跨分钟 / 跨天会自动刷新；
/// - 消息页不再显示任何 AI 过程态（V2.7 B3 起「待识别 / 待确认 / 疑似重复」下线）。
///
/// 时间用 [AppClock] 注入，否则 `pump(Duration)` 只推进 fake async 的计时器，
/// `DateTime.now()` 根本不动，跨分钟刷新永远测不到。
void main() {
  setUp(() {
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  /// 兼容旧用例的导航入口：把图标映射到重构后的位置。
  ///
  /// 任务 / 消息已经不在底部导航里，它们现在是工作台的子 Tab；
  /// 其余图标（日历、我的）仍然直接点底部栏目。
  Future<void> openTab(WidgetTester tester, IconData icon) async {
    if (icon == Icons.assignment_outlined) {
      await openWorkbenchTab(tester, '任务');
      return;
    }
    if (icon == Icons.inbox_outlined) {
      await openWorkbenchTab(tester, '消息');
      return;
    }
    if (icon == Icons.home_outlined) {
      await openWorkbenchTab(tester, '概览');
      return;
    }
    await tester.tap(find.byIcon(icon));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> flushSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  /// 首页「今日待办」标题旁的「N 项待完成」。
  int pendingCount(WidgetTester tester) {
    final Finder finder = find.textContaining('项待完成');
    expect(finder, findsOneWidget, reason: '应能在首页读到待办数量');
    final Text text = tester.widget<Text>(finder);
    final Match? match = RegExp(r'(\d+)\s*项待完成').firstMatch(text.data!);
    expect(match, isNotNull);
    return int.parse(match!.group(1)!);
  }

  /// 首页内容较长，待办区在首屏之外，读之前先滚过去。
  Future<void> scrollToTodayTodo(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.textContaining('项待完成'),
      320,
      scrollable: pageScrollableOf(DashboardPage),
      maxScrolls: 30,
    );
    await tester.pump();
  }

  testWidgets('任务页勾选后，首页今日待办数量同步减少', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await scrollToTodayTodo(tester);
    final int before = pendingCount(tester);

    // 去任务页勾掉一条「今天」的任务
    await openTab(tester, Icons.assignment_outlined);
    final Finder card = find.ancestor(
      of: find.text('英语四级词汇 List 5'),
      matching: find.byType(ArrangementCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: card, matching: find.byType(InkResponse)).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await flushSnackBar(tester);

    // 回首页：数量必须立刻跟着变，而不是等重启
    await openTab(tester, Icons.home_outlined);
    await scrollToTodayTodo(tester);
    expect(pendingCount(tester), before - 1);

    // 概览卡里的「待完成」也应同步（同一次聚合）
    expect(DemoTaskStore.instance.pendingTotal,
        lessThan(DemoTaskStore.instance.total));
  });

  testWidgets('任务页删除后，首页不再显示该任务', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 首页待办区在首屏之外，先滚过去确认它确实显示着这条任务
    await scrollToTodayTodo(tester);
    expect(find.text('英语四级词汇 List 5'), findsWidgets);

    await openTab(tester, Icons.assignment_outlined);
    final Finder card = find.ancestor(
      of: find.text('英语四级词汇 List 5'),
      matching: find.byType(ArrangementCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.drag(card, const Offset(-500, 0));
    await tester.pumpAndSettle();
    // 第七轮起左滑先弹确认，确认后才真的移除
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();
    await flushSnackBar(tester);

    await openTab(tester, Icons.home_outlined);
    await tester.pumpAndSettle();
    expect(find.text('英语四级词汇 List 5'), findsNothing);
  });

  testWidgets('快速添加的任务没有截止时间，也不会计入今日待办',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await scrollToTodayTodo(tester);
    final int before = pendingCount(tester);

    await openTab(tester, Icons.assignment_outlined);
    await tester.enterText(find.byType(TextFormField), '写一份实验报告提纲');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('写一份实验报告提纲'), findsOneWidget);
    // 没有替用户编一个「一小时后」的截止时间
    expect(find.textContaining('未设置截止时间'), findsWidgets);
    await flushSnackBar(tester);

    // 没有截止时间 → 不属于「今天」，首页待办数量不该变
    await openTab(tester, Icons.home_outlined);
    await scrollToTodayTodo(tester);
    expect(pendingCount(tester), before);
  });

  testWidgets('应用一直开着时，跨分钟会自动刷新（不需要重启）',
      (WidgetTester tester) async {
    DateTime fake = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => fake);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('早上好'), findsOneWidget);

    // 用户没动应用，只是时间过去了
    fake = DateTime(2026, 11, 15, 15, 10);
    await tester.pump(const Duration(seconds: 21));
    await tester.pump();

    expect(find.textContaining('下午好'), findsOneWidget);
    expect(find.textContaining('早上好'), findsNothing);
  });

  testWidgets('跨天后首页日期自动变成新的一天', (WidgetTester tester) async {
    DateTime fake = DateTime(2026, 11, 15, 23, 50);
    AppClock.use(() => fake);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('11月15日'), findsWidgets);

    fake = DateTime(2026, 11, 16, 0, 5);
    await tester.pump(const Duration(seconds: 21));
    await tester.pump();

    expect(find.textContaining('11月16日'), findsWidgets);
    expect(find.textContaining('11月15日'), findsNothing);
  });

  testWidgets('从后台切回前台会立即刷新时间', (WidgetTester tester) async {
    DateTime fake = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => fake);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    expect(find.textContaining('早上好'), findsOneWidget);

    // 生命周期必须按合法顺序走：resumed → inactive → hidden → paused，
    // 反向同样要逐级恢复，否则框架断言会直接报「非法状态迁移」。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    // 在后台待了一段时间（这里只 pump 了一帧，轮询计时器不会触发，
    // 所以刷新只能来自「回到前台」这条路径）
    fake = DateTime(2026, 11, 15, 20, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(find.textContaining('晚上好'), findsOneWidget);
  });

  testWidgets('消息页不再显示任何 AI 过程态，不会让人以为真在跑',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.inbox_outlined);
    await tester.pump(const Duration(milliseconds: 300));

    // V2.7 B3：待识别 / 待确认 / 疑似重复 / 已生成任务 全部下线，
    // 界面上不该再出现任何「AI 在跑」的说法。
    // 只看消息页自己的子树：工作台还保活着概览页，那里的文案不属于这一页。
    expect(
      find.descendant(
        of: find.byType(InboxPage),
        matching: find.textContaining('AI'),
      ),
      findsNothing,
    );
    expect(find.text('已生成任务'), findsNothing);
    expect(find.text('待确认'), findsNothing);
    expect(find.text('疑似重复'), findsNothing);
  });

  testWidgets('1.35 倍字体 + 多条今日事件时，首页时间轴不溢出',
      (WidgetTester tester) async {
    // 早上 8 点：当天三条事件全都还没结束，时间轴会撑出多张卡
    AppClock.use(() => DateTime(2026, 11, 15, 8, 0));
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    addTearDown(() => tester.view.resetDevicePixelRatio());

    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(
        size: Size(360, 640),
        devicePixelRatio: 3.0,
        textScaler: TextScaler.linear(1.35),
      ),
      child: TaskFlowApp(),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
