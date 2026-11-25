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
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/today_progress_summary.dart';
import 'package:taskflow/navigation/navigation_config.dart';

import 'support/workbench_nav.dart';

/// 导航：四大栏目 + 工作台两个内部 Tab（V2.10 起「概览」并入「清单」）。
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

  testWidgets('启动后停在工作台清单，底部只有四个栏目',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 默认页是清单：顶部胶囊选中第 0 个，页面上是清单而不是旧概览。
    expect(find.byType(TasksPage), findsOneWidget);
    expect(find.byType(TodayProgressSummary), findsOneWidget);
    expect(find.text('近期安排'), findsNothing);

    // 工作台只剩两个内部 Tab（V2.10）
    expect(find.byType(AppSegmentedControl), findsOneWidget);
    for (final String label in <String>['清单', '消息']) {
      expect(
        find.descendant(
          of: find.byType(AppSegmentedControl),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(AppSegmentedControl),
        matching: find.text('概览'),
      ),
      findsNothing,
      reason: '概览子页已取消，顶部不该再有这个入口',
    );
    expect(
      tester
          .widget<AppSegmentedControl>(find.byType(AppSegmentedControl))
          .selectedIndex,
      0,
      reason: '默认选中清单',
    );

    // 四个底部栏目：工作台（选中）/ 日历 / AI 助手 / 我的
    expect(find.byIcon(Icons.dashboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.event_note_outlined), findsOneWidget);
    expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);

    // 旧的「任务」「收集箱」不再是底部栏目
    expect(find.byIcon(Icons.assignment_outlined), findsNothing);
    expect(find.byIcon(Icons.inbox_outlined), findsNothing);
  });

  testWidgets('工作台内部切到消息页，切回清单状态还在', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.textContaining('今天 ·'), findsWidgets);

    await openWorkbenchTab(tester, '消息');
    expect(find.text('待处理'), findsOneWidget);

    await openWorkbenchTab(tester, '清单');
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
    // B6 起日历只剩三类，副标题也如实写清三类（「学习计划」不再是类型）。
    expect(find.textContaining('考试、任务、个人安排'), findsOneWidget);

    // 回工作台：不应该被重置成清单
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('近期安排'), findsNothing);
    expect(find.text('待处理'), findsOneWidget, reason: '仍然停在消息 Tab');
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

    // 全部筛选下展示过期分组标题（带数量的分组头）。
    // B4 起组头措辞按组内类型定：已逾期 / 已过期 / 已逾期／已过期，
    // 这里只关心「有没有这个分组」，所以用能匹配三种措辞 + 「· 数量」的正则。
    // 不能只写 `已逾期`：那也会命中卡片上的状态标签，看不出分组到底在不在。
    final Finder overdueGroup =
        find.textContaining(RegExp(r'已(逾期|过期)(／已(逾期|过期))? ·'));
    expect(overdueGroup, findsWidgets);
    await tester.tap(find.widgetWithText(AppFilterChip, '已完成'));
    await tester.pumpAndSettle();
    // 已完成筛选下不再出现过期分组
    expect(overdueGroup, findsNothing);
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
