import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/app_card.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'support/workbench_nav.dart';

/// 第七轮：任务列表左滑删除的二次确认。
///
/// 与收集箱共用同一份 [SwipeConfirmCard]，因此这里重点验证：
/// 卡片停在触发位而不是直接消失、文案与危险样式、取消/返回键/点外部都复原、
/// 删除后 3 秒内可撤销且之后自动消失。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  Future<void> openTasks(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '任务');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  const String title = '高等数学第 3 章习题';

  Finder card() =>
      find.ancestor(of: find.text(title), matching: find.byType(ArrangementCard));

  /// 位移发生在 SwipeConfirmCard 内部的 Transform 上，量外层 TaskCard 得不到
  /// 真实偏移，必须量卡片表面 AppCard。
  Finder surface() =>
      find.descendant(of: card(), matching: find.byType(AppCard)).first;

  int cardCount(WidgetTester tester) =>
      tester.widgetList(find.byType(ArrangementCard)).length;

  /// 清单页副标题的计数文案。
  ///
  /// B4 起清单包含三类安排（去掉未确认的 AI 建议），总数不再是 9，
  /// 写死数字一改种子就挂；这里按真实数据算，[delta] 表示测试中途增删了几条。
  String totalLabel([int delta = 0]) {
    final int n =
        ArrangementStore.instance.arrangements.where((a) => !a.isAiSuggested).length +
            delta;
    return '共 $n 项 · 演示数据';
  }

  /// 左滑越过触发位并松手，返回静止后的卡片左边界。
  Future<double> swipeToTrigger(WidgetTester tester) async {
    await tester.ensureVisible(card());
    await tester.pumpAndSettle();
    await tester.drag(card(), const Offset(-150, 0));
    await tester.pumpAndSettle();
    return tester.getTopLeft(surface()).dx;
  }

  testWidgets('左滑越过触发位：弹确认窗口，卡片停在触发位而不是消失',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.ensureVisible(card());
    await tester.pumpAndSettle();
    final double restX = tester.getTopLeft(surface()).dx;
    final int before = cardCount(tester);

    final double stuckX = await swipeToTrigger(tester);

    expect(find.text('删除这条安排？'), findsOneWidget);
    expect(cardCount(tester), before, reason: '弹窗期间任务不得从列表移除');
    expect(restX - stuckX, closeTo(88, 8),
        reason: '卡片应停在触发位，而不是像 Dismissible 那样先滑出屏幕');
  });

  testWidgets('确认窗口文案与危险样式符合要求', (WidgetTester tester) async {
    await openTasks(tester);
    await swipeToTrigger(tester);

    expect(find.text('删除这条安排？'), findsOneWidget);
    expect(find.textContaining('将从清单移除'), findsOneWidget);
    expect(find.widgetWithText(SecondaryButton, '取消'), findsOneWidget);

    final Finder deleteBtn = find.widgetWithText(PrimaryButton, '删除');
    expect(deleteBtn, findsOneWidget);
    expect(tester.widget<PrimaryButton>(deleteBtn).dangerous, isTrue,
        reason: '删除是破坏性操作，必须用危险样式');

    // 要求 6：让用户知道这次操作不写真实数据库。
    expect(find.textContaining('不会写入真实数据库'), findsOneWidget);
  });

  testWidgets('点「删除」才真的移除，3 秒内可撤销',
      (WidgetTester tester) async {
    await openTasks(tester);
    final int before = cardCount(tester);
    await swipeToTrigger(tester);

    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();

    expect(find.text('删除这条安排？'), findsNothing);
    expect(cardCount(tester), before - 1);
    expect(find.text('高等数学第 3 章习题'), findsNothing);
    // 读的是删除之后的数据源，所以不需要再减一。
    expect(find.text(totalLabel()), findsOneWidget);
    expect(find.textContaining('已删除「$title」'), findsOneWidget);

    await tester.ensureVisible(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);
    expect(cardCount(tester), before);
  });

  testWidgets('底部提示条 3 秒后自动消失', (WidgetTester tester) async {
    await openTasks(tester);
    await swipeToTrigger(tester);

    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已删除「$title」'), findsOneWidget);

    // 2 秒时还在
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('已删除「$title」'), findsOneWidget);

    // 3 秒到点后自动收起（再给 400ms 走完退场动画）
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('已删除「$title」'), findsNothing);
  });

  testWidgets('点「取消」：不删除，卡片平滑滑回原位',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.ensureVisible(card());
    await tester.pumpAndSettle();
    final double restX = tester.getTopLeft(surface()).dx;
    final int before = cardCount(tester);
    final double stuckX = await swipeToTrigger(tester);

    await tester.tap(find.widgetWithText(SecondaryButton, '取消'));
    // 点击 -> pop -> showGeneralDialog Future 落地 -> 回弹启动，跨两帧才动。
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final double midX = tester.getTopLeft(surface()).dx;
    expect(midX, greaterThan(stuckX), reason: '应当在回弹途中，而不是瞬间跳回');
    expect(midX, lessThan(restX + 0.5));

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(surface()).dx, closeTo(restX, 0.5));
    expect(cardCount(tester), before);
    expect(find.textContaining('已删除「$title」'), findsNothing);
  });

  testWidgets('系统返回键关闭确认窗口：同样取消删除并复原卡片',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.ensureVisible(card());
    await tester.pumpAndSettle();
    final double restX = tester.getTopLeft(surface()).dx;
    final int before = cardCount(tester);
    await swipeToTrigger(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('删除这条安排？'), findsNothing);
    expect(cardCount(tester), before);
    expect(tester.getTopLeft(surface()).dx, closeTo(restX, 0.5));
  });

  testWidgets('点确认窗口外部关闭：同样取消删除并复原卡片',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.ensureVisible(card());
    await tester.pumpAndSettle();
    final double restX = tester.getTopLeft(surface()).dx;
    final int before = cardCount(tester);
    await swipeToTrigger(tester);

    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();

    expect(find.text('删除这条安排？'), findsNothing);
    expect(cardCount(tester), before);
    expect(tester.getTopLeft(surface()).dx, closeTo(restX, 0.5));
  });
}
