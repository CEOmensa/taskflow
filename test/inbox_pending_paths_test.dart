import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// V2.7 B3：待处理消息的三条去路。
///
/// | 去路 | 状态迁移 | 副作用 |
/// |---|---|---|
/// | 转为清单 | `pending·none` → `processed·active` | 清单 / 概览 / 日历同时出现 |
/// | 删除 | `pending·none` → `recycle·none` | 进回收站，可撤销 |
/// | 转化为已处理 | `pending·none` → `processed·none` | 不建安排、不进日历 |
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Finder cardOf(String text) => find.ancestor(
        of: find.text(text),
        matching: find.byType(InboxMessageCard),
      );

  /// 卡片上的某个动作（避免与滑动背景、详情面板里的同名文字撞车）。
  Finder cardAction(String summary, String label) => find.descendant(
        of: cardOf(summary),
        matching: find.text(label),
      );

  /// 断言待处理条数。先把列表拉回顶部：点卡片动作时列表可能已经滚过，
  /// 分节标题会被懒加载回收。
  Future<void> expectPendingCount(WidgetTester tester, int count) async {
    await tester.drag(
      pageScrollableOf(InboxPage),
      const Offset(0, 3000),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(find.text('共 $count 条'), findsOneWidget);
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  const String planSummary = '社团部长：明天下午五点前把活动策划发我';
  const String planTitle = '明天下午五点前把活动策划发我';
  const String noticeSummary = '【教务通知】关于第 10 周课程调整的说明';

  Arrangement record(String messageId) =>
      ArrangementStore.instance.byMessageId(messageId)!;

  testWidgets('转为清单：pending·none → processed·active，清单 / 概览 / 日历同步',
      (WidgetTester tester) async {
    await openInbox(tester);
    final int tasksBefore = DemoTaskStore.instance.total;
    final int eventsBefore = DemoCalendarStore.instance.confirmedEvents.length;

    await tapAndSettle(tester, cardAction(planSummary, '转为清单'));

    // 面板里能看到原文与来源，名称按规则预填、类型默认任务
    expect(find.byType(ConvertToArrangementSheet), findsOneWidget);
    expect(find.text('原消息'), findsOneWidget);
    expect(find.textContaining('记得带上预算表'), findsWidgets);
    expect(find.text('类型：任务'), findsOneWidget);

    await tapAndSettle(tester, find.widgetWithText(PrimaryButton, '创建安排'));
    // 转化后刻意留 260ms 让卡片滑回原位，再落库
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);

    final Arrangement saved = record('msg-007');
    expect(saved.messageState, MessageState.processed);
    expect(saved.arrangementState, ArrangementState.active);
    expect(saved.arrangementType, ArrangementType.task);
    expect(saved.arrangementTitle, planTitle);

    // 清单（DemoTaskStore 投影）
    expect(DemoTaskStore.instance.total, tasksBefore + 1);
    expect(
      DemoTaskStore.instance.items.any((dynamic t) => t.title == planTitle),
      isTrue,
    );
    // 概览 / 日历读的是同一份 (arrangements)
    expect(
      ArrangementStore.instance.arrangements
          .any((Arrangement a) => a.arrangementTitle == planTitle),
      isTrue,
    );
    expect(DemoCalendarStore.instance.confirmedEvents.length, eventsBefore + 1,
        reason: '有时间安排的转化必须同时出现在日历里');

    // 消息侧：离开待处理、进入已处理
    await expectPendingCount(tester, 7);
    expect(find.text(planSummary), findsNothing);
    expect(ArrangementStore.instance.processedMessageCount, 3);

    // 原消息保留：原文、来源、接收时间都没动
    expect(saved.originalText, contains('记得带上预算表'));
    expect(saved.origin?.groupName, '社团部长群');
    expect(saved.receivedAt, isNotNull);

    expect(find.textContaining('已加入清单'), findsOneWidget);
  });

  testWidgets('删除：进回收站，不进已处理；撤销回到原来状态',
      (WidgetTester tester) async {
    await openInbox(tester);

    await tapAndSettle(tester, cardAction(noticeSummary, '删除'));
    expect(find.text('删除这条消息？'), findsOneWidget);
    expect(find.text('删除后将移入回收站，保留 7 天，期间可以恢复到清单。'),
        findsOneWidget);

    await tapAndSettle(tester, find.widgetWithText(PrimaryButton, '删除'));
    await settle(tester);

    // 状态：recycle·none，安排侧没被动过
    final Arrangement recycled = record('msg-001');
    expect(recycled.messageState, MessageState.recycle);
    expect(recycled.arrangementState, ArrangementState.none);
    expect(recycled.deletedAt, isNotNull);
    // 不进入已处理（仍是 2 条），也不在待处理
    expect(ArrangementStore.instance.processedMessageCount, 2);
    await expectPendingCount(tester, 7);
    expect(find.text(noticeSummary), findsNothing);
    expect(ArrangementStore.instance.recycledCount, 1);
    expect(find.text('已移入回收站，7 天后自动清除（演示数据）'), findsOneWidget);

    // 撤销：原地改状态，不新增记录
    final int recordsBefore = ArrangementStore.instance.all.length;
    await tester.tap(find.text('撤销'));
    await settle(tester);

    final Arrangement restored = record('msg-001');
    expect(restored.messageState, MessageState.pending);
    expect(restored.arrangementState, ArrangementState.none);
    expect(restored.deletedAt, isNull);
    expect(ArrangementStore.instance.all.length, recordsBefore, reason: '撤销不许新增记录');
    await expectPendingCount(tester, 8);
    expect(find.text(noticeSummary), findsOneWidget);
  });

  testWidgets('删除带有效安排的消息：安排原样保留，撤销后仍是 processed·active',
      (WidgetTester tester) async {
    await openInbox(tester);
    // 先转成清单
    await tapAndSettle(tester, cardAction(planSummary, '转为清单'));
    await tapAndSettle(tester, find.widgetWithText(PrimaryButton, '创建安排'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    expect(record('msg-007').arrangementState, ArrangementState.active);
    expect(DemoTaskStore.instance.total, 11,
        reason: '种子 10 条 + 刚转化出来的这一条');

    // 进已处理 → 详情 → 删除
    await tester.scrollUntilVisible(
      find.byKey(const Key('inbox-processed-summary')),
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);

    // 已处理卡片显示的是安排名（转化时用户确认过的那个），不是原摘要。
    await tester.tap(find.text(planTitle));
    await settle(tester);
    await tapAndSettle(tester, find.widgetWithText(SecondaryButton, '删除'));
    await tapAndSettle(tester, find.widgetWithText(PrimaryButton, '删除'));
    await settle(tester);

    // processed·active → recycle·active：安排没被连带删除
    final Arrangement recycled = record('msg-007');
    expect(recycled.messageState, MessageState.recycle);
    expect(recycled.arrangementState, ArrangementState.active);
    expect(DemoTaskStore.instance.total, 11,
        reason: '删消息不该连带删安排：仍是种子 10 条 + 刚转化的这条');

    // 撤销之后回到 processed·active，而不是 pending
    await tester.tap(find.text('撤销'));
    await settle(tester);
    expect(record('msg-007').messageState, MessageState.processed);
    expect(record('msg-007').arrangementState, ArrangementState.active);
  });

  testWidgets('转化为已处理：processed·none，不建安排、不进清单与日历',
      (WidgetTester tester) async {
    await openInbox(tester);
    final int tasksBefore = DemoTaskStore.instance.total;
    final int eventsBefore = DemoCalendarStore.instance.confirmedEvents.length;

    await tapAndSettle(tester, cardAction(noticeSummary, '转化为已处理'));
    await settle(tester);

    final Arrangement saved = record('msg-001');
    expect(saved.messageState, MessageState.processed);
    expect(saved.arrangementState, ArrangementState.none);
    expect(saved.arrangementTitle, isNull, reason: '不生成安排就不该有安排名');

    expect(DemoTaskStore.instance.total, tasksBefore);
    expect(DemoCalendarStore.instance.confirmedEvents.length, eventsBefore);
    expect(ArrangementStore.instance.processedMessageCount, 3);
    await expectPendingCount(tester, 7);
    expect(find.textContaining('不进入清单，也不进入日历'), findsOneWidget);
  });

  testWidgets('卡片点开的详情里也有三条去路', (WidgetTester tester) async {
    await openInbox(tester);

    await tapAndSettle(tester, cardOf(noticeSummary));
    expect(find.text('消息详情'), findsOneWidget);
    expect(find.text('待处理'), findsWidgets);
    expect(find.widgetWithText(PrimaryButton, '转为清单'), findsOneWidget);
    expect(find.widgetWithText(SecondaryButton, '转化为已处理'), findsOneWidget);
    expect(find.widgetWithText(SecondaryButton, '删除'), findsOneWidget);

    // 取消（点面板外部）不改任何状态
    await tester.tapAt(const Offset(8, 8));
    await settle(tester);
    expect(record('msg-001').messageState, MessageState.pending);
  });

  testWidgets('文档里的「收起旧说明」：转化后提示不再出现旧标签',
      (WidgetTester tester) async {
    await openInbox(tester);
    await tapAndSettle(tester, cardAction(planSummary, '转为清单'));
    await tapAndSettle(tester, find.widgetWithText(PrimaryButton, '创建安排'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);

    expect(find.text('已转化（演示）'), findsNothing);
    expect(find.text('已归档（演示）'), findsNothing);
  });
}
