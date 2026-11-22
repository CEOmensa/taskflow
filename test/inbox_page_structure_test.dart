import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/processed_messages_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// V2.7 B3：消息页的两层结构。
///
/// 一级页面只允许出现两块：「待处理」列表与「已处理」汇总卡。
/// 已处理消息不铺在一级页；回收站与手动安排都不属于消息域。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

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

  /// 输入搜索词。先把列表拉回顶部：搜索框在懒加载列表的开头，
  /// 滚到汇总卡之后会被回收，直接 enterText 会「找不到元素」。
  Future<void> searchFor(WidgetTester tester, String query) async {
    await tester.drag(
      pageScrollableOf(InboxPage),
      const Offset(0, 3000),
      warnIfMissed: false,
    );
    await settle(tester);
    await tester.enterText(find.byType(TextField).first, query);
    await settle(tester);
  }

  /// 待处理有 8 条时，汇总卡在首屏之外（列表是懒加载的，不滚到就不会构建）。
  /// 断言「已处理」和点它之前都要先滚过去。
  Future<void> revealSummary(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const Key('inbox-processed-summary')),
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
  }

  /// 种子里已经处理过的两条。
  const String archivedSeed = '记一笔：买电路实验用的面包板'; // processed · none
  const String convertedSeed = '实验小组：周六早上九点实验室集合'; // processed · deleted
  const String pendingSeed = '【教务通知】关于第 10 周课程调整的说明';

  testWidgets('一级页只有「待处理」列表和「已处理」汇总卡', (WidgetTester tester) async {
    await openInbox(tester);

    expect(find.text('待处理'), findsOneWidget);
    expect(find.text('共 8 条'), findsOneWidget, reason: '种子里有 8 条待处理');

    await revealSummary(tester);
    expect(find.text('已处理'), findsOneWidget);
    expect(find.text('共 2 条'), findsOneWidget, reason: '种子里有 2 条已处理');

    // 旧的状态统计卡与七个筛选 Chip 必须消失。
    expect(find.byType(AppFilterChip), findsNothing);
    expect(find.text('消息总数'), findsNothing);
    expect(find.text('待识别'), findsNothing);
    expect(find.text('疑似重复'), findsNothing);
  });

  testWidgets('已处理消息不直接铺在一级页面', (WidgetTester tester) async {
    await openInbox(tester);

    expect(find.text(archivedSeed), findsNothing);
    expect(find.text(convertedSeed), findsNothing);
    expect(find.text(pendingSeed), findsOneWidget);

    // 滚到底也只有汇总卡，没有已处理消息的卡片。
    await revealSummary(tester);
    expect(find.text(archivedSeed), findsNothing);
    expect(find.text(convertedSeed), findsNothing);
  });

  testWidgets('点汇总卡进入已处理二级列表', (WidgetTester tester) async {
    await openInbox(tester);

    await revealSummary(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);

    expect(find.byType(ProcessedMessagesPage), findsOneWidget);
    expect(find.text('已处理'), findsWidgets);
    expect(find.text('共 2 条'), findsOneWidget);
    expect(find.text(archivedSeed), findsOneWidget);
    expect(find.text(convertedSeed), findsOneWidget);

    // 二级列表不显示旧状态标签。
    expect(find.text('已归档'), findsNothing);
    expect(find.text('已生成任务'), findsNothing);
  });

  testWidgets('回收站里的消息不在待处理、也不在已处理', (WidgetTester tester) async {
    // msg-002 原本是待处理。
    await ArrangementStore.instance.moveToRecycle('msg-002');
    await openInbox(tester);

    expect(find.text('共 7 条'), findsOneWidget);
    expect(find.text('高数作业明天上课前交，别忘啦'), findsNothing);

    await revealSummary(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);
    expect(find.text('共 2 条'), findsOneWidget);
    expect(find.textContaining('高数作业'), findsNothing);
  });

  testWidgets('手动创建的安排不出现在消息区域', (WidgetTester tester) async {
    await ArrangementStore.instance.addTask(
      TaskItem(
        id: 'manual-b3-1',
        title: '手动建的安排不该出现在消息里',
        dueAt: fixedNow.add(const Duration(hours: 2)),
      ),
    );
    await openInbox(tester);

    expect(find.text('共 8 条'), findsOneWidget, reason: '手动安排不是消息');
    expect(find.text('手动建的安排不该出现在消息里'), findsNothing);

    await revealSummary(tester);
    expect(find.text('共 2 条'), findsOneWidget);
    expect(find.text('手动建的安排不该出现在消息里'), findsNothing);
  });

  testWidgets('搜索：同时作用于待处理与已处理，并给出匹配数量', (WidgetTester tester) async {
    await openInbox(tester);
    // 原文命中：只有 msg-002（高数作业）
    await searchFor(tester, '高数');
    expect(find.text('匹配 1 条'), findsOneWidget);
    await revealSummary(tester);
    expect(find.text('共 2 条 · 匹配 0 条'), findsOneWidget,
        reason: '已处理里没有提到高数的消息，这个 0 必须如实显示');

    // 来源命中：王宇 → msg-007
    await searchFor(tester, '王宇');
    expect(find.text('匹配 1 条'), findsOneWidget);
    expect(find.text('社团部长：明天下午五点前把活动策划发我'), findsOneWidget);

    // 群名命中
    await searchFor(tester, '考研数学冲刺群');
    expect(find.text('辅导员：奖学金材料下周一前交到办公室'), findsOneWidget);

    // 已处理侧命中：搜「面包板」应只影响汇总卡上的匹配数
    await searchFor(tester, '面包板');
    expect(find.text('匹配 0 条'), findsOneWidget, reason: '待处理里没有面包板');
    await revealSummary(tester);
    expect(find.text('共 2 条 · 匹配 1 条'), findsOneWidget);

    // 清空搜索：数据一条不少
    await searchFor(tester, '');
    expect(find.text('共 8 条'), findsOneWidget);
    await revealSummary(tester);
    expect(find.text('共 2 条'), findsOneWidget);
  });

  testWidgets('搜索不改变状态、不创建安排', (WidgetTester tester) async {
    await openInbox(tester);
    final int tasksBefore = DemoTaskStore.instance.total;
    final int recordsBefore = ArrangementStore.instance.all.length;

    await searchFor(tester, '王宇');
    await searchFor(tester, '');

    expect(DemoTaskStore.instance.total, tasksBefore);
    expect(ArrangementStore.instance.all.length, recordsBefore);
    expect(ArrangementStore.instance.pendingMessageCount, 8);
  });

  testWidgets('导入消息按钮仍然可用', (WidgetTester tester) async {
    await openInbox(tester);

    await tester.tap(find.byKey(const Key('inbox-import')));
    await tester.pumpAndSettle();

    expect(find.text('手动导入消息'), findsWidgets);
  });

  testWidgets('待处理卡片没有任何旧状态文案', (WidgetTester tester) async {
    await openInbox(tester);

    for (final String legacy in <String>[
      '待确认（演示）',
      'AI 提取中（演示）',
      '识别失败（演示）',
      '疑似重复（演示）',
      '已转化（演示）',
      '已归档（演示）',
    ]) {
      expect(find.text(legacy), findsNothing, reason: '旧过程态不该再出现：$legacy');
    }
  });

  testWidgets('待处理卡片：来源、时间、摘要三类信息齐全', (WidgetTester tester) async {
    await openInbox(tester);

    final Finder card = find.ancestor(
      of: find.text(pendingSeed),
      matching: find.byType(InboxMessageCard),
    );
    expect(card, findsOneWidget);
    // 来源应用 + 接收时间（固定时钟下是「今天 09:04」这类相对文案）
    expect(
      find.descendant(of: card, matching: find.textContaining('今天')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('教务通知')),
      findsOneWidget,
      reason: '只有应用名时也要显示出来',
    );
  });
}
