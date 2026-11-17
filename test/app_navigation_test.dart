import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/constants/app_strings.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/navigation_config.dart';

import 'support/workbench_nav.dart';

/// 导航：四大栏目 + 工作台三个内部 Tab。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
  });

  testWidgets('启动后停在工作台概览，底部只有四个栏目',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.text('今日概览'), findsOneWidget);
    // 工作台的三个内部 Tab
    expect(find.byType(AppSegmentedControl), findsOneWidget);
    for (final String label in <String>['概览', '任务', '消息']) {
      expect(
        find.descendant(
          of: find.byType(AppSegmentedControl),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }

    // 四个底部栏目：工作台（选中）/ 日历 / AI 助手 / 我的
    expect(find.byIcon(Icons.dashboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.event_note_outlined), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);

    // 旧的「任务」「收集箱」不再是底部栏目
    expect(find.byIcon(Icons.assignment_outlined), findsNothing);
    expect(find.byIcon(Icons.inbox_outlined), findsNothing);
  });

  testWidgets('工作台内部切到任务页，切回来状态还在', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await openWorkbenchTab(tester, '任务');
    expect(find.textContaining('今天 ·'), findsWidgets);

    await openWorkbenchTab(tester, '概览');
    expect(find.text('今日概览'), findsOneWidget);

    await openWorkbenchTab(tester, '任务');
    expect(find.textContaining('今天 ·'), findsWidgets);
  });

  testWidgets('从日历切回工作台，仍然停在上次的子 Tab',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await openWorkbenchTab(tester, '消息');
    expect(find.textContaining('共 '), findsWidgets);

    await tester.tap(find.byIcon(Icons.event_note_outlined));
    await tester.pumpAndSettle();
    // V2.1 起日历有四类事件，副标题也如实写清四类。
    expect(find.textContaining('个人安排、学习计划'), findsOneWidget);

    // 回工作台：不应该被重置成「概览」
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    // 消息页有一颗刻意做成无限循环的「AI 提取中」闪烁圆点，
    // pumpAndSettle 在这里等不到静止，按固定时长推进即可。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('今日概览'), findsNothing);
    expect(find.text('消息列表'), findsOneWidget);
  });

  testWidgets('底部导航可以切到 AI 助手与我的', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pumpAndSettle();
    expect(find.byType(AiAssistantPage), findsOneWidget);
    expect(find.textContaining('演示模式'), findsWidgets);

    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();
    expect(find.text(AppStrings.profile), findsWidgets);
  });

  testWidgets('筛选栏切换会改变任务列表展示数量', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '任务');

    // 全部筛选下展示「已逾期 · N」分组标题（带数量的分组头）
    expect(find.textContaining('已逾期 ·'), findsWidgets);
    await tester.tap(find.widgetWithText(AppFilterChip, '已完成'));
    await tester.pumpAndSettle();
    // 已完成筛选下不再出现「已逾期」分组
    expect(find.textContaining('已逾期 ·'), findsNothing);
  });

  testWidgets('主题设置是真实生效的功能', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final NavigatorState navigator = AppNavigator.rootKey.currentState!;
    navigator.pushNamed(AppRoutes.themeSettings);
    await tester.pumpAndSettle();

    expect(find.text('主题设置'), findsOneWidget);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(AppConfig.themeMode.value, ThemeMode.dark);
  });
}
