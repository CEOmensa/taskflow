import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_task_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'support/workbench_nav.dart';

/// 第七轮：收集箱右滑「转为任务」。
///
/// 覆盖：确认面板（原文 + 可改任务名 + 不编造截止时间）、创建后写进共享
/// 演示数据源并在任务页可见、创建成功后消息**保留**并标记「已转化」、
/// 重复右滑给出提示、取消不创建，以及面板里的演示声明。
///
/// 截止时间识别的细节另见 `inbox_due_suggest_test.dart`；
/// 状态流转（未处理 / 已转化 / 全部 三个列表的数量与撤销）见
/// `inbox_convert_state_test.dart`。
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

  /// 收集箱的 AI 状态蓝点是无限循环动画，`pumpAndSettle` 永远等不到静止。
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

  /// 面板里的任务名输入框。页面上还有一个搜索框，所以必须限定在面板内找。
  Finder nameField() => find.descendant(
        of: find.byType(ConvertToTaskSheet),
        matching: find.byType(TextFormField),
      );

  const String firstSummary = '【教务通知】关于第 10 周课程调整的说明';

  /// 右滑指定消息并等面板弹起。
  ///
  /// 列表是懒加载的：靠后的消息可能还没被构建，`drag` 会打空。
  /// 所以先滚到它可见，再拖。
  Future<void> swipeToConvert(WidgetTester tester, [String? summary]) async {
    if (summary != null) {
      await tester.scrollUntilVisible(
        cardOf(summary),
        200,
        scrollable: pageScrollableOf(InboxPage),
      );
      await settle(tester);
    }
    await tester.ensureVisible(
      summary == null ? find.byType(InboxMessageCard).first : cardOf(summary),
    );
    await settle(tester);
    await tester.drag(
      summary == null ? find.byType(InboxMessageCard).first : cardOf(summary),
      const Offset(150, 0),
    );
    await settle(tester);
  }

  /// 面板内容比可视区高时，按钮会落在裁剪区外，直接 tap 会打空。
  Future<void> tapButton(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('右滑先打开确认面板：原文照抄、任务名可编辑、不编造截止时间',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester);

    // 卡片停在触发位，底层也写着「转为任务」，所以这里按面板类型断言
    expect(find.byType(ConvertToTaskSheet), findsOneWidget);
    expect(find.text('转为任务'), findsWidgets);
    // 原文：来自演示消息的 detail，一字不改
    expect(find.textContaining('因运动会场地占用'), findsOneWidget);
    // 预填任务名：去掉「【教务通知】」这类来源前缀
    final TextFormField field = tester.widget<TextFormField>(nameField());
    expect(field.controller!.text, '关于第 10 周课程调整的说明');
    // 原文同时提到「11 月 18 日」和「周六上午」，无法确定以哪个为准：
    // 留空并说明原因，不猜一个时间出来
    expect(find.text('未设置截止时间'), findsOneWidget);
    expect(find.textContaining('多个不同的日期'), findsOneWidget);
    // 演示声明
    expect(find.textContaining('不调用在线服务'), findsOneWidget);
    // 关键：右滑没有直接建任务
    expect(DemoTaskStore.instance.total, 9);
  });

  testWidgets('改名后创建：写进共享数据源、任务页可见、消息标记已转化',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester);

    await tester.enterText(nameField(), '确认第 10 周课程调整');
    await tester.pump();
    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建演示任务'));
    await settle(tester);

    // 明确提示只在内存里，并且消息只是改状态、没有删除
    expect(find.text('已创建演示任务，消息标记为已转化（退出应用后不保存）'),
        findsOneWidget);
    // 原消息保留在收集箱里，带「已转化」标签
    expect(find.text(firstSummary), findsOneWidget);
    expect(find.text('已转化（演示）'), findsNWidgets(2),
        reason: '种子里那条 + 刚转化的这条');

    // 任务页能看到新任务
    await openWorkbenchTab(tester, '任务');
    await settle(tester);
    expect(find.text('共 10 项 · 演示数据'), findsOneWidget);
    expect(find.text('确认第 10 周课程调整'), findsOneWidget);

    // 原文日期有冲突，所以新任务不会被编一个截止时间
    final task = DemoTaskStore.instance.items.first;
    expect(task.title, '确认第 10 周课程调整');
    expect(task.hasDue, isFalse);
  });

  testWidgets('创建后点撤销：任务删掉、消息退回未处理',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester);

    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建演示任务'));
    await settle(tester);
    expect(DemoTaskStore.instance.total, 10);
    expect(find.text('已转化（演示）'), findsNWidgets(2));

    await tester.tap(find.text('撤销'));
    await settle(tester);

    expect(DemoTaskStore.instance.total, 9, reason: '撤销要把任务一起撤掉');
    expect(find.text(firstSummary), findsOneWidget, reason: '消息仍在列表里');
    expect(find.text('已转化（演示）'), findsOneWidget,
        reason: '撤销后这条消息不再是已转化状态');
  });

  testWidgets('取消面板：不创建任务，消息状态不变',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester);

    await tapButton(tester, find.widgetWithText(SecondaryButton, '取消'));

    expect(find.text('转为任务'), findsNothing);
    expect(DemoTaskStore.instance.total, 9);
    expect(find.text('已转化（演示）'), findsOneWidget,
        reason: '只有种子里那条已转化的消息带标签');
  });

  testWidgets('再次右滑已转化消息：提示已转化，不重复创建',
      (WidgetTester tester) async {
    await openInbox(tester);

    // 种子里 msg-003 已是「已转化」
    await swipeToConvert(tester, '实验小组：周六早上九点实验室集合');

    expect(find.text('该消息已转化为任务，不能重复创建'), findsOneWidget);
    expect(find.text('转为任务'), findsNothing, reason: '不该打开创建面板');
    expect(DemoTaskStore.instance.total, 9);
  });

  testWidgets('消息详情里的「转为任务」走同一套确认流程',
      (WidgetTester tester) async {
    await openInbox(tester);

    await tester.tap(find.byType(InboxMessageCard).first);
    await settle(tester);
    await tapButton(tester, find.widgetWithText(SecondaryButton, '转为任务'));
    await settle(tester);

    expect(find.byType(ConvertToTaskSheet), findsOneWidget);
    expect(find.widgetWithText(PrimaryButton, '创建演示任务'), findsOneWidget);
  });

  testWidgets('任务名清空后创建按钮不可用', (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester);

    await tester.enterText(nameField(), '   ');
    await tester.pump();

    final PrimaryButton create = tester.widget<PrimaryButton>(
      find.widgetWithText(PrimaryButton, '创建演示任务'),
    );
    expect(create.onPressed, isNull, reason: '空名称不该能创建任务');
  });
}
