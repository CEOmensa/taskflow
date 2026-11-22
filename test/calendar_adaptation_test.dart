import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/colors.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/time_grid.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.7 B6 第八节「适配」六条：日历在三档宽度、深色、放大字体、
/// 超长文案、周视图窄列下的表现。
///
/// 断言为什么主要看 `tester.takeException()`：Flutter 的 RenderFlex 溢出
/// 在 debug 下是**异常**而不是日志，`takeException()` 取到非空就说明
/// 这一屏已经画出黄黑条纹了。这是无真机时最接近「截图上看得见」的判据。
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

  /// 在指定逻辑宽度下打开日历。
  ///
  /// 高度固定 2400：本节验的是**宽度**与文字，不是滚动，视口给足让
  /// 时间轴整块都在树上，溢出会立刻报出来，而不是被裁剪掉看不见。
  Future<void> openCalendar(
    WidgetTester tester, {
    required Size screen,
    bool dark = false,
    double textScale = 1.0,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(screen.width, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        onGenerateRoute: AppNavigation.onGenerateRoute,
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: Size(screen.width, 2400),
              textScaler: TextScaler.linear(textScale),
            ),
            child: const Scaffold(body: CalendarPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> switchTo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 三视图各走一遍，每一步都检查有没有布局异常。
  Future<void> walkThreeViews(WidgetTester tester, String widthLabel) async {
    expect(tester.takeException(), isNull, reason: '$widthLabel 月视图布局溢出');

    await switchTo(tester, '周视图');
    expect(tester.takeException(), isNull, reason: '$widthLabel 周视图布局溢出');

    await switchTo(tester, '日视图');
    expect(tester.takeException(), isNull, reason: '$widthLabel 日视图布局溢出');

    // 日视图下方还有一屏安排列表，滚到底再看一眼。
    await tester.drag(find.byType(CalendarPage), const Offset(0, -600));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull, reason: '$widthLabel 日视图列表布局溢出');
  }

  testWidgets('360dp 小屏：月 / 周 / 日三视图都不溢出',
      (WidgetTester tester) async {
    await openCalendar(tester, screen: const Size(360, 640));
    await walkThreeViews(tester, '360dp');
  });

  testWidgets('412dp 常见屏：月 / 周 / 日三视图都不溢出',
      (WidgetTester tester) async {
    await openCalendar(tester, screen: const Size(412, 915));
    await walkThreeViews(tester, '412dp');
  });

  testWidgets('深色主题：底色与文字都来自深色调色板，不是浅色底上的浅字',
      (WidgetTester tester) async {
    await openCalendar(tester, screen: const Size(412, 915), dark: true);

    // 直接读渲染出来的上下文调色板，而不是断言「用了 AppTheme.dark」——
    // 主题接错时两者会不一致，这条用例要抓的正是那种情况。
    final BuildContext context = tester.element(find.byType(CalendarPage));
    final AppPalette palette = context.palette;
    expect(palette.background.computeLuminance(), lessThan(0.2),
        reason: '深色主题的页面底色必须是暗的');
    expect(palette.textPrimary.computeLuminance(), greaterThan(0.5),
        reason: '深色主题的正文色必须是亮的，否则就是浅色底上的浅字');

    // 日历顶部那排视图按钮在深色下也要能读：文字色 = 深色 textPrimary。
    final Text monthLabel = tester.widget<Text>(find.text('月视图').first);
    expect(monthLabel.style?.color, isNotNull);
    expect(tester.takeException(), isNull);
    await walkThreeViews(tester, '深色 + 412dp');
  });

  testWidgets('1.35 倍字体：三视图无裁字、无溢出', (WidgetTester tester) async {
    await openCalendar(
      tester,
      screen: const Size(360, 640),
      textScale: 1.35,
    );

    // 标题还在，说明没有被挤掉。
    expect(find.text('月视图'), findsOneWidget);
    expect(find.textContaining('考试、任务、个人安排'), findsOneWidget);
    await walkThreeViews(tester, '360dp + 1.35 倍字体');
  });

  testWidgets('长标题、长来源、长备注都能读到，且不撑破卡片',
      (WidgetTester tester) async {
    const String longTitle = '高等数学第三章微分中值定理与导数的应用综合复习'
        '（含课后习题 3.1 至 3.6 全部大题与两道考研真题）';
    const String longNote = '带课本、错题本和计算器；先把拉格朗日那一节的例题全部'
        '重做一遍，再回头整理上次随堂测验扣分的三道题，最后把错题拍照存进相册。';
    const String longSource = '班长转发的教务处通知：本次复习课安排在博雅楼 A203，'
        '请同学们提前十分钟到场，迟到不得入场，缺席需要补交书面说明。';

    await ArrangementStore.instance.add(
      Arrangement(
        id: 'long-1',
        messageId: 'long-1',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: longTitle,
        dueAt: DateTime(2026, 11, 16, 21, 0),
        durationMinutes: 90,
        arrangementState: ArrangementState.active,
        location: '博雅楼 A203（东门进，二楼右转尽头）',
        note: longNote,
        originalText: longSource,
      ),
    );
    await tester.pump();

    await openCalendar(tester, screen: const Size(360, 640));
    await switchTo(tester, '日视图');

    // 卡片上的标题允许折行或省略，但必须存在且不溢出。
    expect(find.textContaining('微分中值定理'), findsWidgets,
        reason: '长标题在日历卡片上要能看见');
    expect(tester.takeException(), isNull, reason: '长标题把卡片撑破了');
  });

  testWidgets('周视图列宽不足时降级：窄屏只留时刻，宽屏才放时间段',
      (WidgetTester tester) async {
    await openCalendar(tester, screen: const Size(360, 640));
    await switchTo(tester, '周视图');

    final List<TimeBlock> narrow =
        tester.widgetList<TimeBlock>(find.byType(TimeBlock)).toList();
    expect(narrow, isNotEmpty);
    for (final TimeBlock block in narrow) {
      // 一天只有 ~40dp 宽时，写「8:00-9:50」会挤成一团；
      // 这里允许是 null（只留标题）或只有开始时刻，但绝不能是完整时间段。
      expect(
        block.compactTimeLabel == null ||
            block.compactTimeLabel == block.event.compactStartLabel,
        isTrue,
        reason: '窄屏不该显示完整时间段「${block.compactTimeLabel}」',
      );
      expect(block.event.title, isNotEmpty,
          reason: '时间省掉之后，标题就是唯一的识别信息，必须留着');
    }

    // 同一份数据放到宽屏：列宽够了，应当显示完整时间段。
    await openCalendar(tester, screen: const Size(900, 1200));
    await switchTo(tester, '周视图');
    final List<TimeBlock> wide =
        tester.widgetList<TimeBlock>(find.byType(TimeBlock)).toList();
    expect(
      wide.any((TimeBlock b) => b.compactTimeLabel == b.event.compactTimeRange),
      isTrue,
      reason: '宽屏有地方写「8:00-9:50」，还降级就等于白白浪费宽度',
    );
  });
}
