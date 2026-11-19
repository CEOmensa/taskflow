import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/core/utils/date_utils.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/day_detail_sheet.dart';
import 'package:taskflow/features/calendar/presentation/widgets/month_grid.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';

/// V2.5：日历月视图左右滑动切月（真机反馈第 3 条）。
///
/// 切月不另写日期逻辑，全部复用 `_changeMonth`：
/// - 保留选中日号；
/// - 目标月没有该日就取月末（1/31 → 2/28）；
/// - 闰年靠 `DateTime(year, month + 1, 0)` 天然正确（2/29 → 3/29）；
/// - 跨年正确（12 月 → 次年 1 月）。
///
/// 同时守住两个「不该发生」：点日期不能顺带翻月，纵向滚动也不能。
///
/// 断言为什么读 [MonthGrid] 的属性而不找文字：月份标题在列表顶部，
/// 一旦滚动就会被懒加载回收；下方「X月X日 的安排」标题在 600dp 默认视口里
/// 根本没进视口。直接读组件拿到的 `month` / `selectedDate` 才是页面**当前
/// 状态**，不依赖「用户此刻滚到哪儿了」。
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
  /// [height] 默认拉高到 2200，让「月份栏 → 类型筛选 → 月网格 → 当日列表」
  /// 一屏全在；纵向滚动那条用例故意用矮视口，否则内容不溢出、拖了也没滚动，
  /// 用例就成了「拖了等于没拖」的假绿。
  Future<void> openCalendar(WidgetTester tester, {double height = 2200}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(1000, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 单独 pump 日历页时补一层 Material/Scaffold：InkResponse 找不到 Material 会报红。
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: CalendarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(MonthGrid), findsOneWidget);
  }

  MonthGrid gridOf(WidgetTester tester) =>
      tester.widget<MonthGrid>(find.byType(MonthGrid));

  String monthOf(WidgetTester tester) =>
      AppDateUtils.monthLabel(gridOf(tester).month);

  DateTime selectedOf(WidgetTester tester) => gridOf(tester).selectedDate;

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.drag(find.byType(MonthGrid), Offset(dx, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> swipeLeft(WidgetTester tester) => swipe(tester, -220);
  Future<void> swipeRight(WidgetTester tester) => swipe(tester, 220);

  testWidgets('左滑下月、右滑上月，选中的日号保留',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await openCalendar(tester);
    expect(monthOf(tester), '2026年11月');
    expect(selectedOf(tester), DateTime(2026, 11, 15));

    await swipeLeft(tester);
    expect(monthOf(tester), '2026年12月');
    expect(selectedOf(tester), DateTime(2026, 12, 15),
        reason: '切月保留日号 15');

    await swipeRight(tester);
    expect(monthOf(tester), '2026年11月');
    expect(selectedOf(tester), DateTime(2026, 11, 15));
  });

  testWidgets('跨年：12 月左滑到次年 1 月', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 12, 15, 9, 30));
    await openCalendar(tester);

    await swipeLeft(tester);
    expect(monthOf(tester), '2027年1月');
    expect(selectedOf(tester), DateTime(2027, 1, 15));

    await swipeRight(tester);
    expect(monthOf(tester), '2026年12月');
    expect(selectedOf(tester), DateTime(2026, 12, 15));
  });

  testWidgets('月末：1 月 31 日切到 2 月，选中 2 月最后一天',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 1, 31, 9, 30));
    await openCalendar(tester);
    expect(selectedOf(tester), DateTime(2026, 1, 31));

    await swipeLeft(tester);
    expect(monthOf(tester), '2026年2月');
    expect(
      selectedOf(tester),
      DateTime(2026, 2, 28),
      reason: '2026 年 2 月只有 28 天，31 号要落到月末而不是溢出到 3 月',
    );
  });

  testWidgets('闰年：2 月 29 日切到 3 月，仍选中 29 日',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2028, 2, 29, 9, 30));
    await openCalendar(tester);
    expect(monthOf(tester), '2028年2月');

    await swipeLeft(tester);
    expect(monthOf(tester), '2028年3月');
    expect(
      selectedOf(tester),
      DateTime(2028, 3, 29),
      reason: '闰年 2/29 是合法日期，切到 3 月应保留 29',
    );

    // 反向：3 月切回 2 月，落到 2/29（闰年月末）。
    await swipeRight(tester);
    expect(monthOf(tester), '2028年2月');
    expect(selectedOf(tester), DateTime(2028, 2, 29));
  });

  testWidgets('点日期不会误切月份，且弹出当日面板',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await openCalendar(tester);

    await tester.tap(
      find.descendant(of: find.byType(MonthGrid), matching: find.text('20')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // 点格的原本职责没被水平手势抢走：面板照旧弹出，月份纹丝不动。
    expect(find.byType(DayDetailSheet), findsOneWidget);
    expect(monthOf(tester), '2026年11月');
    expect(selectedOf(tester), DateTime(2026, 11, 20));

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DayDetailSheet), findsNothing);
    expect(selectedOf(tester), DateTime(2026, 11, 20));
  });

  testWidgets('纵向滚动不会切月', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    // 矮视口：内容比屏幕高，纵向拖动才真的产生滚动。
    await openCalendar(tester, height: 900);

    await tester.drag(find.byType(MonthGrid), const Offset(0, -220));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(monthOf(tester), '2026年11月',
        reason: '竖直拖动归外层列表，不该触发翻月');
    expect(selectedOf(tester), DateTime(2026, 11, 15));
  });

  testWidgets('位移不够但甩得快，同样认账（速度阈值）',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await openCalendar(tester);

    // 只移动 40dp（低于 56dp 的位移阈值），但要甩得够快：
    // 40dp / 40ms ≈ 1000px/s，高于 300px/s 的速度阈值。
    // 手动接管指针而不用 `tester.fling`：fling 会把这段短距离拆成很多帧，
    // 速度估计被摊薄，测出来是「甩了但没甩起来」，与真机手感对不上。
    final TestGesture gesture =
        await tester.startGesture(tester.getCenter(find.byType(MonthGrid)));
    for (int i = 1; i <= 5; i++) {
      await gesture.moveBy(
        const Offset(-8, 0),
        timeStamp: Duration(milliseconds: 8 * i),
      );
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 40));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(monthOf(tester), '2026年12月');
    expect(selectedOf(tester), DateTime(2026, 12, 15));
  });
}
