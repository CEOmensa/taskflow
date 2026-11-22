import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/recent_arrangements_section.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'support/workbench_nav.dart';

/// 日历 / 清单 / 概览三端同步（B10）。
///
/// ## 这一组要证明的事
///
/// 1. **只有一个正式集合**：`ArrangementStore.confirmedArrangements`
///    （`active && !isAiSuggested`）。三端不许各自 `.where(...)` 出第二份。
/// 2. **没有日期的安排不许从日历消失**：它们进「未安排时间」区域，
///    用与清单、概览同一张 [ArrangementCard]，也不许被编造一个时间。
/// 3. **一次操作三端同变**：完成 / 编辑 / 拖动 / 删除 / 撤销，改的都是
///    同一行记录（同一个 `Arrangement.id`），不是三份副本。
/// 4. **日历类型胶囊保持原样**：它只影响日历当前视图，不改中央数据，
///    也不影响清单与概览。本次改动**没动**它。
///
/// ## 为什么 UI 断言要限定页面
///
/// 工作台用 [PageView] 承载三个 Tab 且**全部保活**：切到清单时概览仍在树里。
/// 于是 `find.text('班会')` 可能同时命中两页的卡片。所有查找都必须用
/// `TasksPage` / `RecentArrangementsSection` / `CalendarPage` 作祖先限定。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  /// 种子里的三条「今天的安排」，正好覆盖三类：
  /// - exam-001 高等数学第 3 章随堂测验（考试，8:00）
  /// - task-001 高等数学第 3 章习题（任务，23:59）
  /// - personal-001 班会（个人安排）
  const String examTitle = '高等数学第 3 章随堂测验';
  const String taskTitle = '高等数学第 3 章习题';
  const String personalTitle = '班会';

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

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 把勾选动效、SnackBar、撤销计时器全部走完，别留 pending timer。
  Future<void> flush(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 3000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  Future<void> gotoTab(WidgetTester tester, String label) async {
    await openWorkbenchTab(tester, label);
    await settle(tester);
  }

  /// 底部导航切日历（未选中时的图标是 `event_note_outlined`）。
  Future<void> gotoCalendar(WidgetTester tester) async {
    final Finder entry = find.byIcon(Icons.event_note_outlined);
    expect(entry, findsOneWidget, reason: '底部导航应当有日历入口');
    await tester.tap(entry);
    await settle(tester);
  }

  Finder inTasks(String title) => find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );

  Finder recent(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  Finder inCalendar(Finder finder) => find.descendant(
        of: find.byType(CalendarPage),
        matching: finder,
      );

  /// 按胶囊的 `label` 属性定位：显示文字是「考试 4」，`find.text('考试')`
  /// 永远匹配不到。清单页也有同款组件（状态筛选），所以还要限定页面。
  Finder chipOf(String label) =>
      find.byWidgetPredicate((Widget w) => w is AppFilterChip && w.label == label);

  /// 页面自己的滚动区滚到目标可见。
  ///
  /// 清单与日历都是 `ListView`（懒构建），视口外的卡片根本不在树里，
  /// 所以「找不到」不等于「没这条」，必须先滚过去再说。
  Future<void> revealIn(
    WidgetTester tester,
    Type page,
    Finder target,
  ) async {
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        400,
        scrollable: pageScrollableOf(page),
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }

  // ---------------------------------------------------------------------------
  // 一、正式集合口径
  // ---------------------------------------------------------------------------

  group('一、正式集合口径', () {
    test('三端读同一个 getter：active 且非 AI 建议，id 不重复', () async {
      final List<Arrangement> items = store.confirmedArrangements;
      expect(items, isNotEmpty);

      for (final Arrangement a in items) {
        expect(a.isActive, isTrue, reason: '${a.id} 必须是 active');
        expect(a.isAiSuggested, isFalse, reason: '${a.id} 不能是未确认建议');
      }

      final List<String> ids = items.map((Arrangement a) => a.id).toList();
      expect(ids.toSet().length, ids.length, reason: '同一安排不能出现两次');
    });

    test('日历正式投影 = 正式集合里有日期的那些，字段逐条对得上', () async {
      final List<CalendarEvent> events =
          DemoCalendarStore.instance.confirmedEvents;

      final Set<String> expected = store.confirmedArrangements
          .where((Arrangement a) =>
              a.dueAt != null && a.arrangementType != null)
          .map((Arrangement a) => a.id)
          .toSet();
      expect(events.map((CalendarEvent e) => e.id).toSet(), expected,
          reason: '日历正式区的 id 必须与正式集合完全一致');

      for (final CalendarEvent e in events) {
        final Arrangement a = store.byId(e.id)!;
        expect(e.title, a.arrangementTitle);
        expect(e.type, a.arrangementType);
        expect(e.isCompleted, a.isCompleted);
        expect(e.date,
            DateTime(a.dueAt!.year, a.dueAt!.month, a.dueAt!.day),
            reason: '${a.id} 的日期不能与正式记录不同');
      }
    });

    test('未确认的 AI 建议不在正式集合里，也没有被投影成正式事件', () async {
      final Set<String> aiIds =
          store.aiSuggestions.map((Arrangement a) => a.id).toSet();
      expect(aiIds, isNotEmpty, reason: '种子里应当有未确认建议');

      final Set<String> confirmedIds =
          store.confirmedArrangements.map((Arrangement a) => a.id).toSet();
      expect(aiIds.intersection(confirmedIds), isEmpty);

      for (final String id in aiIds) {
        expect(DemoCalendarStore.instance.eventById(id)?.isAiSuggested, isTrue,
            reason: '$id 在看板上仍应是建议，不是正式');
        expect(
          DemoCalendarStore.instance.confirmedEvents
              .any((CalendarEvent e) => e.id == id),
          isFalse,
          reason: '$id 不许进正式事件列表',
        );
      }
    });

    testWidgets('AI 建议不出现在清单和概览', (WidgetTester tester) async {
      const String aiTitle = '高数第 4 章复习';
      expect(store.aiSuggestions.any((Arrangement a) => a.arrangementTitle == aiTitle),
          isTrue,
          reason: '前提：种子里这条是未确认建议');

      await openApp(tester);
      await gotoTab(tester, '清单');
      expect(inTasks(aiTitle), findsNothing);
      await gotoTab(tester, '概览');
      expect(recent(aiTitle), findsNothing);
    });

    testWidgets('已删除的安排三端都不显示', (WidgetTester tester) async {
      await openApp(tester);
      expect(await store.removeArrangement('personal-003'), isTrue);

      await gotoTab(tester, '清单');
      expect(inTasks('校医院体检'), findsNothing);
      await gotoTab(tester, '概览');
      expect(recent('校医院体检'), findsNothing);
      await gotoCalendar(tester);
      expect(inCalendar(find.text('校医院体检')), findsNothing);
      expect(DemoCalendarStore.instance.eventById('personal-003'), isNull);
    });

    testWidgets('回收站消息关联的 active 安排仍在三端（消息页不在本次范围）',
        (WidgetTester tester) async {
      // task-001 的来源是 msg-002；把消息丢进回收站，安排本身不动。
      expect(await store.moveToRecycle('msg-002'), isTrue);
      expect(store.byId('task-001')!.isActive, isTrue);

      await openApp(tester);
      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks(taskTitle));
      expect(inTasks(taskTitle), findsOneWidget);
      await gotoTab(tester, '概览');
      expect(recent(taskTitle), findsOneWidget);
      await gotoCalendar(tester);
      await revealIn(tester, CalendarPage, inCalendar(find.text(taskTitle)));
      expect(inCalendar(find.text(taskTitle)), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 二、三类安排与无日期安排
  // ---------------------------------------------------------------------------

  group('二、三类安排与无日期安排', () {
    testWidgets('三类三条同 id，清单 / 概览 / 日历都能看到', (WidgetTester tester) async {
      // 日历下方列表只列**选中日**的安排，种子里三条个人安排分别在前天 /
      // 明天 / 四天后，拿它们测「今天都看得见」会是假失败。这里补一条
      // 今天的个人安排，三条正好凑齐三类且都落在今天。
      final Arrangement dinner = await store.createArrangement(
        type: ArrangementType.personal,
        title: '和同学吃饭',
        dueAt: DateTime(2026, 11, 15, 14),
      );
      await openApp(tester);

      // 前提：三条都是正式记录，各有各的类型。
      expect(store.byId('exam-001')!.arrangementType, ArrangementType.exam);
      expect(store.byId('task-001')!.arrangementType, ArrangementType.task);
      expect(dinner.arrangementType, ArrangementType.personal);

      await gotoTab(tester, '清单');
      for (final String title in <String>[examTitle, taskTitle, '和同学吃饭']) {
        await revealIn(tester, TasksPage, inTasks(title));
        expect(inTasks(title), findsOneWidget, reason: '清单缺「$title」');
      }

      await gotoTab(tester, '概览');
      for (final String title in <String>[examTitle, taskTitle, '和同学吃饭']) {
        expect(recent(title), findsOneWidget, reason: '概览缺「$title」');
      }

      await gotoCalendar(tester);
      for (final String title in <String>[examTitle, taskTitle, '和同学吃饭']) {
        await revealIn(tester, CalendarPage, inCalendar(find.text(title)));
        expect(inCalendar(find.text(title)), findsOneWidget,
            reason: '日历缺「$title」');
      }
    });

    testWidgets('无日期安排：三端都看得见，日历放进「未安排时间」且不编造时间',
        (WidgetTester tester) async {
      final Arrangement created = await store.createArrangement(
        type: ArrangementType.personal,
        title: '整理书桌',
        dueAt: null,
      );
      expect(created.dueAt, isNull);

      await openApp(tester);

      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks('整理书桌'));
      expect(inTasks('整理书桌'), findsOneWidget);

      await gotoTab(tester, '概览');
      expect(recent('整理书桌'), findsOneWidget);

      await gotoCalendar(tester);
      final Finder heading =
          inCalendar(find.text('未安排时间'));
      await revealIn(tester, CalendarPage, heading);
      expect(heading, findsOneWidget, reason: '日历要有「未安排时间」区域');

      final Finder card = find.ancestor(
        of: inCalendar(find.text('整理书桌')),
        matching: find.byType(ArrangementCard),
      );
      expect(card, findsOneWidget);
      // 卡片上必须如实写「未设置时间」，而不是随便补一个时刻。
      expect(
        find.descendant(of: card, matching: find.text('未设置时间')),
        findsOneWidget,
      );
      // 也不许偷偷投影成时间块。
      expect(DemoCalendarStore.instance.eventById(created.id), isNull);
    });

    testWidgets('设置日期后进日历对应日期，清空后回到「未安排时间」',
        (WidgetTester tester) async {
      final Arrangement created = await store.createArrangement(
        type: ArrangementType.exam,
        title: '模拟电路补测',
        dueAt: null,
      );
      await openApp(tester);
      await gotoCalendar(tester);

      // 一开始在未安排时间区。
      await revealIn(tester, CalendarPage, inCalendar(find.text('未安排时间')));
      expect(inCalendar(find.text('模拟电路补测')), findsOneWidget);
      expect(DemoCalendarStore.instance.eventById(created.id), isNull);

      // 设成明天 9:00：投影出现，日期就是那一天。
      expect(
        await store.updateArrangement(
          created.id,
          type: ArrangementType.exam,
          title: '模拟电路补测',
          dueAt: DateTime(2026, 11, 16, 9),
          dueHasTime: true,
        ),
        isTrue,
      );
      await settle(tester);
      final CalendarEvent? event =
          DemoCalendarStore.instance.eventById(created.id);
      expect(event, isNotNull, reason: '设了日期就该出现在时间轴上');
      expect(event!.date, DateTime(2026, 11, 16));
      expect(event.startLabel, '09:00');
      // 它已经不在「未安排时间」里了（该区空了就整段不出现）。
      expect(inCalendar(find.text('未安排时间')), findsNothing);

      // 清空日期：回到未安排时间区，且不留在时间轴上。
      expect(
        await store.updateArrangement(
          created.id,
          type: ArrangementType.exam,
          title: '模拟电路补测',
          dueAt: null,
        ),
        isTrue,
      );
      await settle(tester);
      expect(DemoCalendarStore.instance.eventById(created.id), isNull);
      await revealIn(tester, CalendarPage, inCalendar(find.text('未安排时间')));
      expect(inCalendar(find.text('模拟电路补测')), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 三、操作同步
  // ---------------------------------------------------------------------------

  group('三、操作同步', () {
    /// 卡片里唯一的 [InkResponse] 就是完成圆圈（B8 场景三同款做法）。
    Finder circleOf(Finder titleFinder, Finder scope) => find
        .descendant(
          of: find.ancestor(
            of: titleFinder,
            matching: find.byType(ArrangementCard),
          ),
          matching: find.byType(InkResponse),
        )
        .first;

    testWidgets('清单勾完成 → 概览与日历同步', (WidgetTester tester) async {
      await openApp(tester);
      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks(taskTitle));

      await tester.tap(circleOf(inTasks(taskTitle), find.byType(TasksPage)));
      await settle(tester);
      await flush(tester);

      expect(store.byId('task-001')!.isCompleted, isTrue);
      expect(
        DemoCalendarStore.instance.eventById('task-001')!.isCompleted,
        isTrue,
      );
      await gotoTab(tester, '概览');
      expect(recent(taskTitle), findsOneWidget);
    });

    testWidgets('概览勾完成 → 清单与日历同步', (WidgetTester tester) async {
      await openApp(tester);
      await gotoTab(tester, '概览');
      expect(recent(examTitle), findsOneWidget);

      await tester.tap(circleOf(recent(examTitle), find.byType(RecentArrangementsSection)));
      await settle(tester);
      await flush(tester);

      expect(store.byId('exam-001')!.isCompleted, isTrue);
      expect(
        DemoCalendarStore.instance.eventById('exam-001')!.isCompleted,
        isTrue,
      );
      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks(examTitle));
      expect(inTasks(examTitle), findsOneWidget);
    });

    testWidgets('日历改时间 → 清单与概览读到同一个新时间',
        (WidgetTester tester) async {
      await openApp(tester);

      // 拖动的数据结果与手势层解耦：`move` 就是拖动松手后打的那一次写。
      // 手势本身由 `calendar_block_drag_test` 的 22 条覆盖。
      expect(await store.move('task-002', 9 * 60), isTrue);
      await settle(tester);

      final Arrangement a = store.byId('task-002')!;
      expect(a.dueAt, DateTime(2026, 11, 16, 9));
      final CalendarEvent e =
          DemoCalendarStore.instance.eventById('task-002')!;
      expect(e.startLabel, '09:00');
      expect(e.title, a.arrangementTitle, reason: '拖时间不能改标题');
      expect(e.isCompleted, a.isCompleted, reason: '拖时间不能改完成态');

      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks('电路分析实验报告'));
      expect(
        find.descendant(
          of: find.ancestor(
            of: inTasks('电路分析实验报告'),
            matching: find.byType(ArrangementCard),
          ),
          matching: find.textContaining('09:00'),
        ),
        findsWidgets,
        reason: '清单卡片要看到新时间',
      );

      await gotoTab(tester, '概览');
      expect(recent('电路分析实验报告'), findsOneWidget);
    });

    testWidgets('编辑标题与类型 → 三端同步，旧内容不残留',
        (WidgetTester tester) async {
      await openApp(tester);
      expect(
        await store.updateArrangement(
          'personal-001',
          type: ArrangementType.task,
          title: '班会（改）',
          dueAt: DateTime(2026, 11, 15, 16),
          dueHasTime: true,
          durationMinutes: 60,
        ),
        isTrue,
      );
      await settle(tester);

      // 同一条记录，只换了字段。
      expect(store.byId('personal-001')!.arrangementType, ArrangementType.task);
      expect(store.byId('personal-001')!.arrangementTitle, '班会（改）');
      expect(DemoCalendarStore.instance.eventById('personal-001')!.type,
          ArrangementType.task);

      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks('班会（改）'));
      expect(inTasks('班会（改）'), findsOneWidget);
      expect(inTasks(personalTitle), findsNothing, reason: '旧标题不许残留');
      await gotoTab(tester, '概览');
      expect(recent('班会（改）'), findsOneWidget);
      expect(recent(personalTitle), findsNothing);
      await gotoCalendar(tester);
      expect(inCalendar(find.text('班会（改）')), findsWidgets);
    });

    testWidgets('删除 → 三端移除；撤销 → 三端恢复', (WidgetTester tester) async {
      // 用今天的任务：日历列表只列选中日，拿别的日期的安排测「日历也移除了」
      // 会因为本来就不在列表里而变成假通过。
      await openApp(tester);
      final ({Arrangement snapshot, int index}) removed =
          (await store.removeArrangementSnapshot('task-001'))!;
      await settle(tester);
      expect(removed.snapshot.arrangementTitle, taskTitle);

      await gotoTab(tester, '清单');
      expect(inTasks(taskTitle), findsNothing);
      await gotoTab(tester, '概览');
      expect(recent(taskTitle), findsNothing);
      await gotoCalendar(tester);
      expect(inCalendar(find.text(taskTitle)), findsNothing);

      // 撤销：按快照原样放回，类型与时间都不许退化。
      expect(await store.restoreRemoved(removed.snapshot, index: removed.index), isTrue);
      await settle(tester);
      expect(store.byId('task-001')!.arrangementType, ArrangementType.task);
      expect(store.byId('task-001')!.dueAt, removed.snapshot.dueAt);

      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks(taskTitle));
      expect(inTasks(taskTitle), findsOneWidget);
      await gotoTab(tester, '概览');
      expect(recent(taskTitle), findsOneWidget);
      await gotoCalendar(tester);
      await revealIn(tester, CalendarPage, inCalendar(find.text(taskTitle)));
      expect(inCalendar(find.text(taskTitle)), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 四、日历类型胶囊（本次明确不许改）
  // ---------------------------------------------------------------------------

  group('四、日历类型胶囊保持原样', () {
    testWidgets('三个胶囊都在，默认三类全部显示', (WidgetTester tester) async {
      // 三类都要有「今天」的代表：日历列表只列选中日，种子的个人安排
      // 都不在今天，补一条今天的。
      await store.createArrangement(
        type: ArrangementType.personal,
        title: '和同学吃饭',
        dueAt: DateTime(2026, 11, 15, 14),
      );
      await openApp(tester);
      await gotoCalendar(tester);

      expect(inCalendar(find.byType(AppFilterChip)), findsNWidgets(3));
      // 胶囊上的文字带条数（「考试 4」），所以按 label 属性找，不按纯文本。
      for (final String label in <String>['考试', '任务', '个人安排']) {
        expect(
          inCalendar(chipOf(label)),
          findsOneWidget,
          reason: '胶囊「$label」必须还在',
        );
      }

      // 默认全开：三类各挑一条，都能在日历列表里找到。
      for (final String title in <String>[examTitle, taskTitle, '和同学吃饭']) {
        await revealIn(tester, CalendarPage, inCalendar(find.text(title)));
        expect(inCalendar(find.text(title)), findsOneWidget);
      }
    });

    testWidgets('点胶囊只影响日历视图，不改中央数据、不影响清单',
        (WidgetTester tester) async {
      await openApp(tester);
      final int before = store.confirmedArrangements.length;

      await gotoCalendar(tester);
      await tester.tap(inCalendar(chipOf('考试')));
      await settle(tester);

      // 视图里看不到考试了……
      expect(inCalendar(find.text(examTitle)), findsNothing);
      // ……但数据一条没少。
      expect(store.confirmedArrangements.length, before);
      expect(store.byId('exam-001'), isNotNull);

      // 清单完全不受影响。
      await gotoTab(tester, '清单');
      await revealIn(tester, TasksPage, inTasks(examTitle));
      expect(inTasks(examTitle), findsOneWidget);

      // 点回来恢复（筛选是可逆的，不是一次性销毁）。
      await gotoCalendar(tester);
      await tester.tap(inCalendar(chipOf('考试')));
      await settle(tester);
      await revealIn(tester, CalendarPage, inCalendar(find.text(examTitle)));
      expect(inCalendar(find.text(examTitle)), findsOneWidget);
    });
  });
}
