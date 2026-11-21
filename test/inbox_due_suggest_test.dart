import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// 收集箱「转为任务」里的截止时间建议。
///
/// 覆盖用户提出的六条要求：
/// 1. 打开面板时按消息原文 + 接收时间识别截止时间；
/// 2. 识别结果可改可清除，并注明「根据消息识别，请核对」；
/// 3. 认不出来就显示「未设置时间」并给手动入口；
/// 4. 只识别到日期时不补具体时刻；
/// 5. 创建成功才写入共享演示数据源，消息保留并标记「已转化」；
/// 6. 全程离线本地规则，界面不声称 AI 已接入。
void main() {
  // 固定时钟：2026-11-15 是周日，方便断言「明天 / 周五」。
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);
  final DateTime tomorrow = DateTime(2026, 11, 16);

  setUp(() {
    AppClock.use(() => fixedNow);
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  /// 收集箱的状态蓝点是无限循环动画，`pumpAndSettle` 永远等不到静止。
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

  Future<void> tapButton(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  /// 选择器底部按钮：测试环境默认英文（OK），中文环境下是「确定」。
  Future<void> confirmPicker(WidgetTester tester) async {
    final Finder ok = find.text('OK');
    await tester.tap(ok.evaluate().isEmpty ? find.text('确定') : ok);
    await settle(tester);
  }

  /// 右滑指定消息，打开「转为任务」面板。
  Future<void> swipeToConvert(WidgetTester tester, String summary) async {
    await tester.scrollUntilVisible(
      cardOf(summary),
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.ensureVisible(cardOf(summary));
    await settle(tester);
    await tester.drag(cardOf(summary), const Offset(150, 0));
    await settle(tester);
  }

  const String datedSummary = '社团部长：明天下午五点前把活动策划发我';
  const String dateOnlySummary = '学习委员：高数作业明天上课前交，别忘啦';
  const String vagueSummary = '【教务通知】关于第 10 周课程调整的说明';

  testWidgets('原文写了「明天下午五点」：预填明天 17:00，并提示核对',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, datedSummary);

    expect(find.byType(ConvertToArrangementSheet), findsOneWidget);
    // 识别结果直接填进「截止时间」
    expect(find.text('明天 17:00'), findsOneWidget);
    // 必须让用户知道这是识别出来的，不是他自己设过的
    expect(find.text('根据消息识别，请核对'), findsOneWidget);
    // 还能看到依据哪一句
    expect(find.textContaining('识别依据：「明天下午五点'), findsOneWidget);
    // 没有显示「未设置」，因为这次确实认出来了
    expect(find.text('未设置时间'), findsNothing);
    // 继续声明没有接 AI
    expect(find.textContaining('没有接入本地 AI'), findsOneWidget);
  });

  testWidgets('创建后把用户确认的 17:00 写进共享演示数据源',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, datedSummary);

    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建安排'));

    final TaskItem task = DemoTaskStore.instance.items.first;
    // 任务名去掉了「社团部长：」这个说话人前缀
    expect(task.title, '明天下午五点前把活动策划发我');
    expect(task.dueAt, DateTime(2026, 11, 16, 17));
    expect(task.dueHasTime, isTrue);
    expect(task.dueLabel, '明天 17:00');
    // 消息不再被删掉：它离开待处理，进了已处理；原文与来源都保留。
    expect(find.text(datedSummary), findsNothing, reason: '转化后不再出现在待处理列表');
    expect(ArrangementStore.instance.processedMessageCount, 3);
    final Arrangement saved = ArrangementStore.instance.byMessageId('msg-007')!;
    expect(saved.originalText, contains('记得带上预算表'));
  });

  testWidgets('原文只写「明天上课前」：只填日期，绝不补 23:59',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, dateOnlySummary);

    expect(find.text('明天（未指定时间）'), findsOneWidget);
    expect(find.textContaining('23:59'), findsNothing);
    expect(find.textContaining('00:00'), findsNothing);
    expect(find.textContaining('原文没有写具体几点'), findsOneWidget);

    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建安排'));
    final TaskItem task = DemoTaskStore.instance.items.first;
    expect(task.dueAt, tomorrow);
    expect(task.dueHasTime, isFalse, reason: '只知道哪一天，不知道几点');
    expect(task.dueLabel, '明天（全天）');
  });

  testWidgets('认不出时间：显示未设置并提供手动入口，不猜',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, vagueSummary);

    expect(find.text('未设置时间'), findsOneWidget);
    expect(find.textContaining('多个不同的日期'), findsOneWidget);
    // 手动入口在
    expect(find.text('选择日期'), findsOneWidget);
    // 没有日期时不允许只选时间：点了不会弹时间选择器
    await tapButton(tester, find.text('添加时间'));
    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.text('未设置时间'), findsOneWidget);
  });

  testWidgets('清除识别结果：回到未设置，创建的任务不带截止时间',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, datedSummary);

    await tapButton(tester, find.text('清除'));

    expect(find.text('未设置时间'), findsOneWidget);
    expect(find.text('根据消息识别，请核对'), findsNothing);
    expect(find.textContaining('已清除时间'), findsOneWidget);

    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建安排'));
    expect(DemoTaskStore.instance.items.first.hasDue, isFalse);
  });

  testWidgets('改日期：换成 11 月 20 日后按新日期创建',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, datedSummary);

    await tapButton(tester, find.text('修改日期'));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text('20'));
    await settle(tester);
    await confirmPicker(tester);

    // 时间不动，只改日期
    expect(find.text('11月20日 周五 17:00'), findsOneWidget);
    // 改过之后不再挂「根据消息识别」
    expect(find.text('根据消息识别，请核对'), findsNothing);
    expect(find.textContaining('已按你的修改保存'), findsOneWidget);

    await tapButton(
        tester, find.widgetWithText(PrimaryButton, '创建安排'));
    expect(DemoTaskStore.instance.items.first.dueAt, DateTime(2026, 11, 20, 17));
  });

  testWidgets('改时间：确认时间选择器后写入新时刻',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, dateOnlySummary);

    // 只有日期时按钮叫「添加时间」
    await tapButton(tester, find.text('添加时间'));
    expect(find.byType(TimePickerDialog), findsOneWidget);
    await confirmPicker(tester);

    expect(find.textContaining('已按你的修改保存'), findsOneWidget);
    // 时间选择器以当前小时为起点（固定时钟 15:30 → 15:00）
    expect(find.text('明天 15:00'), findsOneWidget);
  });

  testWidgets('取消面板：不写数据源、消息留在收集箱',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToConvert(tester, datedSummary);

    await tapButton(tester, find.widgetWithText(SecondaryButton, '取消'));

    // 种子 10 条任务（含从「学习计划」迁过来的 task-011）；AI 建议不进投影。
    expect(DemoTaskStore.instance.total, 10,
        reason: '取消面板不写数据源：清单仍是种子的 10 条');
    expect(find.text(datedSummary), findsOneWidget);
  });
}
