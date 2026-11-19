import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/focus_section.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';

/// 概览页「重点与今日安排」的直达入口。
///
/// 改之前（第十八轮）：点「重要事项」卡片或「今日待办」卡片，都只是切到
/// 任务 Tab，用户还得在整张列表里找那一条——列表一长，这等于没导航。
///
/// 现在（V2.5 合并后）：三种行共用一个点击行为——
/// - 任务行 → 直接进那条任务的详情页；
/// - 考试 / 个人安排 / 学习计划行 → 打开事件详情面板（与日历页点事件一致）。
///
/// 合并本身不许把这个入口弄丢：原来「重要事项」能直达详情，「今日待办」
/// 也能直达详情，合成一块之后两种行都必须还能直达。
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

  /// 视口拉高，让整块「重点与今日安排」都在首屏，不必反复滚动。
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

  /// 「重点与今日安排」里某一行（用标题定位，限定在 FocusSection 内，
  /// 免得命中任务页或其他区块里同名的那一条）。
  Finder focusRow(String title) => find.descendant(
        of: find.byType(FocusSection),
        matching: find.text(title),
      );

  testWidgets('点任务行：直接进这条任务的详情', (WidgetTester tester) async {
    await openDashboard(tester);

    // task-001 今天 23:59 截止，一定在「今日」组里。
    final Finder row = focusRow('高等数学第 3 章习题');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('任务详情'), findsOneWidget,
        reason: '点这一行应当进详情，而不是只切到任务 Tab');
    expect(find.text('高等数学第 3 章习题'), findsWidgets);
    // 详情页独有的字段，证明真的到了详情而不是列表。
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('来源信息'), findsOneWidget);

    // 返回后还在概览页，没有被悄悄切到别的 Tab。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('重点与今日安排'), findsOneWidget);
  });

  testWidgets('点「今日」组的另一条任务行：同样直达详情',
      (WidgetTester tester) async {
    await openDashboard(tester);

    final Finder row = focusRow('英语四级词汇 List 5');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('任务详情'), findsOneWidget);
    expect(find.text('截止时间'), findsOneWidget);
    expect(find.text('今天 21:30'), findsWidgets);
  });

  testWidgets('点个人安排行：打开事件详情面板', (WidgetTester tester) async {
    await openDashboard(tester);

    // 加一条今天的个人安排：它不进任务页，只会出现在这块和日历里。
    // 标题不能叫「社团例会」——演示数据里明天本来就有一场同名活动
    // （personal-002），那样就分不清点到的是哪一条了。
    DemoCalendarStore.instance.addEvent(
      CalendarEvent(
        id: 'ev-social',
        title: '班级团建',
        date: DateTime(2026, 11, 15),
        startLabel: '19:00',
        endLabel: '20:00',
        type: EventType.personal,
      ),
    );
    await tester.pumpAndSettle();

    final Finder row = focusRow('班级团建');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    // 与日历页点事件打开的是同一个面板：有「地点」「时间」两行。
    expect(find.text('地点'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget);
    expect(find.text('班级团建'), findsWidgets);
    expect(find.text('任务详情'), findsNothing,
        reason: '个人安排不是任务，不该进任务详情');
  });
}
