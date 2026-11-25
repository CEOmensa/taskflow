import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_text_field.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/today_progress_summary.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';

import 'support/workbench_nav.dart';

/// V2.10 工作台合并验收：**取消独立概览页，清单成为唯一入口**。
///
/// 这里验的是「结构」——页面数量、默认页、返回键、状态保留、入口是否还在；
/// 今日进度的数字口径在 `checklist_today_progress_test.dart` 单独验。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  int selectedTab(WidgetTester tester) => tester
      .widget<AppSegmentedControl>(find.byType(AppSegmentedControl))
      .selectedIndex;

  testWidgets('顶部只有清单 / 消息，默认进清单，不再有概览的区块',
      (WidgetTester tester) async {
    await openApp(tester);

    final Finder segments = find.byType(AppSegmentedControl);
    expect(segments, findsOneWidget);
    expect(
      find.descendant(of: segments, matching: find.text('清单')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segments, matching: find.text('消息')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: segments, matching: find.text('概览')),
      findsNothing,
    );
    expect(selectedTab(tester), 0, reason: '默认选中清单');

    expect(find.byType(TasksPage), findsOneWidget);
    expect(find.byType(TodayProgressSummary), findsOneWidget);

    // 概览的四个区块里，只有「今日进度」该留下。
    for (final String gone in <String>[
      '近期安排',
      '快捷操作',
      '早上好',
      '下午好',
      '晚上好',
      '今日概览',
    ]) {
      expect(find.textContaining(gone), findsNothing,
          reason: '「$gone」属于已取消的概览页，合并后不该再出现');
    }
  });

  testWidgets('今日进度在页面最上方，位于快速添加输入栏之前',
      (WidgetTester tester) async {
    await openApp(tester);

    final double progressY =
        tester.getTopLeft(find.byType(TodayProgressSummary)).dy;
    final double quickAddY =
        tester.getTopLeft(find.byType(AppTextField).first).dy;

    expect(progressY, lessThan(quickAddY),
        reason: '「今日进度」要放在清单上方，先看整体再看具体安排');
  });

  testWidgets('只有一份安排列表：清单自己的分组，没有第二份「近期安排」',
      (WidgetTester tester) async {
    await openApp(tester);

    // 清单的分组头在，数量只有一份；页面上不存在另一个列表标题。
    expect(find.textContaining('今天 ·'), findsWidgets);
    expect(find.text('近期安排'), findsNothing);
    expect(find.text('全部安排'), findsNothing);
  });

  testWidgets('消息页仍可到达，导入入口还在；返回键先回清单',
      (WidgetTester tester) async {
    await openApp(tester);

    await openWorkbenchTab(tester, '消息');
    expect(selectedTab(tester), 1);
    expect(find.byType(InboxPage), findsOneWidget);
    // 消息页自身的导入按钮（不是清单里的快捷宫格）。
    expect(find.byKey(const Key('inbox-import')), findsOneWidget);

    // Android 返回键：消息 → 清单，返回被消费，页面不退出。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(selectedTab(tester), 0);
    expect(find.byType(TasksPage), findsOneWidget);
  });

  testWidgets('清单页返回交由外层导航处理（不再有回概览这一步）',
      (WidgetTester tester) async {
    await openApp(tester);
    expect(selectedTab(tester), 0);

    // 第一页直接交给外层：仍在工作台，页面没有变化。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(selectedTab(tester), 0);
    expect(find.byType(TasksPage), findsOneWidget);
  });

  testWidgets('两个子页都有全局快速添加按钮，列表底部给它留了位置',
      (WidgetTester tester) async {
    await openApp(tester);
    expect(find.byType(QuickAddFab), findsOneWidget);

    // 列表底部内边距 ≥ 96：最后一项能滚到 FAB 上方，不被挡住。
    final ListView list = tester.widget<ListView>(
      find
          .descendant(
            of: find.byType(TasksPage),
            matching: find.byType(ListView),
          )
          .first,
    );
    expect(
      (list.padding! as EdgeInsets).bottom,
      greaterThanOrEqualTo(96),
      reason: '底部留白是「FAB 不遮最后一项」的实现契约',
    );

    await openWorkbenchTab(tester, '消息');
    expect(find.byType(QuickAddFab), findsOneWidget);
    expect(find.byType(QuickAddFab), findsOneWidget,
        reason: '切页后全局添加入口仍在，且只有一份');
  });

  testWidgets('筛选状态在切到消息再切回、以及切底部栏目后仍保留',
      (WidgetTester tester) async {
    await openApp(tester);

    await tester.tap(find.widgetWithText(AppFilterChip, '已完成'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppFilterChip>(
        find.widgetWithText(AppFilterChip, '已完成'),
      ).selected,
      isTrue,
    );

    await openWorkbenchTab(tester, '消息');
    await openWorkbenchTab(tester, '清单');
    expect(
      tester.widget<AppFilterChip>(
        find.widgetWithText(AppFilterChip, '已完成'),
      ).selected,
      isTrue,
      reason: 'KeepAlivePage 保住页面，筛选不能被重置成「全部」',
    );

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      tester.widget<AppFilterChip>(
        find.widgetWithText(AppFilterChip, '已完成'),
      ).selected,
      isTrue,
      reason: '切到底部其他栏目再回来，清单筛选状态也要还在',
    );
  });
}
