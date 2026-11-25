import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/date_utils.dart';
import 'package:taskflow/design_system/colors.dart';
import 'package:taskflow/design_system/components/app_card.dart';
import 'package:taskflow/design_system/components/app_state_view.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/design_system/components/state_views.dart';
import 'package:taskflow/design_system/components/status_tag.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/shared/data/arrangement_progress.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/mock/tasks_mock_data.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

Widget wrap(Widget child) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  group('设计系统与日期工具', () {
    test('浅色与深色色板均可用且主色不同', () async {
      expect(AppPalette.light.brand, isNot(AppPalette.dark.brand));
      expect(AppPalette.light.surface, isNot(AppPalette.dark.surface));
      expect(AppPalette.light.textPrimary,
          isNot(AppPalette.dark.textPrimary));
    });

    test('月视图网格固定 42 格且从周一开始', () async {
      final List<DateTime> grid =
          AppDateUtils.monthGrid(DateTime(2026, 11, 1));
      expect(grid.length, 42);
      expect(grid.first.weekday, DateTime.monday);
      expect(grid.last.weekday, DateTime.sunday);
    });

    test('跨月加减会处理月末溢出', () async {
      final DateTime result =
          AppDateUtils.addMonths(DateTime(2026, 1, 31), 1);
      expect(result.year, 2026);
      expect(result.month, 2);
      expect(result.day, 28);
    });

    test('同一天判断忽略时分秒', () async {
      expect(
        AppDateUtils.isSameDay(
          DateTime(2026, 11, 14, 8, 30),
          DateTime(2026, 11, 14, 23, 59),
        ),
        isTrue,
      );
      expect(AppDateUtils.weekDays(DateTime(2026, 11, 14)).length, 7);
    });

    test('演示数据符合预期，今日进度与统一数据源同一口径', () async {
      final DateTime now = DateTime(2026, 11, 14, 10);
      // 种子数据按 AppClock 生成，不把时钟钉住的话「今天」就对不上。
      AppClock.use(() => now);
      DemoTaskStore.instance.resetForTest();
      DemoCalendarStore.instance.resetForTest();
      ArrangementStore.instance.resetForTest();
      addTearDown(() {
        AppClock.reset();
        DemoTaskStore.instance.resetForTest();
        DemoCalendarStore.instance.resetForTest();
        ArrangementStore.instance.resetForTest();
      });

      final List tasks = TasksMockData.items(now);
      expect(tasks.length, 9);

      // 今日进度（V2.10 起挂在清单顶部）不再自己聚合一份快照：
      // 它读的就是中央 Store 的正式安排。
      // 这里验的是「同一份数据、同一套今天口径」，不是某个中间层的数字。
      final List<Arrangement> confirmed =
          ArrangementStore.instance.confirmedArrangements;
      expect(confirmed, isNotEmpty);

      final ({int completed, int pending, int overdue}) progress =
          todayProgress(confirmed, now);
      expect(progress.completed + progress.pending, greaterThan(0),
          reason: '演示数据里今天应当有安排');
      expect(progress.completed, greaterThanOrEqualTo(1));

      // 今天的安排条数 = 三类里 dueAt 落在今天的条数（没有第四种来源）。
      final int todayCount = confirmed
          .where((Arrangement a) =>
              a.dueAt != null && AppDateUtils.isSameDay(a.dueAt!, now))
          .length;
      expect(todayCount, progress.completed + progress.pending);
    });
  });

  group('通用组件', () {
    testWidgets('AppCard 展示内容并响应点击', (WidgetTester tester) async {
      int taps = 0;
      await tester.pumpWidget(wrap(
        AppCard(
          onTap: () => taps++,
          child: const Text('卡片内容'),
        ),
      ));
      expect(find.text('卡片内容'), findsOneWidget);
      await tester.tap(find.text('卡片内容'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('StatusTag 与 AppFilterChip 支持选中切换',
        (WidgetTester tester) async {
      bool selected = false;
      await tester.pumpWidget(wrap(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const StatusTag(label: '待完成', tone: StatusTone.info),
            AppFilterChip(
              label: '今日',
              selected: selected,
              onTap: () => selected = true,
            ),
          ],
        ),
      ));
      expect(find.text('待完成'), findsOneWidget);
      expect(find.text('今日'), findsOneWidget);
      await tester.tap(find.text('今日'));
      await tester.pump();
      expect(selected, isTrue);
    });

    testWidgets('空 / 加载 / 错误三种状态视图均可渲染',
        (WidgetTester tester) async {
      await tester.pumpWidget(wrap(
        const EmptyState(title: '空状态', message: '暂无数据'),
      ));
      expect(find.text('空状态'), findsOneWidget);

      await tester.pumpWidget(wrap(const LoadingView()));
      // 规范第 16 节：加载态用骨架屏，不再是全屏居中转圈
      expect(find.byType(LoadingView), findsOneWidget);

      await tester.pumpWidget(wrap(
        const ErrorView(message: '加载失败'),
      ));
      expect(find.text('出了点问题'), findsOneWidget);
      expect(find.text('加载失败'), findsOneWidget);
    });

    testWidgets('AppStateView 四种状态切换正确', (WidgetTester tester) async {
      for (final AppViewState state in AppViewState.values) {
        await tester.pumpWidget(wrap(
          AppStateView(
            state: state,
            emptyTitle: '没有内容',
            errorMessage: '发生错误',
            child: const Text('正常内容'),
          ),
        ));
        switch (state) {
          case AppViewState.normal:
            expect(find.text('正常内容'), findsOneWidget);
          case AppViewState.empty:
            expect(find.text('没有内容'), findsOneWidget);
          case AppViewState.loading:
            expect(find.byType(LoadingView), findsOneWidget);
          case AppViewState.error:
            expect(find.text('发生错误'), findsOneWidget);
        }
      }
    });
  });
}
