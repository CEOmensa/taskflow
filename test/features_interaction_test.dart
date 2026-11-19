import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/confirm_dialog.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/design_system/components/status_tag.dart';
import 'package:taskflow/design_system/components/task_card.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'support/workbench_nav.dart';

/// 交互验收：验证「用户真的看到了结果」，而不是只检查组件存在。
///
/// 覆盖本轮评审指出的问题：
/// - 快速添加到底有没有把任务加进列表（原来只弹提示）；
/// - 勾选是否真的改变状态（原来只给演示提示）；
/// - 左滑删除是否有反馈、能不能撤销；
/// - 搜索是否会在输入时误创建任务；
/// - 确认弹窗是否有 300ms 的淡入 + 轻微放大。
void main() {
  setUp(() {
    AppConfig.themeMode.value = ThemeMode.system;
    // 演示任务源是单例，用例之间会互相污染（上一条用例加的任务会留在列表里）。
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  /// 兼容旧用例的导航入口：把图标映射到重构后的位置。
  ///
  /// 任务 / 消息已经不在底部导航里，它们现在是工作台的子 Tab；
  /// 其余图标（日历、我的）仍然直接点底部栏目。
  Future<void> openTab(WidgetTester tester, IconData icon) async {
    if (icon == Icons.assignment_outlined) {
      await openWorkbenchTab(tester, '任务');
      return;
    }
    if (icon == Icons.inbox_outlined) {
      await openWorkbenchTab(tester, '消息');
      return;
    }
    if (icon == Icons.home_outlined) {
      await openWorkbenchTab(tester, '概览');
      return;
    }
    await tester.tap(find.byIcon(icon));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 让 SnackBar 的自动消失定时器走完，避免测试结束时留下 pending timer。
  Future<void> flushSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('快速添加真的把演示任务加进列表，空输入不新增',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    expect(find.text('共 9 项 · 演示数据'), findsOneWidget);

    // 空输入
    await tester.enterText(find.byType(TextFormField), '   ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('共 9 项 · 演示数据'), findsOneWidget);
    await flushSnackBar(tester);

    // 正常输入
    await tester.enterText(find.byType(TextFormField), '复习电路第三章');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('共 10 项 · 演示数据'), findsOneWidget);
    expect(find.text('复习电路第三章'), findsOneWidget);
    await flushSnackBar(tester);
  });

  testWidgets('搜索只筛选，不会创建任务', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await tester.pumpAndSettle();

    // 分类已从界面退役，搜索范围只剩名称与备注。
    expect(find.text('搜索任务名称或备注'), findsOneWidget);

    // 输入一个不存在的关键词：任务总数不变，列表进入空态
    await tester.enterText(find.byType(TextFormField).first, '不存在的任务xyz');
    await tester.pumpAndSettle();
    expect(find.text('共 9 项 · 演示数据'), findsOneWidget);
    expect(find.text('没有找到「不存在的任务xyz」'), findsOneWidget);
  });

  testWidgets('勾选真的改变任务状态并进入「已完成」分组',
      (WidgetTester tester) async {
    // 第十三轮起勾选是「原地停留 → 收起 → 归组」三段，整段约 840ms，
    // 这里按阶段推进，不再用「点完 300ms 就断言已换组」。
    //
    // **时钟必须钉死**：种子任务按 `AppClock.now()` 相对生成，下面断言的
    // 「今天 · 2」依赖「今天 21:30 那条还在未来」。用真实时钟跑，21:30 之后
    // 它变成逾期、今天只剩 1 条，这条断言就会在晚上九点半后无端变红——
    // 那是用例对墙上时钟的依赖，不是功能坏了。钉到 15:30 后，种子和断言
    // 用的是同一时刻，白天晚上都跑得出同样结果。
    final DateTime pinnedNow = DateTime(2026, 11, 15, 15, 30);
    AppClock.use(() => pinnedNow);
    addTearDown(AppClock.reset);
    DemoTaskStore.instance.resetForTest();

    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    final Finder card = find.ancestor(
      of: find.text('高等数学第 3 章习题'),
      matching: find.byType(TaskCard),
    );
    expect(card, findsOneWidget);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();

    // 勾选：点 48dp 触控区里的圆环
    await tester.tap(
      find.descendant(of: card, matching: find.byType(InkResponse)).first,
    );
    await tester.pump();
    // 300ms：数据已改、卡片还在原位显示已完成样式
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('任务已完成'), findsOneWidget);
    expect(find.text('今天 · 2'), findsOneWidget, reason: '停留期内还留在「今天」');
    expect(find.text('已完成 · 2'), findsOneWidget, reason: '还没归组');

    // 再等 800ms：收起 + 展开走完，卡片落到「已完成」
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('今天 · 1'), findsOneWidget);
    expect(find.text('已完成 · 3'), findsOneWidget);

    // 再点一次可以恢复（任务已移到「已完成」分组，先滚到可见）
    await tester.ensureVisible(card);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.descendant(of: card, matching: find.byType(InkResponse)).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已恢复为待完成'), findsOneWidget);

    // 取消完成同样走完三段，最后回到「今天」
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('已完成 · 2'), findsOneWidget);
    await flushSnackBar(tester);
  });


  testWidgets('任务左滑删除后可以撤销', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    final Finder card = find.ancestor(
      of: find.text('高等数学第 3 章习题'),
      matching: find.byType(TaskCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.drag(card, const Offset(-500, 0));
    await tester.pumpAndSettle();

    // 第七轮起左滑先停在触发位弹确认，确认之后才真的移除
    expect(find.text('删除这条任务？'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsOneWidget,
        reason: '确认窗口弹出时任务不得从列表消失');

    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();

    expect(find.textContaining('已删除「高等数学第 3 章习题」'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsNothing);
    expect(find.text('共 8 项 · 演示数据'), findsOneWidget);

    await tester.ensureVisible(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);
    expect(find.text('共 9 项 · 演示数据'), findsOneWidget);
    await flushSnackBar(tester);
  });

  testWidgets('收集箱删除后可以撤销，清空搜索不会清掉筛选',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.inbox_outlined);

    // 收集箱里的 AI 状态点是无限循环动画，这里统一用 pump 推进，
    // 不能用 pumpAndSettle（永远等不到静止）。
    Future<void> settle() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // 切到「未处理」筛选。第九轮起标签上带条数（「未处理 5」），
    // 所以按 label 字段匹配而不是按文本整串匹配。
    final Finder pendingChipFinder = find.byWidgetPredicate(
      (Widget w) => w is AppFilterChip && w.label == '未处理',
    );
    await tester.tap(pendingChipFinder);
    await settle();

    // 输入关键词再清空：筛选应仍然停在「未处理」
    await tester.enterText(find.byType(TextFormField).first, '高数');
    await settle();
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await settle();

    final AppFilterChip pendingChip =
        tester.widget<AppFilterChip>(pendingChipFinder);
    expect(pendingChip.selected, isTrue);

    // 左滑删除第一条消息：第五轮起需要二次确认
    final Finder firstCard = find.byType(InboxMessageCard).first;
    final int before = tester.widgetList(find.byType(InboxMessageCard)).length;
    await tester.drag(firstCard, const Offset(-500, 0));
    await settle();

    // 弹确认窗口，且卡片此刻仍在列表里（不能先消失再问）
    expect(find.text('删除这条消息？'), findsOneWidget);
    expect(
      tester.widgetList(find.byType(InboxMessageCard)).length,
      before,
      reason: '确认窗口弹出时卡片不得从列表消失',
    );

    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('已移入回收站，7 天后自动清除（演示数据）'), findsOneWidget);
    expect(
      tester.widgetList(find.byType(InboxMessageCard)).length,
      before - 1,
    );

    await tester.ensureVisible(find.byType(SnackBarAction));
    await settle();
    await tester.tap(find.byType(SnackBarAction));
    await settle();
    expect(
      tester.widgetList(find.byType(InboxMessageCard)).length,
      before,
    );
    await flushSnackBar(tester);
  });

  testWidgets('确认弹窗带 300ms 淡入 + 轻微放大动效',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final BuildContext context =
        tester.element(find.byType(Scaffold).first);
    // ignore: unawaited_futures
    ConfirmDialog.show(context,
        title: '删除任务？', message: '删除后不可恢复。', dangerous: true);

    await tester.pump(); // 起始帧
    expect(find.byType(ScaleTransition), findsWidgets);
    final ScaleTransition scale = tester.widget<ScaleTransition>(
      find.byType(ScaleTransition).last,
    );
    final double startScale = scale.scale.value;
    expect(startScale, lessThan(1.0));

    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('删除任务？'), findsOneWidget);

    // 收尾：关掉弹窗并等动画结束
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('状态标签高度随字体放大自适应，不裁字',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: const Scaffold(
            body: Center(child: StatusTag(label: '考试复习')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Size size = tester.getSize(find.byType(StatusTag));
    expect(size.height, greaterThan(24));
    expect(tester.takeException(), isNull);
  });

  testWidgets('深色主题下首页可正常渲染且快速添加按钮不带阴影',
      (WidgetTester tester) async {
    AppConfig.themeMode.value = ThemeMode.dark;
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.text('今日概览'), findsOneWidget);

    // 首页右下角现在是统一的正方形加号（快速添加），不再是 AI 悬浮球。
    final Finder fab = find.byIcon(Icons.add_rounded);
    final Container container = tester.widget<Container>(
      find.ancestor(of: fab, matching: find.byType(Container)).first,
    );
    final BoxDecoration decoration = container.decoration! as BoxDecoration;
    expect(decoration.boxShadow, isNull);
    expect(tester.takeException(), isNull);
  });
}
