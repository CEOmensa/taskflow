import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/recent_arrangements_section.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 概览页「近期安排」的直达入口（V2.7 B5）。
///
/// B4 之前：任务行进 `TaskDetailPage`，考试 / 个人安排打开日历的事件面板
/// ——同一个列表里的两行点进去是两种完全不同的界面，用户得重新找字段。
///
/// B5 起：**三类都进同一个 `ArrangementDetailPage`**，页面只按 id 读
/// [ArrangementStore]，不拿旧快照硬画。这个测试守的就是这条：
/// 无论点哪一类，落到的都是同一个详情页，且字段名按类型说人话
/// （任务「截止时间」、考试与个人安排「时间」）。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  /// 视口拉高，让整块「近期安排」都在首屏，不必反复滚动。
  Future<void> openDashboard(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    tester.view.devicePixelRatio = 1.0;
    // 高视口：B5 的「近期安排」是完整卡片，一屏放得下才不用来回滚动
    // （ListView 会把滚出视口的区块回收，断言就只剩「找不到」）。
    tester.view.physicalSize = const Size(1000, 4200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  /// 「近期安排」里某个标题（限定在这个组件内，
  /// 免得命中任务页或其他区块里同名的那一条）。
  Finder recentRow(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  testWidgets('点任务行：进统一安排详情，字段名说「截止时间」',
      (WidgetTester tester) async {
    await openDashboard(tester);

    // task-001 今天 23:59 截止，一定在「今天」组里。
    final Finder row = recentRow('高等数学第 3 章习题');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget,
        reason: '点这一行应当进安排详情，而不是只切到任务 Tab');
    expect(find.text('高等数学第 3 章习题'), findsWidgets);
    // 详情页独有的字段，证明真的到了详情而不是列表。
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('来源信息'), findsOneWidget);

    // 返回后还在概览页，没有被悄悄切到别的 Tab。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('近期安排'), findsOneWidget);
  });

  testWidgets('点「今天」组的另一条任务行：同样直达同一个详情页',
      (WidgetTester tester) async {
    await openDashboard(tester);

    final Finder row = recentRow('英语四级词汇 List 5');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('今天 21:30'), findsWidgets);
  });

  testWidgets('点个人安排行：也进同一个详情页，字段名说「时间」而不是「截止时间」',
      (WidgetTester tester) async {
    await openDashboard(tester);

    // 加一条今天的个人安排：它不进任务投影，但会进统一数据源，
    // 所以概览里应当立刻出现。
    // 标题不能叫「社团例会」——演示数据里明天本来就有一场同名活动
    // （personal-002），那样就分不清点到的是哪一条了。
    // B6 起没有「日历独立事件」这条中间层：三类都走 createArrangement，
    // 写完立刻出现在概览（同一份 confirmedArrangements）。
    await ArrangementStore.instance.createArrangement(
      id: 'ev-social',
      type: ArrangementType.personal,
      title: '班级团建',
      dueAt: DateTime(2026, 11, 15, 19),
      durationMinutes: 60,
    );
    await tester.pumpAndSettle();

    final Finder row = recentRow('班级团建');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget,
        reason: '个人安排也走统一详情页，不再打开日历事件面板');
    expect(find.text('时间'), findsOneWidget,
        reason: '个人安排被占住的是一段时间，没有「截止」语义');
    expect(find.text('截止时间'), findsNothing);
    expect(find.text('个人安排'), findsWidgets, reason: '详情页要有类型标签');
  });
}
