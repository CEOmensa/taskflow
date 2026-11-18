import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/task_card.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';

/// 概览页的直达入口（第十八轮）。
///
/// 改之前：点「重要事项」卡片或「今日待办」卡片，都只是切到任务 Tab，
/// 用户还得在整张列表里找那一条——列表一长，这等于没导航。
///
/// 现在：
/// - 任务类事项 → 直接进那条任务的详情页；
/// - 考试 / 个人安排类事项 → 打开事件详情面板（与日历页点事件一致）；
/// - 今日待办的卡片 → 也直接进详情。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  /// 视口拉高，让「重要事项」和「今日待办」都在首屏，不必反复滚动。
  Future<void> openDashboard(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  testWidgets('点「重要事项」里的任务卡片：直接进这条任务的详情',
      (WidgetTester tester) async {
    await openDashboard(tester);

    // task-001 今天 23:59 截止，一定在重要事项里。
    final Finder highlight = find.text('高等数学第 3 章习题').first;
    await tester.ensureVisible(highlight);
    await tester.pumpAndSettle();
    await tester.tap(highlight);
    await tester.pumpAndSettle();

    expect(find.text('任务详情'), findsOneWidget,
        reason: '点重要事项应当进详情，而不是只切到任务 Tab');
    expect(find.text('高等数学第 3 章习题'), findsWidgets);
    // 详情页独有的字段，证明真的到了详情而不是列表。
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('来源信息'), findsOneWidget);

    // 返回后还在概览页，没有被悄悄切到别的 Tab。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('重要事项'), findsOneWidget);
  });

  testWidgets('点「今日待办」的卡片：同样直达详情',
      (WidgetTester tester) async {
    await openDashboard(tester);

    final Finder card = find.descendant(
      of: find.byType(TaskCard),
      matching: find.text('英语四级词汇 List 5'),
    );
    expect(card, findsOneWidget);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(find.text('任务详情'), findsOneWidget);
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('今天 21:30'), findsOneWidget);
  });

  testWidgets('点「重要事项」里的个人安排：打开事件详情面板',
      (WidgetTester tester) async {
    await openDashboard(tester);

    // 加一条今天的个人安排：它不进任务页，只会出现在重要事项和日历里。
    DemoCalendarStore.instance.addEvent(
      CalendarEvent(
        id: 'ev-social',
        title: '社团例会',
        date: DateTime(2026, 11, 15),
        startLabel: '19:00',
        endLabel: '20:00',
        type: EventType.personal,
      ),
    );
    await tester.pumpAndSettle();

    final Finder item = find.text('社团例会');
    expect(item, findsOneWidget);
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    await tester.tap(item);
    await tester.pumpAndSettle();

    // 与日历页点事件打开的是同一个面板：有「地点」「备注」两行。
    expect(find.text('地点'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget);
    expect(find.text('社团例会'), findsWidgets);
    expect(find.text('任务详情'), findsNothing,
        reason: '个人安排不是任务，不该进任务详情');
  });
}
