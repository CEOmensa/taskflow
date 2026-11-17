import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'support/workbench_nav.dart';

/// 第十轮：收集箱消息详情里的「归档」。
///
/// 覆盖用户提出的七条要求：
/// 1. 归档把消息从「未处理」改成「已归档」，**不创建任务**；
/// 2. 归档成功后关闭详情弹窗，并提示「消息已归档，未创建任务。」；
/// 3. 已归档消息从「未处理」移出，仍能在「全部」「已归档」里看到原文；
/// 4. 已归档与已转化分开统计，归档不进「已转化」；
/// 5. 原文不改写；再次打开已归档消息能清楚看到「已归档」，且不能再归档；
/// 6. 归档失败时消息保持原状态并提示失败；
/// 7. 内存演示数据 + 界面说明不会保存。
///
/// 「转为任务」的回归见 `inbox_convert_test.dart` / `inbox_convert_state_test.dart`，
/// 左右滑动一致性与左滑删除确认见 `inbox_swipe_confirm_test.dart`。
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

  /// 收集箱的 AI 状态蓝点是无限循环动画，`pumpAndSettle` 等不到静止。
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

  /// 筛选标签按 label 字段匹配：标签上还带条数，整串文本会变。
  Finder chipOf(String label) => find.byWidgetPredicate(
        (Widget w) => w is AppFilterChip && w.label == label,
      );

  /// 把列表拉回顶部：`ensureVisible` 会把页面列表滚下去，顶部的筛选标签
  /// 会被回收，紧接着读 `count` 就会拿到空。
  Future<void> scrollListToTop(WidgetTester tester) async {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 2400));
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
    await scrollListToTop(tester);
    await tester.scrollUntilVisible(
      cardOf(summary),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    await tester.ensureVisible(cardOf(summary));
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> openDetail(WidgetTester tester, String summary) async {
    await scrollTo(tester, summary);
    await tester.tap(cardOf(summary));
    await settle(tester);
  }

  /// 打开详情 → 点「归档」。
  Future<void> archiveFromDetail(WidgetTester tester, String summary) async {
    await openDetail(tester, summary);
    await tapButton(tester, find.widgetWithText(PrimaryButton, '归档'));
  }

  const String target = '【教务通知】关于第 10 周课程调整的说明';
  const String targetDetail = '因运动会场地占用，11 月 18 日（周三）下午第 5-6 节课程调整至周六上午，请相互转告。';
  /// 种子里已经归档的那条（msg-005）。
  const String archivedSeed = '记一笔：买电路实验用的面包板';
  /// 种子里转过任务的那条（msg-003）。
  const String convertedSeed = '实验小组：周六早上九点实验室集合';

  // 种子数据：共 10 条 / 未处理 8 条 / 已转化 1 条 / 已归档 1 条。
  // （V2.2 补了三条来源形态各异的模拟消息，总数与未处理条数一并上调。）
  const int seedTotal = 10;
  const int seedPending = 8;
  const int seedConverted = 1;
  const int seedArchived = 1;

  testWidgets('归档成功：关掉详情、提示「消息已归档，未创建任务。」、不建任务',
      (WidgetTester tester) async {
    await openInbox(tester);
    await archiveFromDetail(tester, target);

    // 1. 详情弹窗已经关闭
    expect(find.widgetWithText(PrimaryButton, '归档'), findsNothing);
    expect(find.text('已归档，未创建任务'), findsNothing,
        reason: '面板关掉之后那行状态说明也不该留在屏幕上');

    // 2. 提示文案严格按要求
    expect(find.text('消息已归档，未创建任务。'), findsOneWidget);

    // 3. 一条任务都没建出来
    expect(DemoTaskStore.instance.total, 9);

    // 4. 消息没被删，卡片上换成「已归档（演示）」标签（种子里那条 + 这条）
    expect(find.text(target), findsOneWidget);
    expect(find.text('已归档（演示）'), findsNWidgets(seedArchived + 1));
    expect(find.text('已转化（演示）'), findsOneWidget,
        reason: '归档不等于转化，不能出现新的已转化标签');
  });

  testWidgets('归档后计数同步：未处理 -1、已归档 +1、已转化与总数不变',
      (WidgetTester tester) async {
    await openInbox(tester);
    expect(await chipCount(tester, '全部'), seedTotal);
    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
    expect(await chipCount(tester, '已归档'), seedArchived);

    await archiveFromDetail(tester, target);

    expect(await chipCount(tester, '全部'), seedTotal, reason: '归档不删消息');
    expect(await chipCount(tester, '未处理'), seedPending - 1);
    expect(await chipCount(tester, '已归档'), seedArchived + 1);
    expect(await chipCount(tester, '已生成任务'), seedConverted,
        reason: '已归档不能算进已转化');
  });

  testWidgets('已归档消息：不在「未处理」，在「全部」「已归档」里，不在「已转化」',
      (WidgetTester tester) async {
    await openInbox(tester);
    await archiveFromDetail(tester, target);

    await tapChip(tester, '未处理');
    expect(find.text(target), findsNothing, reason: '归档后应从「未处理」移出');

    await tapChip(tester, '已归档');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
    // 原文完整保留：摘要与正文都能在详情里看到
    await openDetail(tester, target);
    expect(find.text(targetDetail), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    await settle(tester);

    await tapChip(tester, '已生成任务');
    expect(find.text(target), findsNothing,
        reason: '归档的消息绝不能出现在「已转化」里');
    expect(find.text('已转化（演示）'), findsOneWidget,
        reason: '只有种子里真转过任务的那条');

    await tapChip(tester, '全部');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
  });

  testWidgets('重复归档：详情里就地显示「已归档」，归档按钮禁用且点了无反应',
      (WidgetTester tester) async {
    await openInbox(tester);
    // 种子里 msg-005 已经是「已归档」
    await tapChip(tester, '已归档');
    await openDetail(tester, archivedSeed);

    // 1. 清楚显示已归档，并说明没有建任务
    expect(find.text('已归档，未创建任务'), findsOneWidget);
    // 2. 原文一字不改
    expect(find.text(archivedSeed), findsWidgets);
    expect(find.textContaining('面包板和若干杜邦线'), findsOneWidget);

    // 3. 归档按钮变成结果本身，并且是禁用的
    final PrimaryButton archiveButton = tester.widget<PrimaryButton>(
      find.widgetWithText(PrimaryButton, '已归档'),
    );
    expect(archiveButton.onPressed, isNull, reason: '已归档的消息不能再归档一次');

    // 4. 点它没有任何动作：不会关面板、不会弹提示、计数不变
    await tester.tap(find.widgetWithText(PrimaryButton, '已归档'),
        warnIfMissed: false);
    await settle(tester);
    expect(find.text('已归档，未创建任务'), findsOneWidget, reason: '面板还开着');
    expect(find.byType(SnackBar), findsNothing);
    expect(await chipCount(tester, '已归档'), seedArchived);
    expect(await chipCount(tester, '未处理'), seedPending);
  });

  testWidgets('已转化的消息不能归档：按钮显示「已转化为任务」且禁用',
      (WidgetTester tester) async {
    await openInbox(tester);
    await openDetail(tester, convertedSeed);

    // msg-003 是种子数据里标了「已转化」但没关联具体任务的那条
    expect(find.text('已转化为任务（演示数据，未关联具体任务）'), findsOneWidget);
    final PrimaryButton archiveButton = tester.widget<PrimaryButton>(
      find.widgetWithText(PrimaryButton, '已转化为任务'),
    );
    expect(archiveButton.onPressed, isNull,
        reason: '归档会把消息从「已转化」里挪走，等于把任务关联藏起来');
  });

  testWidgets('归档不产生任务：任务页仍是 9 项', (WidgetTester tester) async {
    await openInbox(tester);
    await archiveFromDetail(tester, target);
    expect(DemoTaskStore.instance.total, 9);

    await openWorkbenchTab(tester, '任务');
    await settle(tester);
    expect(find.text('共 9 项 · 演示数据'), findsOneWidget);
    expect(find.textContaining('课程调整'), findsNothing,
        reason: '归档不建任务，任务页不该出现这条');
  });

  testWidgets('撤销归档：消息退回未处理、计数复原、仍不产生任务',
      (WidgetTester tester) async {
    await openInbox(tester);
    await archiveFromDetail(tester, target);
    expect(await chipCount(tester, '未处理'), seedPending - 1);

    await tester.tap(find.text('撤销'));
    await settle(tester);

    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已归档'), seedArchived);
    expect(await chipCount(tester, '全部'), seedTotal);
    expect(DemoTaskStore.instance.total, 9);

    await tapChip(tester, '未处理');
    await scrollTo(tester, target);
    expect(find.text(target), findsOneWidget);
  });

  testWidgets('归档失败：消息保持未处理、给出失败提示、不产生任务',
      (WidgetTester tester) async {
    // 演示数据没有数据库，用注入的写入钩子构造一次真实失败。
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: InboxPage(
          archiveWriter: (InboxMessage message) async {
            throw StateError('演示用的写入失败');
          },
        ),
      ),
    ));
    await settle(tester);

    await openDetail(tester, target);
    await tapButton(tester, find.widgetWithText(PrimaryButton, '归档'));

    expect(find.text('归档失败，消息状态未改变'), findsOneWidget);
    expect(find.text('消息已归档，未创建任务。'), findsNothing);
    expect(DemoTaskStore.instance.total, 9);

    // 状态一个字段都没动
    expect(await chipCount(tester, '未处理'), seedPending);
    expect(await chipCount(tester, '已归档'), seedArchived);
    expect(await chipCount(tester, '已生成任务'), seedConverted);
    expect(find.text(target), findsOneWidget);
    expect(find.text('已归档（演示）'), findsOneWidget, reason: '只有种子里那条');
  });

  testWidgets('界面明确说明是演示数据、退出后不保存',
      (WidgetTester tester) async {
    await openInbox(tester);
    expect(find.textContaining('演示数据：消息来自本地模拟'), findsOneWidget);

    await openDetail(tester, target);
    expect(find.text('当前为界面演示，尚未接入本地数据库，内容不会保存'),
        findsOneWidget);
  });

  testWidgets('小屏 + 1.35 倍字体：详情面板不溢出（归档按钮文案最长的一档）',
      (WidgetTester tester) async {
    // 360dp 是 docs/test_report.md 里声明支持的最小宽度，1.35 倍是
    // Android「大字体」档。归档按钮在已转化 / 已归档两种状态下文案更长，
    // 这里专压这两档。
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await openInbox(tester);
    // '已转化为任务' 是三个按钮文案里最长的，先压这一档
    await openDetail(tester, convertedSeed);
    expect(find.text('已转化为任务（演示数据，未关联具体任务）'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 再看未处理那条（'归档' 按钮可点）
    await tester.binding.handlePopRoute();
    await settle(tester);
    await settle(tester);
    await openDetail(tester, target);
    expect(find.widgetWithText(PrimaryButton, '归档'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
