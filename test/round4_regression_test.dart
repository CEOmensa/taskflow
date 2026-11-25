import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_progress.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'support/workbench_nav.dart';

/// 第四轮验收整改的回归测试。对应评审提出的三个问题：
/// 1. 跨天会静默重置演示任务（连用户自己加的一起清掉）；
/// 2. 详情页「删除任务」只弹提示，与列表左滑删除的行为不一致；
/// 3. 前台刷新计时器在切到后台后没有停。
void main() {
  setUp(() {
    AppConfig.themeMode.value = ThemeMode.system;
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  tearDown(() {
    AppConfig.themeMode.value = ThemeMode.system;
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    AppClock.reset();
  });

  /// 兼容旧用例的导航入口：把图标映射到重构后的位置。
  ///
  /// 任务 / 消息已经不在底部导航里，它们现在是工作台的子 Tab；
  /// 其余图标（日历、我的）仍然直接点底部栏目。
  Future<void> openTab(WidgetTester tester, IconData icon) async {
    if (icon == Icons.assignment_outlined) {
      await openWorkbenchTab(tester, '清单');
      return;
    }
    if (icon == Icons.inbox_outlined) {
      await openWorkbenchTab(tester, '消息');
      return;
    }
    await tester.tap(find.byIcon(icon));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> flushSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  /// 清单页副标题的计数文案（B4 起三类混排，总数不再是固定的 9）。
  String totalLabel() {
    final int n = ArrangementStore.instance.confirmedArrangements.length;
    return '共 $n 项 · 演示数据';
  }

  testWidgets('应用跨过午夜后，用户添加的任务与勾选状态都还在',
      (WidgetTester tester) async {
    DateTime fake = DateTime(2026, 11, 15, 23, 50);
    AppClock.use(() => fake);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    expect(find.text(totalLabel()), findsOneWidget);

    // 用户在睡前加一条只存在于内存的演示任务
    await tester.enterText(find.byType(TextFormField), '睡前记的一笔');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(totalLabel()), findsOneWidget);
    await flushSnackBar(tester);

    // 再把一条今天的任务勾掉
    final Finder target = find.ancestor(
      of: find.text('英语四级词汇 List 5'),
      matching: find.byType(ArrangementCard),
    );
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: target, matching: find.byType(InkResponse)).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await flushSnackBar(tester);

    // 应用一直开着，时间跨过午夜
    fake = DateTime(2026, 11, 16, 0, 5);
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();

    // 关键断言：用户的东西一件都不能少
    expect(find.text(totalLabel()), findsOneWidget,
        reason: '跨天不应该重新播种整份列表');
    expect(find.text('睡前记的一笔'), findsOneWidget,
        reason: '用户添加的任务必须保留');

    // 勾选状态保留：已勾掉的那条仍在「已完成」分组里
    expect(find.textContaining('已完成 ·'), findsWidgets);
    expect(DemoTaskStore.instance.byId('task-003')?.isCompleted, isTrue);

    // 昨天没做完的种子任务会自然变成逾期，而不是被抹掉
    expect(
      DemoTaskStore.instance.byId('task-001'),
      isNotNull,
    );
  });

  testWidgets('详情页删除任务与列表一致：真的删除，并且可以撤销',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.assignment_outlined);

    final Finder card = find.ancestor(
      of: find.text('高等数学第 3 章习题'),
      matching: find.byType(ArrangementCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    // 旧文案「演示模式下不会真的删除数据」必须消失
    expect(find.textContaining('不会真的删除'), findsNothing);

    await tester.ensureVisible(find.text('删除安排'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除安排'));
    await tester.pumpAndSettle();

    // 确认弹窗
    expect(find.text('删除安排？'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    // 已经回到列表，而且这条真的没了
    expect(find.text('安排详情'), findsNothing);
    expect(find.text('高等数学第 3 章习题'), findsNothing);
    expect(find.text(totalLabel()), findsOneWidget);
    expect(find.textContaining('「高等数学第 3 章习题」已移入回收站'), findsOneWidget);

    // 撤销路径与左滑删除完全一致
    await tester.tap(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);
    expect(find.text(totalLabel()), findsOneWidget);
    await flushSnackBar(tester);
  });

  testWidgets('切到后台会停掉时间轮询，回前台再恢复',
      (WidgetTester tester) async {
    DateTime fake = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => fake);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(AppTicker.instance.isTicking, isTrue,
        reason: '在前台时应该有且只有一个计时器在跑');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();

    expect(AppTicker.instance.isTicking, isFalse,
        reason: '进后台必须停表，不能靠系统限制被动等待');

    // 在后台待了很久，回前台要一次性对齐到当前时间
    fake = DateTime(2026, 11, 15, 20, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(AppTicker.instance.isTicking, isTrue, reason: '回前台要重新开始轮询');

    // 回前台立即对齐时间：到 20:00 后今天已有安排过时刻，今日进度的提示语
    // 必须换成「其中 N 项已过时间」，而不是停在早上那份。
    // （概览的问候语随概览一起下线，改用清单顶部的进度作为同一口径的观察点。）
    final ({int completed, int pending, int overdue}) progress = todayProgress(
      ArrangementStore.instance.confirmedArrangements,
      fake,
    );
    final String hint = progress.pending == 0
        ? '今天的安排都完成了'
        : progress.overdue > 0
            ? '还有 ${progress.pending} 项待完成，其中 ${progress.overdue} 项已过时间'
            : '还有 ${progress.pending} 项待完成';
    expect(find.text(hint), findsOneWidget);
  });
}
