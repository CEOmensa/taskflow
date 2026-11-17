import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/profile/presentation/profile_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_shell.dart';

import 'support/workbench_nav.dart';

/// 底部栏目切换过渡（时长 / 方向 / 淡入 / 减少动画 / 连点 / 状态保留）。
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

  /// 取 AppShell 内最外层的那个 FadeTransition（栏目切换的淡入层）。
  /// 深度优先下它是 AppShell body 的第一层，页面内部的 FadeTransition 在其后。
  FadeTransition tabFade(WidgetTester tester) {
    return tester.widget<FadeTransition>(
      find
          .descendant(
            of: find.byType(AppShell),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
  }

  testWidgets('切换过渡时长的契约是 240ms', (WidgetTester tester) async {
    // 这条不是实现细节测试，而是防止后续被悄悄改回 160ms：
    // 160ms 在 60Hz 上只有 10 帧，配 14dp 位移用户常常看不到页面换过。
    expect(AppShell.tabTransitionDuration, const Duration(milliseconds: 240));
    expect(AppShell.tabEnterOffset, 14);
  });

  testWidgets('往右侧栏目切换：新页面从右侧进入，且此时未完全透明',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    // 只推进一帧：动画处在 t = 0，位移应是满额 14dp。
    await tester.pump();

    final double enterX = tester.getTopLeft(find.byType(CalendarPage)).dx;
    expect(enterX, closeTo(AppShell.tabEnterOffset, 0.6),
        reason: '工作台 → 日历是往右切，内容应从右侧（x 为正）进入');

    // t = 0 时的不透明度应等于下限，随后单调升到 1。
    expect(tabFade(tester).opacity.value, closeTo(AppShell.tabMinOpacity, 0.001));

    await tester.pump(AppShell.tabTransitionDuration);
    await tester.pump();

    expect(tester.getTopLeft(find.byType(CalendarPage)).dx, closeTo(0, 0.01),
        reason: '过渡结束必须精确归零，不能留下半像素偏移');
    expect(tabFade(tester).opacity.value, 1.0);
  });

  testWidgets('往左侧栏目切换：新页面从左侧进入', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 先到「我的」（第 4 栏），再回日历（第 2 栏）——目标在左侧。
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pump();

    final double enterX = tester.getTopLeft(find.byType(CalendarPage)).dx;
    expect(enterX, closeTo(-AppShell.tabEnterOffset, 0.6),
        reason: '我的 → 日历是往左切，内容应从左侧（x 为负）进入');

    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(CalendarPage)).dx, closeTo(0, 0.01));
  });

  testWidgets('底部导航的选中态在点击当帧就响应，不等过渡结束',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 初始选中「工作台」，AI 助手是未选中态。
    expect(find.byIcon(Icons.auto_awesome), findsNothing);

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump();

    // 动画才刚开始（内容还在位移中），但导航栏必须已经是选中态。
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
  });

  testWidgets('系统开启减少动画时，切换立即到位、没有位移',
      (WidgetTester tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    // 只给一帧：若还在做位移，这里会是 14dp。
    await tester.pump();

    expect(tester.getTopLeft(find.byType(CalendarPage)).dx, closeTo(0, 0.01),
        reason: '减少动画模式下不应有入场位移');
    expect(tabFade(tester).opacity.value, 1.0);
    // 页面确实换了，而不是"取消了切换"。
    expect(find.byIcon(Icons.event_note_rounded), findsOneWidget);
  });

  testWidgets('快速连点不同栏目：最终停在最后一栏，不卡在动画中间',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pump(const Duration(milliseconds: 40));
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pump(const Duration(milliseconds: 30));

    // 收尾：动画必须收敛（不会永远跑），且没有异常。
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(tester.getTopLeft(find.byType(ProfilePage)).dx, closeTo(0, 0.01));
    expect(find.byIcon(Icons.person_rounded), findsOneWidget);
    expect(find.byIcon(Icons.event_note_rounded), findsNothing);
  });

  testWidgets('切换后页面的 State 不被重建（状态保留的根因）',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 工作台时日历页在 IndexedStack 里但不可见，find.byType 默认跳过 offstage，
    // 必须显式带上 skipOffstage: false 才能拿到它的 State。
    final State<CalendarPage> calendarBefore = tester.state(
      find.byType(CalendarPage, skipOffstage: false),
    );

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pumpAndSettle();

    expect(identical(tester.state(find.byType(CalendarPage)), calendarBefore),
        isTrue, reason: 'IndexedStack 应保留同一个 State 实例，日历选中日期才不会丢');
  });

  testWidgets('搜索词在切换栏目后仍然保留', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await openWorkbenchTab(tester, '任务');

    // 任务页顶部第一个输入框是搜索框（点搜索图标后才出现的那一个，
    // 这里直接输入名称搜索）。
    await tester.tap(find.byIcon(Icons.search_rounded));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '电路');
    await tester.pumpAndSettle();
    expect(find.text('电路'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pumpAndSettle();

    expect(find.text('电路'), findsOneWidget, reason: '切回来搜索框里的字应该还在');
  });
}
