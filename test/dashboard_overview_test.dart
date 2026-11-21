import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_card.dart';
import 'package:taskflow/design_system/components/progress_ring.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/features/dashboard/presentation/dashboard_page.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/focus_section.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/inbox_stat_card.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/quick_actions_panel.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/today_progress_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/focus_entry.dart';
import 'package:taskflow/shared/models/inbox_filter.dart';
import 'support/workbench_nav.dart';

/// 工作台 · 概览页（策划案 2.1 / 三）。
///
/// 各区块必须**全部到位且顺序正确**：
/// 问候区 → 今日任务进度环 → 今日概览统计 → 重点与今日安排 → 待处理消息 → 快捷操作。
///
/// V2.5 把「重要事项 / 今日学习安排 / 今日待办」三块并成了「重点与今日安排」，
/// 合并规则本身（分组、去重、排序）在 `dashboard_focus_test.dart` 里验；
/// 这里只验页面结构与跨页契约。
///
/// 另外验证三个跨页契约：
/// - 进度环比例来自与任务页同一份数据（勾完一条，环跟着涨）；
/// - 待处理消息卡点进去会**自动应用「未处理」筛选**，不是只跳到消息页；
/// - 快捷操作里的四个入口都真的能到地方。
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

  /// 概览页视口拉高，保证六部分都在同一屏内可比较位置。
  Future<void> openDashboard(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  testWidgets('各区块齐全，且自上而下顺序正确', (WidgetTester tester) async {
    await openDashboard(tester);

    // ① 问候区（大标题 + 日期小字）。固定 09:30，落在「早上好」这一档。
    expect(find.textContaining('早上好'), findsWidgets);
    expect(find.text('2026年 11月15日 周日'), findsOneWidget);

    // ② 进度环
    expect(find.byType(TodayProgressCard), findsOneWidget);
    expect(find.byType(ProgressRing), findsWidgets);

    // ③ 今日概览统计条（原始计数，和进度环的比例不重复）
    expect(find.text('今日概览'), findsOneWidget);

    // ④ 重点与今日安排（V2.5 由三块合并）
    expect(find.text('重点与今日安排'), findsOneWidget);
    expect(find.byType(FocusSection), findsOneWidget);

    // ⑤ 待处理消息统计
    expect(find.byType(InboxStatCard), findsOneWidget);

    // ⑥ 快捷操作
    expect(find.text('快捷操作'), findsOneWidget);
    expect(find.byType(QuickActionsPanel), findsOneWidget);

    // 顺序：进度环 → 重点与今日安排 → 消息统计 → 快捷操作
    final double ringY = tester.getTopLeft(find.byType(TodayProgressCard)).dy;
    final double focusY = tester.getTopLeft(find.byType(FocusSection)).dy;
    final double inboxY = tester.getTopLeft(find.byType(InboxStatCard)).dy;
    final double quickY = tester.getTopLeft(find.byType(QuickActionsPanel)).dy;
    expect(ringY, lessThan(focusY), reason: '进度环应在重点与今日安排之上');
    expect(focusY, lessThan(inboxY), reason: '重点与今日安排应在消息统计之上');
    expect(inboxY, lessThan(quickY), reason: '消息统计应在快捷操作之上');
  });

  testWidgets('进度环与任务页同一份数据：勾完一条，比例上升',
      (WidgetTester tester) async {
    await openDashboard(tester);

    double ringValue() => tester
        .widgetList<ProgressRing>(find.byType(ProgressRing))
        .first
        .value;

    final double before = ringValue();

    // 到任务页勾掉一条**今天且未完成**的任务（task-001 到期时间在今天 23:59）。
    // 不能随便点第一张卡：那可能是未来某天的任务，勾完今天的比例不会变。
    await openWorkbenchTab(tester, '任务');
    final Finder circle = find
        .descendant(
          of: find.ancestor(
            of: find.text('高等数学第 3 章习题'),
            matching: find.byType(ArrangementCard),
          ),
          matching: find.byType(InkResponse),
        )
        .first;
    await tester.tap(circle);
    await tester.pump();
    // 勾选有三段式反馈（停留 → 收起），把动画推完。
    await tester.pump(const Duration(milliseconds: 1200));

    // 回概览看环。
    await openWorkbenchTab(tester, '概览');
    final double after = ringValue();

    expect(after, greaterThan(before),
        reason: '勾掉一条后进度环比例必须上升，说明读的是同一份任务数据');
  });

  testWidgets('待处理消息卡：四类统计各自独立，数字来自共享消息源',
      (WidgetTester tester) async {
    await openDashboard(tester);

    final DemoInboxStore store = DemoInboxStore.instance;
    final int pending = store.pendingCount;
    expect(pending, greaterThan(0), reason: '演示数据里应当有待处理消息');
    expect(find.textContaining('$pending 条消息等你处理'), findsOneWidget);

    // 验收清单 4.2：四类状态必须分开给数，不能揉成一个「未处理」。
    expect(find.text('待识别'), findsOneWidget);
    expect(find.text('待确认'), findsOneWidget);
    expect(find.text('疑似重复'), findsOneWidget);
    expect(find.text('已生成任务'), findsOneWidget);

    // 卡片里的数字必须等于 store 按同一个筛选口径算出来的条数。
    final List<String> texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(InboxStatCard),
            matching: find.byType(Text),
          ),
        )
        .map((Text t) => t.data)
        .whereType<String>()
        .toList();
    for (final InboxFilter filter in <InboxFilter>[
      InboxFilter.analyzing,
      InboxFilter.review,
      InboxFilter.duplicate,
      InboxFilter.converted,
    ]) {
      expect(
        texts,
        contains('${store.countOf(filter)}'),
        reason: '「${filter.label}」格子的数字应当与 store 的统计一致',
      );
    }
  });

  testWidgets('点待处理消息卡：跳到消息 Tab 并直接落在待处理列表',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.tap(find.byType(InboxStatCard));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 已经在消息 Tab：V2.7 B3 起一级页面就是「待处理 + 已处理汇总卡」，
    // 进来第一眼看到的就是待处理，不需要再切筛选。
    expect(find.text('待处理'), findsOneWidget);
    final int pending = DemoInboxStore.instance.pendingCount;
    expect(find.text('共 $pending 条'), findsOneWidget);
  });

  testWidgets('快捷操作四项齐全：任务 / 考试 / 个人安排 / 导入消息',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.scrollUntilVisible(
      find.byType(QuickActionsPanel),
      300,
      scrollable: pageScrollableOf(DashboardPage),
    );
    await tester.pumpAndSettle();

    // 验收清单要求「三类东西都能从同一个入口建」，所以按钮必须齐四个。
    for (final String label in <String>['添加任务', '添加考试', '个人安排', '导入消息']) {
      expect(
        find.descendant(
          of: find.byType(QuickActionsPanel),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: '快捷操作缺少「$label」',
      );
    }
  });

  testWidgets('快捷操作「添加任务」打开快速添加面板，默认是任务类型',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.scrollUntilVisible(
      find.byType(QuickActionsPanel),
      300,
      scrollable: pageScrollableOf(DashboardPage),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加任务'));
    await tester.pumpAndSettle();

    expect(find.byType(QuickAddSheet), findsOneWidget);
    expect(tester.widget<QuickAddSheet>(find.byType(QuickAddSheet)).initialKind,
        QuickAddKind.task);
    // 任务类型的提交按钮写「加入任务列表」，与日历两类区分开。
    expect(find.text('加入任务列表'), findsOneWidget);
  });

  testWidgets('快捷操作「添加考试」带着考试类型直接打开面板',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.scrollUntilVisible(
      find.byType(QuickActionsPanel),
      300,
      scrollable: pageScrollableOf(DashboardPage),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加考试'));
    await tester.pumpAndSettle();

    expect(find.byType(QuickAddSheet), findsOneWidget);
    expect(tester.widget<QuickAddSheet>(find.byType(QuickAddSheet)).initialKind,
        QuickAddKind.exam);
    // 考试不进任务列表，按钮文案是「加入日历」。
    expect(find.text('加入日历'), findsOneWidget);
    expect(find.text('类型：考试'), findsOneWidget);
  });

  testWidgets('快捷操作「个人安排」带着个人安排类型直接打开面板',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.scrollUntilVisible(
      find.byType(QuickActionsPanel),
      300,
      scrollable: pageScrollableOf(DashboardPage),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(QuickActionsPanel),
        matching: find.text('个人安排'),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.widget<QuickAddSheet>(find.byType(QuickAddSheet)).initialKind,
        QuickAddKind.personal);
    expect(find.text('类型：个人安排'), findsOneWidget);
  });

  testWidgets('快捷操作「导入消息」进入消息 Tab 的待处理列表',
      (WidgetTester tester) async {
    await openDashboard(tester);

    await tester.scrollUntilVisible(
      find.byType(QuickActionsPanel),
      300,
      scrollable: pageScrollableOf(DashboardPage),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('导入消息'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('待处理'), findsOneWidget);
    final int pending = DemoInboxStore.instance.pendingCount;
    expect(find.text('共 $pending 条'), findsOneWidget);
  });

  testWidgets('重点与今日安排为空时给一句说明，不留空白',
      (WidgetTester tester) async {
    // 直接单测组件空态：真实页面里今天必有事件，构造为空更直接。
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(20),
            child: FocusSection(
              entries: const <FocusEntry>[],
              onTap: (_) {},
              onToggle: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('眼下没有要赶的事'), findsOneWidget);
    expect(find.byType(AppCard), findsOneWidget);
  });
}
