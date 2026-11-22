import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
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

/// 回收站**只归档消息，不归档安排**（V2.7 B5 回归修复）。
///
/// ## 这里守的是哪条规则
///
/// `messageState` 与 `arrangementState` 是两条独立的轴（B1 定的），删消息进
/// 回收站**不会**连带删安排（B2 定的）。于是库里真实存在这个组合：
///
/// | 消息 | 安排 |
/// |---|---|
/// | `recycle` | `active` |
///
/// B5 一度在 `confirmedArrangements` 里加了 `messageState != recycle`，把它
/// 从概览摘掉，而清单和日历照旧显示——同一条安排在三个页面两种答案。
/// 那条过滤已撤回，这组用例防止它被重新加回来。
///
/// ## 正确的三档行为
///
/// | 用户动作 | 消息 | 安排 |
/// |---|---|---|
/// | 删消息（进回收站） | 从待处理 / 已处理消失，进回收站 | **不动**，清单 / 概览 / 日历照常显示 |
/// | 撤销删除 | 回到删除前的状态 | 不动 |
/// | 永久删除（`purgeMessage`） | 彻底不存在 | 剥离消息字段，**变成手动安排**，三处照常显示 |
///
/// 要让安排消失，唯一的路是删安排本身。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  /// 种子消息 msg-007 的摘要，用来验证「回收站只隐藏消息」。
  const String summary = '社团部长：明天下午五点前把活动策划发我';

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

  /// 走**真实路径**造一条「消息 → 正式安排」，然后把消息扔进回收站。
  ///
  /// 不手搓 `Arrangement(...)`：手搓能造出任何状态，包括库里永远不会出现的
  /// 状态；走 `convert` + `moveToRecycle` 才是用户真的会遇到的那条路。
  Future<Arrangement> recycleWithArrangement() async {
    final Arrangement created = (await store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '把活动策划发给王宇',
      dueAt: DateTime(2026, 11, 15, 17),
    ))!;
    expect(await store.moveToRecycle('msg-007'), isTrue);
    expect(store.byId(created.id)!.isActive, isTrue, reason: '删消息不许连带删安排');
    return created;
  }

  /// 概览「近期安排」里的某条标题。
  Finder recent(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  /// 清单页里的某条标题（限定在 [TasksPage] 内，避免命中概览里保活的同名卡片）。
  Finder inTasks(String title) => find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );

  /// 日历页里的某条标题。
  Finder inCalendar(String title) => find.descendant(
        of: find.byType(CalendarPage),
        matching: find.text(title),
      );

  /// 标题所在卡片绑定的安排 id。
  String cardIdOf(WidgetTester tester, Finder title) => tester
      .widget<ArrangementCard>(
        find.ancestor(of: title, matching: find.byType(ArrangementCard)).first,
      )
      .arrangement
      .id;

  Future<void> openApp(WidgetTester tester) async {
    // 视口给足：概览是完整卡片列表、日历日视图时间轴也高，
    // 默认 800×600 会把下半截回收掉，断言变成「找不到」。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 4200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  Future<void> openCalendar(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('日视图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('消息已生成 active 安排后进入回收站，清单仍显示该安排',
      (WidgetTester tester) async {
    final Arrangement a = await recycleWithArrangement();
    await openApp(tester);
    await openWorkbenchTab(tester, '清单');

    expect(inTasks(a.arrangementTitle!), findsOneWidget);
    // 清单读的是正式安排口径，本来就不该按消息状态过滤。
    expect(
      store.confirmedArrangements.any((Arrangement c) => c.id == a.id),
      isTrue,
    );
  });

  testWidgets('同一情况下，概览仍显示该安排', (WidgetTester tester) async {
    final Arrangement a = await recycleWithArrangement();
    await openApp(tester);

    expect(recent(a.arrangementTitle!), findsOneWidget);

    // 来源继续显示「已保存的那一份」（微信 · 社团部长群 · 王宇），
    // 不因为消息进了回收站就改口说「来源未知」。
    expect(
      find.descendant(
        of: find.ancestor(of: recent(a.arrangementTitle!), matching: find.byType(ArrangementCard)),
        matching: find.textContaining('社团部长群', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('来源未知'), findsNothing);
  });

  testWidgets('同一情况下，日历仍显示该安排', (WidgetTester tester) async {
    final Arrangement a = await recycleWithArrangement();
    await openApp(tester);
    await openCalendar(tester);

    // 数据层：日历投影里还有它，且能指回同一条安排。
    expect(
      DemoCalendarStore.instance.confirmedEvents.any((CalendarEvent e) => e.id == a.id),
      isTrue,
      reason: '日历只按 arrangementState 投影，不看 messageState',
    );
    // 页面层：日视图里画出了这块。
    expect(inCalendar(a.arrangementTitle!), findsWidgets);
  });

  testWidgets('回收站只隐藏消息，不隐藏关联安排', (WidgetTester tester) async {
    final Arrangement a = await recycleWithArrangement();

    // 消息侧：离开待处理与已处理，进入回收站。
    expect(store.recycled.any((Arrangement r) => r.id == a.id), isTrue);
    expect(
      store.pendingMessages.any((Arrangement m) => m.messageId == 'msg-007'),
      isFalse,
    );
    expect(
      store.processedMessages.any((Arrangement m) => m.messageId == 'msg-007'),
      isFalse,
    );

    // 安排侧：一点没动。
    expect(store.confirmedArrangements.any((Arrangement c) => c.id == a.id), isTrue);
    // 读库里最新那条（`convert` 的返回值是快照，不会跟着 moveToRecycle 变）。
    final Arrangement now = store.byId(a.id)!;
    expect(now.messageState, MessageState.recycle);
    expect(now.arrangementState, ArrangementState.active);

    // 界面层：消息列表里已经找不到这条摘要。
    await openApp(tester);
    await openWorkbenchTab(tester, '消息');
    expect(find.text(summary), findsNothing);
  });

  testWidgets('永久删除消息后，安排转为无来源安排，清单、概览和日历仍显示',
      (WidgetTester tester) async {
    final Arrangement before = await recycleWithArrangement();
    final String title = before.arrangementTitle!;

    expect(await store.purgeMessage('msg-007'), isTrue);

    // 只是把消息字段剥掉，安排本身还在。
    final Arrangement after = store.byId(before.id)!;
    expect(after.messageId, isNull, reason: '没有消息来源了');
    expect(after.origin, isNull, reason: '来源整块清空，不是留一个「未知」');
    expect(after.originalText, isEmpty);
    expect(after.arrangementTitle, title, reason: '标题、时间、类型都不许动');
    expect(after.dueAt, before.dueAt);
    expect(after.arrangementType, before.arrangementType);
    expect(after.isActive, isTrue);
    expect(store.recycled.any((Arrangement r) => r.id == before.id), isFalse);

    await openApp(tester);

    // 概览：还在，且不再画来源行（也就不会冒出「来源未知」）。
    expect(recent(title), findsOneWidget);
    expect(find.textContaining('来源未知'), findsNothing);

    // 清单
    await openWorkbenchTab(tester, '清单');
    expect(inTasks(title), findsOneWidget);

    // 日历
    await openCalendar(tester);
    expect(
      DemoCalendarStore.instance.confirmedEvents
          .any((CalendarEvent e) => e.id == before.id),
      isTrue,
    );
  });

  testWidgets('未确认 AI 建议仍不显示在概览', (WidgetTester tester) async {
    // 顺带守住另一头：撤回回收站过滤**不等于**放开 AI 建议。
    await store.add(
      Arrangement(
        id: 'suggest-1',
        messageId: null,
        messageState: MessageState.processed,
        arrangementType: ArrangementType.personal,
        arrangementTitle: '建议：晚上自习两小时',
        dueAt: DateTime(2026, 11, 15, 19),
        arrangementState: ArrangementState.active,
        isAiSuggested: true,
      ),
    );
    await openApp(tester);

    expect(recent('建议：晚上自习两小时'), findsNothing);
    expect(store.aiSuggestions.any((Arrangement s) => s.id == 'suggest-1'), isTrue);
    // 日历建议区照旧能看到它（虚线 + 待确认）。
    expect(
      DemoCalendarStore.instance.aiSuggestionEvents.any((CalendarEvent e) => e.id == 'suggest-1'),
      isTrue,
    );
  });

  testWidgets('同一 arrangementId 在清单、概览和日历中保持一致',
      (WidgetTester tester) async {
    final Arrangement a = await recycleWithArrangement();
    final String title = a.arrangementTitle!;
    await openApp(tester);

    // 概览卡片绑定的就是这条记录。
    expect(cardIdOf(tester, recent(title)), a.id);

    // 清单卡片同样。
    await openWorkbenchTab(tester, '清单');
    expect(cardIdOf(tester, inTasks(title)), a.id);

    // 日历事件的 id 就是同一条安排，且只有一条（没有第二份副本）。
    await openCalendar(tester);
    final List<dynamic> matched = DemoCalendarStore.instance.boardEvents
        .where((CalendarEvent e) => e.id == a.id)
        .toList();
    expect(matched, hasLength(1));
  });
}
