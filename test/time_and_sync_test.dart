import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/dashboard/presentation/recent_arrangements.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/recent_arrangements_section.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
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
      await openWorkbenchTab(tester, '清单');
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

  /// 概览「近期安排」里的某条标题（限定组件内，避免命中任务页同名卡片）。
  Finder recentTitle(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  /// 概览里某条安排所在的卡片。
  Finder recentCard(String title) => find.ancestor(
        of: recentTitle(title),
        matching: find.byType(ArrangementCard),
      );

  /// 概览是完整卡片列表，默认 800×600 只能看到前几张。
  /// 这几条用例验的是「同步」，把视口拉高让整块都在树上，省掉反复滚动。
  void useTallViewport(WidgetTester tester) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 4200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('任务页勾选后，概览同步显示为已完成', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final ArrangementStore store = ArrangementStore.instance;
    expect(store.byId('task-003')!.isCompleted, isFalse);
    expect(recentTitle('英语四级词汇 List 5'), findsOneWidget);

    // 去任务页勾掉这条「今天」的任务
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

    expect(store.byId('task-003')!.isCompleted, isTrue);

    // 回首页：同一个 id、同一条记录，标签必须立刻变成「已完成」
    await openTab(tester, Icons.home_outlined);
    await tester.pumpAndSettle();
    expect(recentTitle('英语四级词汇 List 5'), findsOneWidget);
    expect(
      find.descendant(of: recentCard('英语四级词汇 List 5'), matching: find.text('已完成')),
      findsOneWidget,
      reason: '概览读的是同一条安排，勾完必须立刻显示已完成',
    );
  });

  testWidgets('任务页删除后，首页不再显示该任务', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(recentTitle('英语四级词汇 List 5'), findsOneWidget);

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
    expect(recentTitle('英语四级词汇 List 5'), findsNothing,
        reason: '安排被删了，概览里不能还留着它');
  });

  testWidgets('快速添加的任务没有截止时间，也不计入今日进度',
      (WidgetTester tester) async {
    final DateTime now = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => now);
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final ArrangementStore store = ArrangementStore.instance;
    int todayTotal() {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(store.confirmedArrangements, now);
      return progress.completed + progress.pending;
    }

    final int before = todayTotal();

    await openTab(tester, Icons.assignment_outlined);
    await tester.enterText(find.byType(TextFormField), '写一份实验报告提纲');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('写一份实验报告提纲'), findsOneWidget);
    // 没有替用户编一个「一小时后」的截止时间
    expect(find.textContaining('未设置截止时间'), findsWidgets);
    await flushSnackBar(tester);

    // 没有截止时间 → 不属于「今天」，今日进度总数不该变
    expect(todayTotal(), before, reason: '没定时间的安排不该被算进今天的分母');
    final Arrangement created = store.confirmedArrangements.firstWhere(
      (Arrangement a) => a.arrangementTitle == '写一份实验报告提纲',
    );
    expect(created.dueAt, isNull);

    // 但它确实出现在概览的「无明确时间」组里
    await openTab(tester, Icons.home_outlined);
    await tester.pumpAndSettle();
    expect(recentTitle('写一份实验报告提纲'), findsOneWidget);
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
    //
    // B7 起消息页多了一行「AI 接管」入口——那是**功能开关**，不是过程态，
    // 所以这里改成逐条点名旧过程态，而不是粗暴地禁掉所有含「AI」的文字。
    for (final String legacy in <String>[
      'AI 提取中',
      '识别失败',
      '待确认',
      '待识别',
      '疑似重复',
      '已生成任务',
      '已归档',
    ]) {
      expect(
        find.descendant(
          of: find.byType(InboxPage),
          matching: find.textContaining(legacy),
        ),
        findsNothing,
        reason: '消息页不该再出现旧过程态：$legacy',
      );
    }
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
