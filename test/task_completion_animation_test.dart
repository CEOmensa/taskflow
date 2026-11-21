import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'support/workbench_nav.dart';

/// 第十三轮：勾选完成的三段式反馈。
///
/// 评审原话：「点击圆圈后任务立即跳到列表底部的已完成区域，用户很难看到操作
/// 反馈」。本组用例盯的就是这条时间线——
///
/// | 时刻 | 应该看到 |
/// |---|---|
/// | 0ms | 圆环弹一下，数据已改 |
/// | 0~600ms | 卡片**留在原位置**，删除线 + 「已完成」标签（这是"我点中了"的证据） |
/// | 600~840ms | 高度压到 0 淡出，后面的卡片往上补位 |
/// | 840ms 之后 | 出现在「已完成」分组 |
///
/// 演示数据（以 2026-11-16 10:00 为准）：已逾期 1、今天 2、接下来 4、已完成 2。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    // 单例会被上一条用例污染，必须重置后再播种。
    DemoTaskStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  /// 打开任务页。视口拉高到能一次装下九个任务，避免为了看「已完成」分组来回滚动。
  Future<void> openTasks(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '任务');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 清单里应该出现的卡片数：三类 active 安排，去掉未确认的 AI 建议。
  ///
  /// B4 起清单不再只有任务，写死 9 会一改种子就挂；这里按真实数据算。
  int cardCount() => ArrangementStore.instance.arrangements
      .where((a) => !a.isAiSuggested)
      .length;

  /// 卡片上 48dp 触控区里的圆环（[ArrangementCard] 里唯一的 InkResponse）。
  Finder circleOf(String title) {
    return find
        .descendant(
          of: find.ancestor(
            of: find.text(title),
            matching: find.byType(ArrangementCard),
          ),
          matching: find.byType(InkResponse),
        )
        .first;
  }

  Finder cardOf(String title) {
    return find.ancestor(of: find.text(title), matching: find.byType(ArrangementCard));
  }

  /// 让 SnackBar 与各类计时器走完，避免测试结束时留下 pending timer。
  Future<void> flush(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('勾选后先原地显示已完成样式，再收起到「已完成」分组',
      (WidgetTester tester) async {
    await openTasks(tester);

    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('已完成 · 2'), findsOneWidget);
    final Offset before = tester.getTopLeft(cardOf('高等数学第 3 章习题'));

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 关键点一：数据已经改了（首页统计同步），但卡片没动。
    expect(find.text('已标记完成'), findsOneWidget);
    expect(
      tester.getTopLeft(cardOf('高等数学第 3 章习题')),
      before,
      reason: '停留期内卡片不该移动，否则还是「点完就跳走」',
    );
    expect(find.text('今天 · 2'), findsOneWidget, reason: '还留在「今天」这一组');
    expect(find.text('已完成 · 2'), findsOneWidget, reason: '还没归入「已完成」');

    // 关键点二：原位就已经是已完成样式——删除线与「已完成」标签都在。
    final Finder card = cardOf('高等数学第 3 章习题');
    expect(
      find.descendant(of: card, matching: find.text('已完成')),
      findsOneWidget,
    );
    final Text title = tester.widget<Text>(
      find.descendant(of: card, matching: find.text('高等数学第 3 章习题')),
    );
    expect(title.style?.decoration, TextDecoration.lineThrough);

    // 停留结束 → 收起 → 归组。
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('今天 · 1'), findsOneWidget);
    expect(find.text('已完成 · 3'), findsOneWidget);

    await flush(tester);
  });

  testWidgets('「待完成」筛选下也是先反馈再移出，不是瞬间消失',
      (WidgetTester tester) async {
    await openTasks(tester);
    // 卡片上的状态标签也叫「待完成」，这里必须点筛选条。
    await tester.tap(
      find.descendant(
        of: find.byType(AppFilterChip),
        matching: find.text('待完成'),
      ).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 它已经不符合「待完成」筛选，但此刻仍在屏幕上（停留 + 收起）。
    expect(
      find.text('高等数学第 3 章习题'),
      findsOneWidget,
      reason: '筛选条件变了也要先把完成反馈播完，不能同帧消失',
    );
    expect(find.text('今天 · 2'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('高等数学第 3 章习题'), findsNothing);
    expect(find.text('今天 · 1'), findsOneWidget);

    await flush(tester);
  });

  testWidgets('撤销：状态回滚，卡片留在原分组，不留残影',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(DemoTaskStore.instance.byId('task-001')!.isCompleted, isTrue);

    await tester.tap(find.text('撤销'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(DemoTaskStore.instance.byId('task-001')!.isCompleted, isFalse);
    expect(find.text('已恢复为待完成'), findsOneWidget);
    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('已完成 · 2'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);

    // 撤销之后原定的收起不能再来一次（残影）。
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsOneWidget);

    await flush(tester);
  });

  testWidgets('停留期内再点一次 = 取消完成，状态不会来回翻转',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    // 停留期内（600ms 以内）再点一次
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(DemoTaskStore.instance.byId('task-001')!.isCompleted, isFalse);
    expect(find.text('已恢复为待完成'), findsOneWidget);
    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.text('已完成 · 2'), findsOneWidget);
    // 只有一张卡片，没有「幽灵」和真身同时出现
    expect(find.byType(ArrangementCard), findsNWidgets(cardCount()));

    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('今天 · 2'), findsOneWidget);
    expect(find.byType(ArrangementCard), findsNWidgets(cardCount()));

    await flush(tester);
  });

  testWidgets('收起动画进行中再点：忽略，不打断也不重复',
      (WidgetTester tester) async {
    await openTasks(tester);

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    // 700ms：停留已过，正在收起（600~840ms）
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(circleOf('高等数学第 3 章习题'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(DemoTaskStore.instance.byId('task-001')!.isCompleted, isTrue);
    expect(find.text('今天 · 1'), findsOneWidget);
    expect(find.text('已完成 · 3'), findsOneWidget);
    expect(find.byType(ArrangementCard), findsNWidgets(cardCount()), reason: '不能出现重复卡片');

    await flush(tester);
  });

  testWidgets('系统开启「减少动画」：跳过位移，但完成状态与文字反馈照给',
      (WidgetTester tester) async {
    tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );

    await openTasks(tester);

    await tester.tap(circleOf('高等数学第 3 章习题'));
    await tester.pump();
    await tester.pump();

    // 没有停留、没有收起：直接归组，但「已标记完成」照常出现。
    expect(DemoTaskStore.instance.byId('task-001')!.isCompleted, isTrue);
    expect(find.text('已标记完成'), findsOneWidget);
    expect(find.text('今天 · 1'), findsOneWidget);
    expect(find.text('已完成 · 3'), findsOneWidget);
    expect(find.byType(SizeTransition), findsNothing);

    await flush(tester);
  });
}
