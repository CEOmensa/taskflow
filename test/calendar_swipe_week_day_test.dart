import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/month_grid.dart';
import 'package:taskflow/features/calendar/presentation/widgets/time_grid.dart';
import 'package:taskflow/features/calendar/presentation/widgets/timeline_board.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/arrangement_detail_page.dart';
import 'package:taskflow/navigation/app_navigation.dart';

/// V2.6：周视图 / 日视图的左右滑动切换。
///
/// 与月视图（`calendar_swipe_month_test`）共用同一套判定：
/// 位移 ≥ 56dp **或** 速度 ≥ 300dp/s。三个视图的方向、阈值、取消规则
/// 都一样，用户不用分别学。
///
/// 口径差异只有「一页是多少」：
/// - 月视图：`_changeMonth`，保留日号，目标月没有该日就取月末；
/// - 周视图：±7 天，星期几天然保持（同星期几差 7 的倍数）；
/// - 日视图：±1 天。
///
/// 断言为什么读 [TimelineBoard] / [MonthGrid] 的属性而不找文字：
/// 标题在页面顶部，一旦滚动就被回收；`days` 与 `selectedDay` 是页面
/// **当前状态**，不依赖「此刻滚到哪儿」。
void main() {
  setUp(() {
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  /// 打开日历页。
  ///
  /// [height] 默认 2400：时间轴本身高 1008dp，周视图上方还有星期头与全天条，
  /// 默认 600dp 视口里时间块的纵向中心落在屏幕外，`tap` 会打空并给出警告。
  Future<void> openCalendar(WidgetTester tester, {double height = 2400}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(1000, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        // 点时间块会 push 到统一的安排详情页；没有路由表会抛
        // 「Could not find a generator for route」。
        onGenerateRoute: AppNavigation.onGenerateRoute,
        home: const Scaffold(body: CalendarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> switchTo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  TimelineBoard boardOf(WidgetTester tester) =>
      tester.widget<TimelineBoard>(find.byType(TimelineBoard));

  /// 日视图：看板只有一天，「当前日期」就是它。
  DateTime dayOf(WidgetTester tester) => boardOf(tester).days.single;

  /// 周视图：看板有 7 天，选中日单独记在 `selectedDay` 上。
  DateTime selectedOf(WidgetTester tester) => boardOf(tester).selectedDay!;

  /// 在看板上横向滑一次。
  ///
  /// 手指起点就是看板中心——那里通常正好压着一个时间块，顺带验证
  /// 「在时间块上普通左右滑也能翻页」：块只挂了点按与长按，横向拖动
  /// 在长按成立前就被判负，手势自然落到页面这层。
  Future<void> swipe(
    WidgetTester tester,
    double dx, {
    Finder? on,
  }) async {
    final Finder target = on ?? find.byType(TimelineBoard);
    await tester.drag(target, Offset(dx, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> swipeLeft(WidgetTester tester, {Finder? on}) =>
      swipe(tester, -220, on: on);

  Future<void> swipeRight(WidgetTester tester, {Finder? on}) =>
      swipe(tester, 220, on: on);

  /// 周视图里点某个日期数字（星期头那一排）。
  Future<void> selectDayInWeekHeader(WidgetTester tester, int day) async {
    await tester.tap(
      find.descendant(
        of: find.byType(TimelineBoard),
        matching: find.text('$day'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  group('周视图', () {
    testWidgets('左滑下一周、右滑上一周，星期几保持不变',
        (WidgetTester tester) async {
      // 2026-11-16 是周一，所在周为 11/16 - 11/22。
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '周视图');

      expect(boardOf(tester).days.first, DateTime(2026, 11, 16));
      expect(boardOf(tester).days.last, DateTime(2026, 11, 22));
      expect(selectedOf(tester), DateTime(2026, 11, 16));

      // 先选中周三（18 号），验证换周后仍是周三。
      await selectDayInWeekHeader(tester, 18);
      expect(selectedOf(tester), DateTime(2026, 11, 18),
          reason: '周三 18 号');

      await swipeLeft(tester);
      expect(selectedOf(tester), DateTime(2026, 11, 25),
          reason: '下一周的周三：+7 天');
      expect(selectedOf(tester).weekday, DateTime.wednesday,
          reason: '换周不能把星期几换掉');
      expect(boardOf(tester).days.first, DateTime(2026, 11, 23));

      await swipeRight(tester);
      expect(selectedOf(tester), DateTime(2026, 11, 18));
      expect(boardOf(tester).days.first, DateTime(2026, 11, 16));
    });

    testWidgets('跨月：11 月最后一周滑到 12 月第一周',
        (WidgetTester tester) async {
      // 2026-11-30 是周一，所以这一周跨到 12 月。
      AppClock.use(() => DateTime(2026, 11, 30, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '周视图');

      expect(boardOf(tester).days.first, DateTime(2026, 11, 30));
      expect(boardOf(tester).days.last, DateTime(2026, 12, 6),
          reason: '一周可以横跨两个月');

      await swipeLeft(tester);
      expect(selectedOf(tester), DateTime(2026, 12, 7));
      expect(boardOf(tester).days.first, DateTime(2026, 12, 7));
      expect(boardOf(tester).days.last, DateTime(2026, 12, 13));
    });

    testWidgets('跨年：12 月最后一周滑到次年 1 月',
        (WidgetTester tester) async {
      // 2026-12-30 是周三。
      AppClock.use(() => DateTime(2026, 12, 30, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '周视图');
      expect(selectedOf(tester), DateTime(2026, 12, 30));

      await swipeLeft(tester);
      expect(selectedOf(tester), DateTime(2027, 1, 6));
      expect(selectedOf(tester).weekday, DateTime.wednesday,
          reason: '跨年也要保住星期几');

      await swipeRight(tester);
      expect(selectedOf(tester), DateTime(2026, 12, 30));
    });
  });

  group('日视图', () {
    testWidgets('左滑下一天、右滑上一天', (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(dayOf(tester), DateTime(2026, 11, 16));

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2026, 11, 17));

      await swipeRight(tester);
      expect(dayOf(tester), DateTime(2026, 11, 16));

      await swipeRight(tester);
      expect(dayOf(tester), DateTime(2026, 11, 15),
          reason: '反向也要能走到前一天');
    });

    testWidgets('顶部写明当天日期，换日之后跟着变',
        (WidgetTester tester) async {
      // 日视图没有周视图那种 7 列表头，页面顶部只有「2026年11月」，
      // 滑到别的日子之后用户看不出这是哪天——所以时间轴上方单独给一行。
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(find.text('11月16日 周一'), findsOneWidget);

      await swipeLeft(tester);
      expect(find.text('11月17日 周二'), findsOneWidget);
      expect(find.text('11月16日 周一'), findsNothing,
          reason: '日期头必须跟着看板一起换，不能停在旧日期');
    });

    testWidgets('跨月：11 月 30 日左滑到 12 月 1 日',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 30, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2026, 12, 1));
    });

    testWidgets('跨年：12 月 31 日左滑到次年 1 月 1 日',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 12, 31, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2027, 1, 1));
    });

    testWidgets('闰年：2 月 28 日左滑到 2 月 29 日（2028 是闰年）',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2028, 2, 28, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2028, 2, 29),
          reason: '闰年 2 月有 29 天，不能跳到 3 月 1 日');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2028, 3, 1));

      await swipeRight(tester);
      await swipeRight(tester);
      expect(dayOf(tester), DateTime(2028, 2, 28));
    });

    testWidgets('平年：2027 年 2 月 28 日左滑直接到 3 月 1 日',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2027, 2, 28, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2027, 3, 1),
          reason: '2027 不是闰年，没有 2 月 29 日');
    });
  });

  group('三个视图共用同一个选中日期', () {
    testWidgets('月 → 周 → 日 来回切，日期不跳回今天',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);

      // 月视图点 20 号（会顺带弹出当日面板，先关掉）。
      await tester.tap(
        find.descendant(of: find.byType(MonthGrid), matching: find.text('20')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await switchTo(tester, '周视图');
      expect(selectedOf(tester), DateTime(2026, 11, 20),
          reason: '从月视图带过来的选中日不能变成今天');

      await switchTo(tester, '日视图');
      expect(dayOf(tester), DateTime(2026, 11, 20));

      await switchTo(tester, '月视图');
      expect(
        tester.widget<MonthGrid>(find.byType(MonthGrid)).selectedDate,
        DateTime(2026, 11, 20),
      );
      expect(
        tester.widget<MonthGrid>(find.byType(MonthGrid)).month,
        DateTime(2026, 11),
      );
    });

    testWidgets('在日视图滑到 12 月，切回月视图网格要跟着到 12 月',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 30, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipeLeft(tester);
      expect(dayOf(tester), DateTime(2026, 12, 1));

      await switchTo(tester, '月视图');
      final MonthGrid grid = tester.widget<MonthGrid>(find.byType(MonthGrid));
      expect(grid.month, DateTime(2026, 12),
          reason: '不跟着选中日走的话，网格还停在 11 月，选中日根本不在屏上');
      expect(grid.selectedDate, DateTime(2026, 12, 1));
    });

    testWidgets('在周视图跨月后切回月视图，月份同样跟随',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 12, 30, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '周视图');
      await swipeLeft(tester);
      expect(selectedOf(tester), DateTime(2027, 1, 6));

      await switchTo(tester, '月视图');
      expect(
        tester.widget<MonthGrid>(find.byType(MonthGrid)).month,
        DateTime(2027, 1),
      );
    });
  });

  group('不该触发切换的操作', () {
    testWidgets('纵向滚动不换日', (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      // 矮视口：内容比屏幕高，竖向拖动才真的产生滚动。
      await openCalendar(tester, height: 900);
      await switchTo(tester, '日视图');

      ScrollableState page() => tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
      expect(page().position.pixels, 0);

      await tester.drag(find.byType(TimelineBoard), const Offset(0, -160));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(page().position.pixels, greaterThan(0),
          reason: '竖着滑就该滚页面');
      expect(dayOf(tester), DateTime(2026, 11, 16),
          reason: '滚动不是翻页');
    });

    testWidgets('点时间块打开详情，不换日', (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = find
          .ancestor(
            of: find.descendant(
              of: find.byType(TimeBlock),
              matching: find.text('高等数学第 3 章随堂测验'),
            ),
            matching: find.byType(TimeBlock),
          )
          .first;
      await tester.tap(block);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // B6：三类安排点下去都进统一的详情页（AI 建议才走只读面板）。
      expect(find.byType(ArrangementDetailPage), findsOneWidget);

      // 「看详情不该把日期也换了」要等关掉详情页再验：详情页盖在上面时
      // 日历的时间轴已经不在当前路由里，读 `TimelineBoard` 会 No element。
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(dayOf(tester), DateTime(2026, 11, 16),
          reason: '看详情不该把日期也换了');
    });

    testWidgets('长按拖动时间块后，日期没有被一起改掉',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = find
          .ancestor(
            of: find.descendant(
              of: find.byType(TimeBlock),
              matching: find.text('高等数学第 3 章随堂测验'),
            ),
            matching: find.byType(TimeBlock),
          )
          .first;

      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(block));
      await tester.pump(const Duration(milliseconds: 650));
      // 长按已成立：向左甩 220dp，哪怕超过翻页阈值也不该翻——竞技场
      // 已经判给长按识别器，页面这层压根收不到后续移动。
      // 56dp = 1 小时，但 09:00 会撞上 10:00 的 task-005（冲突要先问），
      // 所以这里挪 3 小时到 11:00——本用例验的是「拖不被翻页吃掉」，
      // 不想顺带把冲突弹框也考进来。
      await gesture.moveBy(const Offset(-220, 168));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(dayOf(tester), DateTime(2026, 11, 16),
          reason: '拖动中途不能顺带翻页');
      expect(
        DemoCalendarStore.instance.eventById('exam-001')!.startLabel,
        '11:00',
        reason: '这一下应当被当成「向下拖 3 小时」，而不是被翻页吃掉',
      );
    });

    testWidgets('位移不够且没甩起来：不动', (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await swipe(tester, 30);
      expect(dayOf(tester), DateTime(2026, 11, 16),
          reason: '30dp 低于 56dp 阈值，且拖得慢，算误触');
    });

    testWidgets('位移不够但甩得快：认账（速度阈值）',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 5×8dp / 40ms ≈ 1000px/s，高于 300px/s。手写 TestGesture 而不用
      // `tester.fling`：fling 把短距离拆成很多帧，速度被摊薄，测不出甩动。
      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(find.byType(TimelineBoard)));
      for (int i = 1; i <= 5; i++) {
        await gesture.moveBy(
          const Offset(-8, 0),
          timeStamp: Duration(milliseconds: 8 * i),
        );
      }
      await gesture.up(timeStamp: const Duration(milliseconds: 40));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(dayOf(tester), DateTime(2026, 11, 17));
    });
  });

  group('连续操作的一致性', () {
    testWidgets('连续左滑 3 次，日期与看板同步且不累计出错',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      for (int i = 0; i < 3; i++) {
        await swipeLeft(tester);
      }
      expect(dayOf(tester), DateTime(2026, 11, 19));
      expect(boardOf(tester).days.length, 1,
          reason: '日视图永远只看一天');

      // 连续反方向滑回来，应当精确回到起点。
      for (int i = 0; i < 3; i++) {
        await swipeRight(tester);
      }
      expect(dayOf(tester), DateTime(2026, 11, 16),
          reason: '来回滑同样次数必须回到原点，不能漂');
    });

    testWidgets('周视图连续左滑两次，周起点与选中日同步推进',
        (WidgetTester tester) async {
      AppClock.use(() => DateTime(2026, 11, 16, 9, 30));
      await openCalendar(tester);
      await switchTo(tester, '周视图');

      await swipeLeft(tester);
      await swipeLeft(tester);

      expect(selectedOf(tester), DateTime(2026, 11, 30));
      expect(boardOf(tester).days.first, DateTime(2026, 11, 30));
      expect(boardOf(tester).days.length, 7);
    });
  });
}
