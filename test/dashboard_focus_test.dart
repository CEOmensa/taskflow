import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/section_header.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/dashboard/mock/dashboard_mock_data.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/focus_section.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/focus_entry.dart';

/// V2.5：概览「重要事项 + 今日学习安排 + 今日待办」合并为「重点与今日安排」。
///
/// 合并要守住的是**不重复**与**不误合并**这两件相反的事：
/// - 同一条任务只能出现一次；任务派生出的日历事件是任务的投影，
///   不能单独再占一行；
/// - 但「名字像」的任务与学习计划是两件事，绝不按标题合并——
///   按名字合并会把用户真正要做的准备悄悄吞掉。
///
/// 分组的优先级顺序、每条落在哪个组、组内怎么排，都在这一层验完；
/// 页面只负责把 `onTap` / `onToggle` 接到数据源上。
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

  List<FocusEntry> entriesOf() =>
      DashboardMockData.snapshot(fixedNow, DemoTaskStore.instance.items)
          .focusEntries;

  FocusEntry entryOf(String taskId) => entriesOf()
      .firstWhere((FocusEntry e) => e.taskId == taskId);

  test('同一条任务只出现一次，任务派生的事件不再单独占位', () {
    final List<FocusEntry> entries = entriesOf();
    final List<String> taskIds = entries
        .map((FocusEntry e) => e.taskId)
        .whereType<String>()
        .toList();

    expect(taskIds.length, taskIds.toSet().length,
        reason: '同一个任务 id 在「重点与今日安排」里只能出现一次');
    expect(
      entries.where((FocusEntry e) =>
          e.eventId != null && e.eventId!.startsWith('task-')),
      isEmpty,
      reason: '任务派生事件（id 形如 task-<任务id>）是任务在日历上的投影，'
          '由任务那条代表即可',
    );
  });

  test('分组：逾期 / 今日 / 即将到来，各归各位', () {
    // task-006 昨天 17:00 截止 → 已逾期
    expect(entryOf('task-006').group, FocusGroup.overdue);
    // task-003 今天 21:30 → 今日
    expect(entryOf('task-003').group, FocusGroup.today);
    // task-002 明天 20:00 → 即将到来
    expect(entryOf('task-002').group, FocusGroup.soon);
    // task-008 在 5 天后：超出 3 天窗口，不该进「重点」
    expect(
      entriesOf().any((FocusEntry e) => e.taskId == 'task-008'),
      isFalse,
      reason: '5 天后的任务不属于「重点」，否则这一块会越滚越长',
    );

    // 组顺序：逾期 → 今日 → 即将到来，不能交错。
    int last = -1;
    for (final FocusEntry entry in entriesOf()) {
      expect(entry.group.index, greaterThanOrEqualTo(last),
          reason: '「${entry.title}」的组顺序乱了');
      last = entry.group.index;
    }
  });

  test('一条只进一个组：逾期任务不会再出现在「今日」里', () {
    final List<FocusEntry> entries = entriesOf();
    final List<FocusGroup> groupsOfTask006 = entries
        .where((FocusEntry e) => e.taskId == 'task-006')
        .map((FocusEntry e) => e.group)
        .toList();
    expect(groupsOfTask006, <FocusGroup>[FocusGroup.overdue]);
  });

  test('日期时间与状态都要给出来（不靠颜色猜）', () {
    final FocusEntry overdue = entryOf('task-006');
    expect(overdue.status, FocusStatus.overdue);
    expect(overdue.status.label, '已逾期');
    expect(overdue.timeLabel, '昨天 17:00');

    final FocusEntry today = entryOf('task-003');
    expect(today.status, FocusStatus.dueToday);
    expect(today.timeLabel, '今天 21:30');

    // 日历事件同样带日期时间，且状态用类型而不是编一个「待完成」。
    final FocusEntry exam = entriesOf().firstWhere(
      (FocusEntry e) => e.title == '高等数学第 3 章随堂测验',
    );
    expect(exam.status, FocusStatus.exam);
    expect(exam.timeLabel, '今天 08:00 - 09:50');
    expect(exam.canToggle, isFalse, reason: '考试没有完成这一说，不该给勾选圈');
  });

  test('同名的任务与学习计划是两件事，绝不按名称合并', () {
    // 故意造一个和 task-004「线性代数期中考复习」同名的学习计划。
    DemoCalendarStore.instance.addEvent(
      CalendarEvent(
        id: 'study-same-name',
        title: '线性代数期中考复习',
        date: DateTime(2026, 11, 16),
        startLabel: '20:00',
        endLabel: '21:00',
        type: EventType.study,
      ),
    );

    final List<FocusEntry> sameName = entriesOf()
        .where((FocusEntry e) => e.title == '线性代数期中考复习')
        .toList();
    expect(sameName, hasLength(2),
        reason: '一条是任务、一条是学习计划，名字相同也是两件事');
    expect(sameName.map((FocusEntry e) => e.taskId).whereType<String>(),
        hasLength(1));
    expect(sameName.map((FocusEntry e) => e.eventId).whereType<String>(),
        hasLength(1));
  });

  test('已完成的任务不进板块：今天做完的那两条都不出现', () {
    // 种子数据里 task-005「C 语言课程设计选题上报」(今天 10:00) 与
    // task-009「整理高数错题本」(今天 08:30) 都是已完成。
    final List<String> titles =
        entriesOf().map((FocusEntry e) => e.title).toList();

    expect(titles, isNot(contains('C 语言课程设计选题上报')),
        reason: '已完成的任务不该再占「今日」一行——这一块只回答「还有什么要处理」');
    expect(titles, isNot(contains('整理高数错题本')),
        reason: '同上；两条都在今天，确认不是只过滤了某一条');
    // 反向确认：未完成的今天任务仍在，否则上面两条可能因为别的 bug 空过。
    expect(titles, contains('英语四级词汇 List 5'));
  });

  /// 整页打开概览（视口拉高，保证区块都在首屏内可比位置）。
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

  testWidgets('页面上只剩一个「重点与今日安排」，旧的三块标题全部消失',
      (WidgetTester tester) async {
    await openDashboard(tester);

    expect(find.text('重点与今日安排'), findsOneWidget);
    // 只看**模块标题**：统计条里那格「今日待办」是原始计数（今天有几项待办），
    // 和这里被删掉的同名区块不是一回事，不能一起算成残留。
    expect(find.widgetWithText(SectionHeader, '重要事项'), findsNothing);
    expect(find.widgetWithText(SectionHeader, '今日学习安排'), findsNothing);
    expect(find.widgetWithText(SectionHeader, '今日待办'), findsNothing);
    expect(find.byType(FocusSection), findsOneWidget);
  });

  testWidgets('行内圆环能直接完成任务：写回数据源、行消失、底部给撤销',
      (WidgetTester tester) async {
    await openDashboard(tester);

    // 任务行 = 标题所在的那一行；圆环是行内唯一的 InkResponse。
    final Finder rowTitle = find.descendant(
      of: find.byType(FocusSection),
      matching: find.text('英语四级词汇 List 5'),
    );
    expect(rowTitle, findsOneWidget);
    final Finder row = find
        .ancestor(of: rowTitle, matching: find.byType(InkWell))
        .first;
    await tester.tap(find.descendant(of: row, matching: find.byType(InkResponse)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      DemoTaskStore.instance.byId('task-003')!.isCompleted,
      isTrue,
      reason: '概览勾选必须写回共享数据源',
    );
    expect(rowTitle, findsNothing,
        reason: '已完成的任务不进板块，勾完这一行就该离开列表');
    expect(find.textContaining('已标记完成'), findsOneWidget,
        reason: '行消失了，就必须有一条能撤销的提示告诉用户刚做了什么');
  });

  testWidgets('空态：一句说明 + 不出现分组小标题', (WidgetTester tester) async {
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
    for (final FocusGroup group in FocusGroup.values) {
      expect(find.textContaining(group.label), findsNothing,
          reason: '空的时候不该留一个「${group.label}（0）」的占位');
    }
  });
}
