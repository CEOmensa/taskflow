import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/navigation/navigation_config.dart';

void main() {
  setUp(() {
    AppConfig.themeMode.value = ThemeMode.system;
  });

  tearDown(() {
    AppConfig.themeMode.value = ThemeMode.system;
  });

  testWidgets('App 启动后展示首页与底部导航', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    expect(find.text('TaskFlow'), findsOneWidget);
    expect(find.text('今日概览'), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.event_note_outlined), findsOneWidget);
    expect(find.byIcon(Icons.inbox_outlined), findsOneWidget);
    expect(find.byIcon(Icons.assignment_outlined), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
  });

  testWidgets('底部导航切换到任务页并保留页面状态',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.assignment_outlined));
    await tester.pumpAndSettle();

    expect(find.text('任务列表'), findsOneWidget);
    expect(find.byIcon(Icons.assignment_rounded), findsOneWidget);

    // 切回首页，再切回任务页，验证 IndexedStack 保留页面（不重建报错）
    await tester.tap(find.byIcon(Icons.home_outlined));
    await tester.pumpAndSettle();
    expect(find.text('今日概览'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.assignment_outlined));
    await tester.pumpAndSettle();
    expect(find.text('任务列表'), findsOneWidget);
  });

  testWidgets('筛选栏切换会改变任务列表展示数量',
      (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.assignment_outlined));
    await tester.pumpAndSettle();

    expect(find.text('当前显示 9 项'), findsOneWidget);
    await tester.tap(find.widgetWithText(AppFilterChip, '已完成'));
    await tester.pumpAndSettle();
    expect(find.text('当前显示 2 项'), findsOneWidget);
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
