import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/recent_arrangements_section.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'support/workbench_nav.dart';

/// V2.7 B8 第五节「最终数据一致性验收」。
///
/// 前面的批次已经把每一条规则单独测过了（B3 的消息三条去路、B5 的回收站口径、
/// B6 的日历投影、B7 的 AI 门禁）。这一组**不重复**那些细节，只做一件事：
/// 把「用户真的会遇到的四条链路」从头走到尾，确认四端读到的仍然是同一行记录。
///
/// | 场景 | 走的是哪条真实路径 |
/// |---|---|
/// | 消息转安排 | 消息页卡片「转为清单」→ 统一安排设置 → 创建安排 |
/// | 回收站关联安排 | `moveToRecycle` → `purgeMessage` |
/// | 完成同步 | 清单卡片勾选圆环 |
/// | 时间同步 | 日历拖动（`move`）与详情编辑（`updateArrangement`） |
///
/// 为什么坚持走真实入口而不是手搓 `Arrangement(...)`：手搓能造出库里永远不会
/// 出现的状态，测出来的「通过」没有意义。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  /// 种子消息 msg-007：有明确的「明天下午五点」，转出来是一条带时间安排。
  const String planSummary = '社团部长：明天下午五点前把活动策划发我';
  const String planTitle = '明天下午五点前把活动策划发我';
  final DateTime planDue = DateTime(2026, 11, 16, 17);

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

  /// 让勾选的三段式动效、SnackBar、撤销计时器全部走完，别留 pending timer。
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

  Future<void> openTab(WidgetTester tester, String label) async {
    await openWorkbenchTab(tester, label);
    await settle(tester);
  }

  Finder cardOf(String summary) => find.ancestor(
        of: find.text(summary),
        matching: find.byType(InboxMessageCard),
      );

  Finder cardAction(String summary, String label) => find.descendant(
        of: cardOf(summary),
        matching: find.text(label),
      );

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  /// 面板里的某个元素（面板背后也可能有同名文字）。
  Finder inSheet(Finder finder) => find.descendant(
        of: find.byType(ConvertToArrangementSheet),
        matching: finder,
      );

  Future<void> tapInSheet(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 概览「近期安排」里的某条标题。
  Finder recent(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  /// 清单页里的某条标题（限定在 [TasksPage] 内，避免命中概览保活的同名卡片）。
  Finder inTasks(String title) => find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );

  /// 把清单里的某条滚进视口再断言。
  Future<void> revealInTasks(WidgetTester tester, String title) async {
    if (find.text(title).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text(title),
        400,
        scrollable: pageScrollableOf(TasksPage),
      );
    }
    await tester.ensureVisible(find.text(title));
    await tester.pumpAndSettle();
  }

  /// 某张卡片绑定的安排 id。
  String cardIdOf(WidgetTester tester, Finder title) => tester
      .widget<ArrangementCard>(
        find.ancestor(of: title, matching: find.byType(ArrangementCard)).first,
      )
      .arrangement
      .id;

  /// 走真实入口把 msg-007 转成一条安排（`type` 决定落成哪一类）。
  ///
  /// 之所以在面板里**显式点类型**：默认是按关键词猜的（「活动策划」猜成任务），
  /// 要让同一段流程覆盖三类，就必须真的去点那三个胶囊，而不是绕过 UI 传参。
  Future<Arrangement> convertByUi(
    WidgetTester tester,
    ArrangementType type,
  ) async {
    await openTab(tester, '消息');
    await tapAndSettle(tester, cardAction(planSummary, '转为清单'));
    expect(find.byType(ConvertToArrangementSheet), findsOneWidget);

    await tapInSheet(tester, inSheet(find.text(type.label)).first);
    await tapInSheet(tester, find.widgetWithText(PrimaryButton, '创建安排'));
    // 转化后刻意留 260ms 让卡片滑回原位，再落库。
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);

    return store.byMessageId('msg-007')!;
  }

  testWidgets('场景一：消息转为考试 → 已处理 / 清单 / 概览 / 日历四处同一 id',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement saved = await convertByUi(tester, ArrangementType.exam);

    // ① 消息：pending·none → processed·active，原文与来源一个字都没动。
    expect(saved.messageState, MessageState.processed);
    expect(saved.arrangementState, ArrangementState.active);
    expect(saved.arrangementType, ArrangementType.exam);
    expect(saved.originalText, contains('预算表'));
    expect(saved.origin?.groupName, '社团部长群');
    expect(saved.origin?.sender, '王宇');
    expect(saved.receivedAt, isNotNull);

    // ② 消息进入已处理二级列表，且不再出现在待处理。
    expect(store.processedMessages.any((Arrangement m) => m.id == saved.id), isTrue);
    expect(store.pendingMessages.any((Arrangement m) => m.id == saved.id), isFalse);

    // ③ 清单：卡片绑定的就是这条记录。
    await openTab(tester, '清单');
    await revealInTasks(tester, planTitle);
    expect(inTasks(planTitle), findsOneWidget);
    expect(cardIdOf(tester, inTasks(planTitle)), saved.id);

    // ④ 概览「近期安排」：同一条，同一个 id。
    await openTab(tester, '概览');
    expect(recent(planTitle), findsOneWidget);
    expect(cardIdOf(tester, recent(planTitle)), saved.id);

    // ⑤ 日历正式区：投影里只有一条，id 与安排相同。
    //    （日历页当天的渲染由 calendar_category_test 守着，这里核对数据源与 id。）
    final List<CalendarEvent> events = DemoCalendarStore.instance.confirmedEvents
        .where((CalendarEvent e) => e.id == saved.id)
        .toList();
    expect(events, hasLength(1), reason: '一条消息只能投影出一个块');
    expect(events.single.type, ArrangementType.exam);
    expect(events.single.startLabel, '17:00');
    expect(DemoCalendarStore.instance.eventById(saved.id), isNotNull);
    // 建议区不能混进正式安排。
    expect(
      DemoCalendarStore.instance.aiSuggestionEvents.any((CalendarEvent e) => e.id == saved.id),
      isFalse,
    );
  });

  testWidgets('场景一续：三类各转一条，日历投影的 id 与类型都对得上',
      (WidgetTester tester) async {
    await openApp(tester);

    // 必须是三条**不同**的消息：同一条消息第二次 convert 会幂等返回原记录
    // （不覆盖类型），拿它来测「三类都能转」会一直测到第一条的类型。
    final List<(String, ArrangementType)> plan = <(String, ArrangementType)>[
      ('msg-001', ArrangementType.exam),
      ('msg-002', ArrangementType.task),
      ('msg-007', ArrangementType.personal),
    ];

    final List<String> ids = <String>[];
    for (final (String messageId, ArrangementType type) in plan) {
      final Arrangement saved = (await store.convert(
        messageId,
        type: type,
        title: '转出来的${type.label}',
        dueAt: planDue,
        durationMinutes: 60,
      ))!;
      ids.add(saved.id);
      expect(saved.arrangementType, type);
      expect(saved.dueAt, planDue);
      expect(saved.messageId, messageId, reason: '安排要指回原来那条消息');
    }

    // 三种类型各自投影出一个块，全部与安排同 id、同类型，没有第二条副本。
    for (final String id in ids) {
      final Arrangement a = store.byId(id)!;
      final CalendarEvent? event = DemoCalendarStore.instance.eventById(id);
      expect(event, isNotNull, reason: '${a.arrangementTitle} 必须出现在日历正式区');
      expect(event!.type, a.arrangementType);
      expect(event.title, a.arrangementTitle);
    }
    expect(
      DemoCalendarStore.instance.confirmedEvents
          .where((CalendarEvent e) => ids.contains(e.id))
          .length,
      ids.length,
    );
  });

  testWidgets('场景二：消息进回收站 → 安排仍在；永久删除后成为无来源安排',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement saved = await convertByUi(tester, ArrangementType.task);
    final String title = saved.arrangementTitle!;

    // 删消息：只动 messageState，安排原样保留（B2 的规则）。
    expect(await store.moveToRecycle('msg-007'), isTrue);
    expect(store.pendingMessages.any((Arrangement m) => m.id == saved.id), isFalse);
    expect(store.processedMessages.any((Arrangement m) => m.id == saved.id), isFalse);
    expect(store.recycled.any((Arrangement m) => m.id == saved.id), isTrue);
    expect(store.byId(saved.id)!.isActive, isTrue);

    // 清单 / 概览 / 日历三处照旧能看到它。
    await openTab(tester, '清单');
    await revealInTasks(tester, title);
    expect(inTasks(title), findsOneWidget);
    await openTab(tester, '概览');
    expect(recent(title), findsOneWidget);
    expect(DemoCalendarStore.instance.eventById(saved.id), isNotNull);

    // 永久删除：消息字段剥离，安排变成「手动安排」，仍然显示。
    expect(await store.purgeMessage('msg-007'), isTrue);
    final Arrangement after = store.byId(saved.id)!;
    expect(after.messageId, isNull);
    expect(after.origin, isNull);
    expect(after.originalText, isEmpty);
    expect(after.arrangementTitle, title, reason: '标题、时间、类型不许因为删消息而变化');
    expect(after.arrangementType, ArrangementType.task);
    expect(after.isActive, isTrue);

    await openTab(tester, '清单');
    await revealInTasks(tester, title);
    expect(inTasks(title), findsOneWidget);
    await openTab(tester, '概览');
    expect(recent(title), findsOneWidget);
    expect(DemoCalendarStore.instance.eventById(saved.id), isNotNull);
  });

  testWidgets('场景三：清单勾选完成 → 概览 / 日历 / 消息关联安排同步',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement saved = await convertByUi(tester, ArrangementType.task);
    final String title = saved.arrangementTitle!;

    await openTab(tester, '清单');
    await revealInTasks(tester, title);

    // 勾选圆环（卡片里唯一的 InkResponse）。
    final Finder circle = find
        .descendant(
          of: find.ancestor(of: find.text(title), matching: find.byType(ArrangementCard)),
          matching: find.byType(InkResponse),
        )
        .first;
    await tester.tap(circle);
    await settle(tester);
    await flush(tester);

    // 数据源：同一行记录变成已完成。
    expect(store.byId(saved.id)!.isCompleted, isTrue);
    // 消息侧读的是同一条记录，所以「关联安排」自然同步。
    expect(store.byMessageId('msg-007')!.isCompleted, isTrue);
    // 日历投影跟着变。
    expect(DemoCalendarStore.instance.eventById(saved.id)!.isCompleted, isTrue);

    // 概览「近期安排」：它落到「已完成」那一组，仍然出现（不是消失）。
    await openTab(tester, '概览');
    expect(recent(title), findsOneWidget);
    expect(find.textContaining('已完成'), findsWidgets);
  });

  testWidgets('场景四：日历拖动改时间 → 三处时间一致，原文 / 来源 / 完成态不变',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement saved = await convertByUi(tester, ArrangementType.task);

    // 先标完成，再挪时间：完成态不能被「改时间」撤销（B6 用户定的规则）。
    expect(await store.toggle(saved.id), isTrue);
    expect(store.byId(saved.id)!.isCompleted, isTrue);

    // 日历拖动走的就是这个入口（TimeBlock 松手后调 move）。
    expect(await store.move(saved.id, 9 * 60), isTrue);

    final Arrangement after = store.byId(saved.id)!;
    expect(after.dueAt, DateTime(2026, 11, 16, 9), reason: '清单读到的时间');
    expect(after.isCompleted, isTrue, reason: '改时间不许撤销完成');
    // 原文、来源、类型都没被拖动碰到。
    expect(after.originalText, contains('预算表'));
    expect(after.origin?.groupName, '社团部长群');
    expect(after.arrangementType, ArrangementType.task);

    // 日历投影同一时刻。
    final CalendarEvent event = DemoCalendarStore.instance.eventById(saved.id)!;
    expect(event.startLabel, '09:00');
    expect(event.isCompleted, isTrue);

    // 概览读的也是同一行：卡片上显示的是 09:00。
    await openTab(tester, '概览');
    expect(recent(after.arrangementTitle!), findsOneWidget);
    expect(
      find.descendant(
        of: find.ancestor(
          of: recent(after.arrangementTitle!),
          matching: find.byType(ArrangementCard),
        ),
        matching: find.textContaining('09:00'),
      ),
      findsOneWidget,
      reason: '概览的时间必须跟着日历一起变',
    );
  });

  testWidgets('场景四续：详情里改时间 → 清单 / 概览 / 日历同步，原文与来源不变',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement saved = await convertByUi(tester, ArrangementType.exam);

    final DateTime moved = DateTime(2026, 11, 18, 14, 30);
    expect(
      await store.updateArrangement(
        saved.id,
        type: ArrangementType.exam,
        title: '改过时间的期中考试',
        dueAt: moved,
        durationMinutes: 90,
      ),
      isTrue,
    );

    final Arrangement after = store.byId(saved.id)!;
    expect(after.dueAt, moved);
    expect(after.arrangementTitle, '改过时间的期中考试');
    expect(after.originalText, contains('预算表'), reason: '改时间不该动消息原文');
    expect(after.origin?.groupName, '社团部长群');
    expect(after.messageId, 'msg-007', reason: '仍然指回同一条消息');

    final CalendarEvent event = DemoCalendarStore.instance.eventById(saved.id)!;
    expect(event.startLabel, '14:30');
    expect(event.endLabel, '16:00');
    expect(event.date, DateTime(2026, 11, 18));

    // 清单与概览都读这一行，标题与时间一起换掉。
    await openTab(tester, '清单');
    await revealInTasks(tester, '改过时间的期中考试');
    expect(inTasks('改过时间的期中考试'), findsOneWidget);
    await openTab(tester, '概览');
    expect(recent('改过时间的期中考试'), findsOneWidget);
    expect(recent(saved.arrangementTitle!), findsNothing,
        reason: '旧标题不该还在——那说明存在第二份记录');
  });
}
