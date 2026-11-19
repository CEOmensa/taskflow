import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_task_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'support/workbench_nav.dart';

/// 第九轮：右滑转化后的**状态流转**。
///
/// 覆盖用户提出的五条要求：
/// 1. 先建任务、成功后才改消息状态；
/// 2. 已转化的消息不在「未处理」里，在「已转化」「全部」里，三个列表的计数同步；
/// 3. 消息保留原文，并在演示数据里关联新建的任务；
/// 4. 再次操作已转化消息只提示，不重复建任务；
/// 5. 取消 / 返回键 / 失败都不产生任务，消息保持「未处理」。
///
/// 滑动动画一致性见 `inbox_swipe_confirm_test.dart`，
/// 截止时间识别见 `inbox_due_suggest_test.dart`。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  /// 收集箱的 AI 状态蓝点是无限循环动画，等不到「静止」，只能固定步进。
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

  /// 筛选标签按 label 字段匹配：第九轮起标签上还带条数，整串文本会变。
  Finder chipOf(String label) => find.byWidgetPredicate(
        (Widget w) => w is AppFilterChip && w.label == label,
      );

  /// 把列表拉回顶部。
  ///
  /// 面板比测试视口高，`ensureVisible` 会一路冒泡到页面列表、把它滚下去，
  /// 顶部的筛选标签因此被懒加载回收。每次要读标签或找靠前的卡片之前都先归位。
  Future<void> scrollListToTop(WidgetTester tester) async {
    await tester.drag(pageScrollableOf(InboxPage), const Offset(0, 2400));
    await settle(tester);
  }

  Future<int> chipCount(WidgetTester tester, String label) async {
    await scrollListToTop(tester);
    return tester.widget<AppFilterChip>(chipOf(label)).count!;
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    await scrollListToTop(tester);
    await tester.tap(chipOf(label));
    await settle(tester);
  }

  Future<void> scrollTo(WidgetTester tester, String summary) async {
    // 先回顶部再往下找：`scrollUntilVisible` 只会朝一个方向滚。
    await scrollListToTop(tester);
    await tester.scrollUntilVisible(
      cardOf(summary),
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.ensureVisible(cardOf(summary));
    await settle(tester);
  }

  Future<void> swipeRight(WidgetTester tester, String summary) async {
    await scrollTo(tester, summary);
    await tester.drag(cardOf(summary), const Offset(150, 0));
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  /// 走完一次完整的转化：右滑 → 改任务名 → 点创建。
  Future<void> convert(WidgetTester tester, String summary, String name) async {
    await swipeRight(tester, summary);
    await tester.enterText(
      find.descendant(
        of: find.byType(ConvertToTaskSheet),
        matching: find.byType(TextFormField),
      ),
      name,
    );
    await tester.pump();
    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建演示任务'));
  }

  const String target = '【教务通知】关于第 10 周课程调整的说明';
  const String newName = '确认第 10 周课程调整';

  // 种子数据：共 10 条，未处理 8 条（msg-001/002/004/006/007/008/009/010），
  // 已转化 1 条（msg-003 转过任务），已归档 1 条（msg-005，只归档没建任务）。
  //
  // 第十轮起「已归档」不再并进「已转化」：归档不创建任务，两者必须分开统计。
  // V2.2 补了三条来源形态各异的模拟消息（缺发送人 / 缺群名 / 完全没来源），
  // 总数 7 → 10、未处理 5 → 8，下面的分状态断言一并跟着改。
  const int seedTotal = 10;
  const int seedPending = 8;
  const int seedConverted = 1;
  const int seedArchived = 1;

  testWidgets('七个筛选标签上都带实时计数，与种子数据一致',
      (WidgetTester tester) async {
    await openInbox(tester);

    expect(await chipCount(tester, '全部'), seedTotal);
    expect(await chipCount(tester, '未处理'), seedPending);
    // 「待识别」把「AI 提取中」和「识别失败」算在一起：
    // 对用户来说两者都是「AI 还没给我结果」。
    expect(await chipCount(tester, '待识别'), 3,
        reason: 'AI 提取中 2 条（msg-001/009）+ 识别失败 1 条（msg-004）');
    expect(await chipCount(tester, '待确认'), 4);
    expect(await chipCount(tester, '疑似重复'), 1);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
    expect(await chipCount(tester, '已归档'), seedArchived);

    // 四态相加必须等于「未处理」：这是口径自洽的唯一硬证据。
    final int pending = await chipCount(tester, '未处理');
    final int parts = (await chipCount(tester, '待识别')) +
        (await chipCount(tester, '待确认')) +
        (await chipCount(tester, '疑似重复'));
    expect(parts, pending,
        reason: '「未处理」必须等于待识别 + 待确认 + 疑似重复，否则概览与列表会对不上');

    // 顶部统计与筛选口径一致
    expect(find.text('$seedTotal'), findsOneWidget);
  });

  testWidgets('转化成功后：消息保留、标记已转化、三个计数同步变化',
      (WidgetTester tester) async {
    await openInbox(tester);
    await convert(tester, target, newName);

    // 1. 任务建成了
    expect(DemoTaskStore.instance.total, 10);
    // 2. 消息没被删掉，还在「全部」里，并且带「已转化」标签
    expect(find.text(target), findsOneWidget);
    // 种子里带「已转化」标签的只有 msg-003（msg-005 是「已归档」），加这条正好 2 个
    expect(find.text('已转化（演示）'), findsNWidgets(2));
    // 3. 计数：总数不变，未处理 -1，已转化 +1
    expect(await chipCount(tester, '全部'), seedTotal,
        reason: '转化不删消息，总数不该变');
    expect(await chipCount(tester, '未处理'), seedPending - 1);
    expect(await chipCount(tester, '已生成任务'), seedConverted + 1);
  });

  testWidgets('已转化消息：不在「未处理」里，在「已转化」和「全部」里',
      (WidgetTester tester) async {
    await openInbox(tester);
    await convert(tester, target, newName);

    await tapChip(tester, '未处理');
    expect(find.text(target), findsNothing,
        reason: '已转化的消息不该再出现在未处理列表');

    await tapChip(tester, '已生成任务');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);

    await tapChip(tester, '全部');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
  });

  testWidgets('消息详情里能看到它变成了哪条任务',
      (WidgetTester tester) async {
    await openInbox(tester);
    await convert(tester, target, newName);

    await scrollTo(tester, target);
    await tester.tap(cardOf(target));
    await settle(tester);

    // 关联关系落到演示数据上，界面上也能看见
    expect(find.text('已转化为任务「$newName」'), findsOneWidget);
  });

  testWidgets('撤销转化：任务删掉、消息退回未处理、计数复原',
      (WidgetTester tester) async {
    await openInbox(tester);
    await convert(tester, target, newName);
    expect(DemoTaskStore.instance.total, 10);

    await tester.tap(find.text('撤销'));
    await settle(tester);

    expect(DemoTaskStore.instance.total, 9, reason: '撤销要成对撤回任务');
    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
    expect(find.text(target), findsOneWidget);

    // 回到未处理列表里确实能看到它
    await tapChip(tester, '未处理');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
  });

  testWidgets('在「未处理」列表里转化：卡片先滑回原位，再移出列表',
      (WidgetTester tester) async {
    await openInbox(tester);
    await tapChip(tester, '未处理');
    await swipeRight(tester, target);

    await tester.ensureVisible(
        find.widgetWithText(PrimaryButton, '创建演示任务'));
    await settle(tester);
    await tester.tap(find.widgetWithText(PrimaryButton, '创建演示任务'));

    // 逐帧推到「面板刚消失」的那一帧：此刻卡片必须还在列表里（正在回弹），
    // 不能出现「面板一关卡片就凭空没了」。
    bool sawCardAfterSheetClosed = false;
    for (int i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(ConvertToTaskSheet).evaluate().isEmpty) {
        sawCardAfterSheetClosed = find.text(target).evaluate().isNotEmpty;
        break;
      }
    }
    expect(sawCardAfterSheetClosed, isTrue,
        reason: '面板关闭时卡片应还在原位，随后才移出列表');

    // 回弹节拍过去之后，它才从「未处理」里消失
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    expect(find.text(target), findsNothing);
    expect(DemoTaskStore.instance.total, 10);
  });

  testWidgets('再次操作已转化消息：只提示，不重复建任务',
      (WidgetTester tester) async {
    await openInbox(tester);
    await convert(tester, target, newName);
    expect(DemoTaskStore.instance.total, 10);

    // 上一条「已创建」提示条先让它自然消失，否则新提示要排队、这一帧还没建出来
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);

    // 右滑同一条：只给提示，不再弹面板
    await scrollTo(tester, target);
    await tester.drag(cardOf(target), const Offset(150, 0));
    await settle(tester);
    expect(find.text('该消息已转化为任务，不能重复创建'), findsOneWidget);
    expect(find.byType(ConvertToTaskSheet), findsNothing);
    expect(DemoTaskStore.instance.total, 10, reason: '不能建出第二条任务');

    // 详情面板里的「转为任务」同样被拦住
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    await scrollTo(tester, target);
    await tester.tap(cardOf(target));
    await settle(tester);
    await tapButton(tester, find.widgetWithText(SecondaryButton, '转为任务'));
    expect(find.text('该消息已转化为任务，不能重复创建'), findsOneWidget);
    expect(find.byType(ConvertToTaskSheet), findsNothing);
    expect(DemoTaskStore.instance.total, 10);
  });

  testWidgets('取消面板：消息仍是未处理，计数与任务数都不变',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeRight(tester, target);

    await tapButton(tester, find.widgetWithText(SecondaryButton, '取消'));

    expect(DemoTaskStore.instance.total, 9);
    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
    expect(await chipCount(tester, '全部'), seedTotal);

    await tapChip(tester, '未处理');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
  });

  testWidgets('系统返回键关面板：同样不转化、计数不变',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeRight(tester, target);
    expect(find.byType(ConvertToTaskSheet), findsOneWidget);

    await tester.binding.handlePopRoute();
    await settle(tester);
    await settle(tester);

    expect(find.byType(ConvertToTaskSheet), findsNothing);
    expect(DemoTaskStore.instance.total, 9);
    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
  });
}
