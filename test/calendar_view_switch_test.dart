import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/month_grid.dart';
import 'package:taskflow/features/calendar/presentation/widgets/timeline_board.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';

/// V2.7 B6 第六节：三视图切换与翻页的过渡。
///
/// 这一组只关心**「换内容时有没有过渡、换完状态对不对」**，
/// 不重复验翻页的方向与阈值（那些在 `calendar_swipe_month_test` /
/// `calendar_swipe_week_day_test` 里）。
///
/// ## 怎么断言「有过渡」
///
/// 过渡由页面里的 [AnimatedSwitcher] 做：换内容的瞬间，**旧内容还在淡出**，
/// 新内容已经进场——两者同时存在于树上。所以「切换中途能找到两个视图体」
/// 就是「有过渡」的可观测证据，而「切完只剩一个」证明旧内容真的被回收了
/// （否则每次切换都会在树里留一层残影，越用越卡）。
///
/// 为什么不用 `tester.pumpAndSettle()` 一路到底：settle 会直接跳到动画终点，
/// 中途那一帧看不到，等于没验。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  /// 打开日历页。
  ///
  /// 视口 2400 高：日视图时间轴 1008dp，600dp 的默认视口里时间块落在屏外。
  /// 必须带 `onGenerateRoute`：点时间块会 push 到统一详情页。
  Future<void> openCalendar(
    WidgetTester tester, {
    bool reduceMotion = false,
    double height = 2400,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(1000, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        onGenerateRoute: AppNavigation.onGenerateRoute,
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: const Scaffold(body: CalendarPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 切视图并**停在动画中途**：一次 pump 让新状态生效，再走 60ms。
  Future<void> tapView(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
  }

  /// 切视图并等动画走完。
  Future<void> switchTo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  TimelineBoard boardOf(WidgetTester tester) =>
      tester.widget<TimelineBoard>(find.byType(TimelineBoard));

  MonthGrid monthOf(WidgetTester tester) =>
      tester.widget<MonthGrid>(find.byType(MonthGrid));

  /// 在当前视图的视图体上横滑。
  ///
  /// 落点必须是视图体本身（月网格 / 时间轴），页面外层虽然也挂了横向手势，
  /// 但 drag 一个具体控件更接近用户「在日历上滑」的动作。
  Future<void> swipePage(WidgetTester tester, double dx) async {
    final Finder target = find.byType(MonthGrid).evaluate().isNotEmpty
        ? find.byType(MonthGrid)
        : find.byType(TimelineBoard);
    await tester.drag(target, Offset(dx, 0));
    await tester.pump();
  }

  group('三视图之间的过渡', () {
    testWidgets('月 → 周 → 日：每次切换都有淡出/进场，不是硬切',
        (WidgetTester tester) async {
      await openCalendar(tester);
      expect(find.byType(MonthGrid), findsOneWidget);
      expect(find.byType(TimelineBoard), findsNothing);

      // 月 → 周：旧内容（月网格）还在淡出，新内容（时间轴）已经进场。
      await tapView(tester, '周视图');
      expect(find.byType(MonthGrid), findsOneWidget,
          reason: '切换中途旧内容必须还在，否则就是硬切');
      expect(find.byType(TimelineBoard), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MonthGrid), findsNothing,
          reason: '过渡结束后旧内容要回收，不能留残影');

      // 周 → 日：两个都是时间轴，所以数数量（2 = 新旧共存）。
      await tapView(tester, '日视图');
      expect(find.byType(TimelineBoard), findsNWidgets(2),
          reason: '周切日同样要有过渡：新旧两块时间轴同时存在');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TimelineBoard), findsOneWidget);
      expect(boardOf(tester).days, hasLength(1), reason: '日视图只有一天');
    });

    testWidgets('日 → 周 → 月：反向切换同样有过渡',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await tapView(tester, '周视图');
      expect(find.byType(TimelineBoard), findsNWidgets(2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(boardOf(tester).days, hasLength(7));

      await tapView(tester, '月视图');
      expect(find.byType(TimelineBoard), findsOneWidget, reason: '旧的时间轴还在淡出');
      expect(find.byType(MonthGrid), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TimelineBoard), findsNothing);
      expect(find.byType(MonthGrid), findsOneWidget);
    });

    testWidgets('切换视图保留当前选中日期，年月与筛选也保持一致',
        (WidgetTester tester) async {
      await openCalendar(tester);

      // 先把选中日挪到 11/19，再在三种视图之间来回切。
      // 点格会顺带弹出「当日安排」面板，先关掉它再切视图——
      // 面板盖着的时候顶部那排视图按钮点不到。
      await tester.tap(
        find.descendant(of: find.byType(MonthGrid), matching: find.text('19')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await switchTo(tester, '周视图');
      expect(
        boardOf(tester).days
            .any((DateTime d) => d.year == 2026 && d.month == 11 && d.day == 19),
        isTrue,
        reason: '周视图必须包含 11/19 那一周',
      );
      expect(boardOf(tester).selectedDay, DateTime(2026, 11, 19));

      await switchTo(tester, '日视图');
      expect(boardOf(tester).days.single, DateTime(2026, 11, 19),
          reason: '切到日视图要落在同一个日子上');

      await switchTo(tester, '月视图');
      expect(monthOf(tester).month, DateTime(2026, 11, 1));
      expect(monthOf(tester).selectedDate, DateTime(2026, 11, 19),
          reason: '回到月视图，选中的仍然是 11/19');
    });
  });

  group('同一视图内翻页的过渡', () {
    testWidgets('月与月之间翻页有过渡', (WidgetTester tester) async {
      await openCalendar(tester);
      expect(find.byType(MonthGrid), findsOneWidget);

      await swipePage(tester, -220);
      expect(find.byType(MonthGrid), findsNWidgets(2),
          reason: '翻月时旧月份还在淡出，新月已经进来');

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MonthGrid), findsOneWidget);
      expect(monthOf(tester).month, DateTime(2026, 12, 1),
          reason: '左滑进入未来一个月');
    });

    testWidgets('周与周之间翻页有过渡', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '周视图');

      await swipePage(tester, -220);
      expect(find.byType(TimelineBoard), findsNWidgets(2));

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TimelineBoard), findsOneWidget);
      expect(boardOf(tester).days.first, DateTime(2026, 11, 23),
          reason: '11/16 那一周的下一周从 11/23 开始');
    });

    testWidgets('日与日之间翻页有过渡', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipePage(tester, -220);
      expect(find.byType(TimelineBoard), findsNWidgets(2));

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(TimelineBoard), findsOneWidget);
      expect(boardOf(tester).days.single, DateTime(2026, 11, 17));
    });
  });

  group('减少动画与连续操作', () {
    testWidgets('开启「减少动画」：切换与翻页都不做过渡，但状态照样变',
        (WidgetTester tester) async {
      await openCalendar(tester, reduceMotion: true);

      // 切视图：一帧之内就换完，不会出现新旧共存。
      await tapView(tester, '周视图');
      expect(find.byType(MonthGrid), findsNothing,
          reason: '减少动画时不该还有 200ms 的淡出');
      expect(find.byType(TimelineBoard), findsOneWidget);

      // 翻周：同样直接到位。
      await swipePage(tester, -220);
      expect(find.byType(TimelineBoard), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(boardOf(tester).days.first, DateTime(2026, 11, 23),
          reason: '不做动画不等于翻页失效');
    });

    testWidgets('快速连续切换视图，日期不漂移',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await tester.tap(
        find.descendant(of: find.byType(MonthGrid), matching: find.text('19')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 每次只给 40ms（动画没走完就点下一个），模拟用户连点。
      for (final String label in <String>['周视图', '日视图', '月视图', '日视图', '周视图']) {
        await tester.tap(find.text(label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pump(const Duration(milliseconds: 400));

      expect(boardOf(tester).days, hasLength(7));
      expect(boardOf(tester).selectedDay, DateTime(2026, 11, 19),
          reason: '连点五次之后仍然停在 11/19，没有被动画帧带跑');
      expect(tester.takeException(), isNull,
          reason: '连点不能因为动画重叠抛异常');
    });

    testWidgets('跨年、跨月与闰年：连滑之后日期仍然正确',
        (WidgetTester tester) async {
      // 2026-12-31（周四）→ 左滑到 2027-01-01。
      AppClock.use(() => DateTime(2026, 12, 31, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');
      expect(boardOf(tester).days.single, DateTime(2026, 12, 31));

      await swipePage(tester, -220);
      await tester.pump(const Duration(milliseconds: 400));
      expect(boardOf(tester).days.single, DateTime(2027, 1, 1),
          reason: '跨年要把年份一起进位');

      // 周视图：12/28 那一周跨年，左滑后星期几不变（差 7 的倍数）。
      await switchTo(tester, '周视图');
      final DateTime before = boardOf(tester).days.first;
      await swipePage(tester, -220);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        boardOf(tester).days.first.difference(before).inDays,
        7,
        reason: '周翻页固定 ±7 天，跨年也不会少一天',
      );

    });

    testWidgets('闰年：2028 年 2 月能选到 2/29', (WidgetTester tester) async {
      // 单独一条用例：同一个测试里再 pumpWidget 会复用 CalendarPage 的
      // State（控件类型与 key 都没变），`_focusedMonth` 不会跟着时钟重置。
      AppClock.use(() => DateTime(2028, 2, 10, 9, 30));
      await openCalendar(tester);
      expect(monthOf(tester).month, DateTime(2028, 2, 1));

      // 2/29 必须在网格里且可选：平年的网格里根本没有这一格。
      await tester.tap(
        find.descendant(of: find.byType(MonthGrid), matching: find.text('29')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(monthOf(tester).selectedDate, DateTime(2028, 2, 29),
          reason: '闰年的 2/29 必须存在且可选');
    });
  });
}
