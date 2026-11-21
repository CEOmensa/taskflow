import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/widgets/event_detail_sheet.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/processed_messages_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/app/app.dart';
import 'support/workbench_nav.dart';

/// V2.7 B4：三类安排的两个「第二入口」。
///
/// B3 验收判定：「查看关联安排只支持任务型」可以接受，但必须作为 B4 的
/// 明确待办补齐——任务型进清单详情，考试与个人安排也要进同一个安排详情，
/// 三类都不能显示「已删除」这类错误状态。B4 拆掉了按类型分流的限制，
/// 本文件就是这条判定的证据：
///
/// 1. 消息页「查看关联安排」：考试 / 个人安排都能进 [ArrangementDetailPage]；
/// 2. 日历事件详情：三类都能「标记完成」，也都能跳到同一个详情页。
///
/// 另外守一条底线：日历上 `EventType.task` 才有「启动专注」，考试与个人
/// 安排不该摆一个「坐下来做两小时」的计时器按钮。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 打开「消息 → 已处理」二级列表。
  Future<void> openProcessed(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('inbox-processed-summary')),
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);
    expect(find.byType(ProcessedMessagesPage), findsOneWidget);
  }

  testWidgets('消息「查看关联安排」：考试与个人安排都进同一个安排详情',
      (WidgetTester tester) async {
    // 两条消息分别转成考试和个人安排：B3 时这两类只能看到
    // 「考试，请在日历中查看」，B4 必须能真的点进去。
    final Arrangement? exam = store.convert(
      'msg-001',
      type: ArrangementType.exam,
      title: '消息转来的考试安排',
      dueAt: DateTime(2026, 11, 16, 9),
    );
    final Arrangement? personal = store.convert(
      'msg-004',
      type: ArrangementType.personal,
      title: '消息转来的个人安排',
      dueAt: DateTime(2026, 11, 16, 11),
    );
    expect(exam, isNotNull);
    expect(personal, isNotNull);

    await openProcessed(tester);

    for (final (String title, String label) in <(String, String)>[
      ('消息转来的考试安排', '考试'),
      ('消息转来的个人安排', '个人安排'),
    ]) {
      final Finder entry = find.text(title);
      if (entry.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          entry,
          300,
          scrollable: pageScrollableOf(ProcessedMessagesPage),
        );
      }
      await tester.tap(entry);
      await settle(tester);

      // 详情面板如实说出关联的是哪一类，不再有「请在日历中查看」。
      expect(find.textContaining('关联安排：$title'), findsOneWidget);
      expect(find.textContaining('请在日历中查看'), findsNothing);

      await tester.tap(find.widgetWithText(PrimaryButton, '查看关联安排'));
      await tester.pumpAndSettle();

      expect(find.text('安排详情'), findsOneWidget,
          reason: '「$label」的关联安排必须能真的打开，不是一句提示');
      expect(find.text(title), findsOneWidget);
      expect(find.text(label), findsOneWidget, reason: '详情页要标出它是「$label」');
      expect(find.text('这条安排已被删除，返回清单可以看到最新状态'), findsNothing,
          reason: '安排还活着，不能显示「已删除」这种错误状态');

      await tester.pageBack();
      await tester.pumpAndSettle();
      await settle(tester);
    }
  });

  testWidgets('已删除安排的考试消息：不给「查看关联安排」，只说安排已删除',
      (WidgetTester tester) async {
    final Arrangement? exam = store.convert(
      'msg-006',
      type: ArrangementType.exam,
      title: '会被删掉的考试安排',
      dueAt: DateTime(2026, 11, 16, 9),
    );
    expect(exam, isNotNull);
    // 消息派生的安排是软删除：原消息还在已处理里，但不再给入口。
    store.removeArrangementSnapshot(exam!.id);

    await openProcessed(tester);
    final Finder entry = find.text('会被删掉的考试安排');
    if (entry.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        entry,
        300,
        scrollable: pageScrollableOf(ProcessedMessagesPage),
      );
    }
    await tester.tap(entry);
    await settle(tester);

    expect(find.text('关联安排已删除'), findsWidgets);
    expect(find.text('查看关联安排'), findsNothing,
        reason: '安排已经删了，不能给一个点了没反应的入口');
  });

  testWidgets('日历事件详情：三类都能标记完成，只有任务给「启动专注」',
      (WidgetTester tester) async {
    final Arrangement exam = store.createArrangement(
      type: ArrangementType.exam,
      title: '日历里的考试',
      dueAt: DateTime(2026, 11, 16, 9),
      durationMinutes: 90,
    );
    final Arrangement task = store.createArrangement(
      type: ArrangementType.task,
      title: '日历里的任务',
      dueAt: DateTime(2026, 11, 16, 13),
      durationMinutes: 30,
    );
    final Arrangement personal = store.createArrangement(
      type: ArrangementType.personal,
      title: '日历里的个人安排',
      dueAt: DateTime(2026, 11, 16, 15),
      durationMinutes: 60,
    );

    CalendarEvent eventOf(Arrangement a) {
      final List<CalendarEvent> matches =
          DemoCalendarStore.instance.events.where((CalendarEvent e) {
        final String recordId = e.sourceTaskId ??
            (e.id.startsWith('task-') ? e.id.substring(5) : e.id);
        return recordId == a.id;
      }).toList();
      expect(matches, hasLength(1), reason: '有时间的安排必须出现在日历上');
      return matches.single;
    }

    final CalendarEvent examEvent = eventOf(exam);
    final CalendarEvent taskEvent = eventOf(task);
    final CalendarEvent personalEvent = eventOf(personal);

    // 直接打开事件详情面板：它现在按 `sourceTaskId ?? id` 回中央 Store 取记录，
    // 三类都能定位到。
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => Column(
            children: <Widget>[
              TextButton(
                onPressed: () => showEventDetailSheet(context, examEvent),
                child: const Text('open-exam'),
              ),
              TextButton(
                onPressed: () => showEventDetailSheet(context, taskEvent),
                child: const Text('open-task'),
              ),
              TextButton(
                onPressed: () => showEventDetailSheet(context, personalEvent),
                child: const Text('open-personal'),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // ① 考试：能标记完成，不给「启动专注」。
    await tester.tap(find.text('open-exam'));
    await tester.pumpAndSettle();
    expect(find.text('查看关联安排'), findsOneWidget);
    expect(find.text('标记完成'), findsOneWidget);
    expect(find.textContaining('启动专注'), findsNothing,
        reason: '考试不是「坐下来做两小时」的事，摆计时器只会误导');
    await tester.tap(find.text('标记完成'));
    await settle(tester);
    expect(store.byId(exam.id)!.isCompleted, isTrue,
        reason: '日历上也要能把考试勾成「考过了」');
    expect(store.byId(exam.id)!.arrangementType, ArrangementType.exam);

    // ② 个人安排：同样能标记完成，同样没有专注计时器。
    await tester.tap(find.text('open-personal'));
    await tester.pumpAndSettle();
    expect(find.text('标记完成'), findsOneWidget);
    expect(find.textContaining('启动专注'), findsNothing);
    await tester.tap(find.text('标记完成'));
    await settle(tester);
    expect(store.byId(personal.id)!.isCompleted, isTrue);
    expect(store.byId(personal.id)!.arrangementType, ArrangementType.personal);

    // ③ 任务：能标记完成，也有「启动专注」。
    await tester.tap(find.text('open-task'));
    await tester.pumpAndSettle();
    expect(find.text('标记完成'), findsOneWidget);
    expect(find.textContaining('启动专注'), findsOneWidget);
    await tester.tap(find.text('标记完成'));
    await settle(tester);
    expect(store.byId(task.id)!.isCompleted, isTrue);
  });

  testWidgets('日历事件详情 →「查看关联安排」：考试进的是安排详情页',
      (WidgetTester tester) async {
    final Arrangement exam = store.createArrangement(
      type: ArrangementType.exam,
      title: '从日历跳过去的考试',
      dueAt: DateTime(2026, 11, 16, 9),
      durationMinutes: 90,
      note: '考场在三教 302',
    );
    final CalendarEvent event = DemoCalendarStore.instance.events
        .firstWhere((CalendarEvent e) => (e.sourceTaskId ?? e.id) == exam.id);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => showEventDetailSheet(context, event),
            child: const Text('open-exam'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('open-exam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看关联安排'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('从日历跳过去的考试'), findsOneWidget);
    expect(find.text('考试'), findsOneWidget);
    expect(find.text('时间'), findsOneWidget, reason: '考试的字段名是「时间」');
    expect(find.text('截止时间'), findsNothing);
    expect(find.text('考场在三教 302'), findsOneWidget);
  });
}
