import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/workbench_nav.dart';

/// 清单卡片 → 统一安排详情的直达入口（V2.10 起概览并入清单）。
///
/// B4 之前：任务行进 `TaskDetailPage`，考试 / 个人安排打开日历的事件面板
/// ——同一个列表里的两行点进去是两种完全不同的界面，用户得重新找字段。
///
/// B5 起统一到 `ArrangementDetailPage`，页面只按 id 读 [ArrangementStore]。
/// 概览取消后，**清单是这条链路的唯一列表入口**；这个测试守的就是：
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

  Future<void> openApp(WidgetTester tester) async {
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

  /// 清单里的某个标题（限定在 [TasksPage] 内，免得命中详情页或别的列表）。
  Finder inTasks(String title) => find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );

  /// 把目标滚进视口（ListView 懒构建，视口外的卡片不在树里）。
  Future<void> reveal(WidgetTester tester, String title) async {
    if (inTasks(title).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        inTasks(title),
        400,
        scrollable: pageScrollableOf(TasksPage),
      );
    }
    await tester.ensureVisible(inTasks(title));
    await tester.pumpAndSettle();
  }

  testWidgets('点任务卡片：进统一安排详情，字段名说「截止时间」',
      (WidgetTester tester) async {
    await openApp(tester);

    await reveal(tester, '高等数学第 3 章习题');
    expect(inTasks('高等数学第 3 章习题'), findsOneWidget);
    await tester.tap(inTasks('高等数学第 3 章习题'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget,
        reason: '点卡片应当进安排详情，而不是只切到日历');
    expect(find.text('高等数学第 3 章习题'), findsWidgets);
    // 详情页独有的字段，证明真的到了详情而不是列表。
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('来源信息'), findsOneWidget);

    // 返回后仍在清单页，没有被悄悄切到消息或别的页面。
    // 用顶部胶囊的选中态判断「哪一页在前台」——PageView 两页都保活，
    // 只靠 byType(TasksPage) 无法区分前台页。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(TasksPage), findsOneWidget);
    expect(
      tester
          .widget<AppSegmentedControl>(find.byType(AppSegmentedControl))
          .selectedIndex,
      0,
      reason: '返回后应停留在清单（第 0 页）',
    );
  });

  testWidgets('点另一条今天的任务：同样直达同一个详情页',
      (WidgetTester tester) async {
    await openApp(tester);

    await reveal(tester, '英语四级词汇 List 5');
    await tester.tap(inTasks('英语四级词汇 List 5'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('今天 21:30'), findsWidgets);
  });

  testWidgets('点个人安排卡片：也进同一个详情页，字段名说「时间」而不是「截止时间」',
      (WidgetTester tester) async {
    await openApp(tester);

    // 加一条今天的个人安排：它不在消息来源里，但会进统一数据源，
    // 所以清单里应当立刻出现。
    // 标题不能叫「社团例会」——演示数据里明天本来就有一场同名活动
    // （personal-002），那样就分不清点到的是哪一条了。
    await ArrangementStore.instance.createArrangement(
      id: 'ev-social',
      type: ArrangementType.personal,
      title: '班级团建',
      dueAt: DateTime(2026, 11, 15, 19),
      durationMinutes: 60,
    );
    await tester.pumpAndSettle();

    await reveal(tester, '班级团建');
    expect(inTasks('班级团建'), findsOneWidget);
    await tester.tap(inTasks('班级团建'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget,
        reason: '个人安排也走统一详情页，不再打开日历事件面板');
    expect(find.text('时间'), findsOneWidget,
        reason: '个人安排被占住的是一段时间，没有「截止」语义');
    expect(find.text('截止时间'), findsNothing);
    expect(find.text('个人安排'), findsWidgets, reason: '详情页要有类型标签');
  });
}
