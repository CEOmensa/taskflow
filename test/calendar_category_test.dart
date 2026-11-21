import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/core/utils/date_utils.dart';
import 'package:taskflow/design_system/colors.dart';
import 'package:taskflow/design_system/components/event_card.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/day_detail_sheet.dart';
import 'package:taskflow/features/calendar/presentation/widgets/month_grid.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'package:taskflow/features/inbox/mock/inbox_mock_data.dart';

/// 四类事件（考试 / 任务 / 个人安排 / 学习计划）的**取色与口径一致性**。
///
/// 这一组用例守的是验收清单里最容易被漏掉的两类问题：
/// 1. **同一类型在不同控件上颜色不同**（月视图圆点蓝、事件卡标签黄）；
/// 2. **任务改了日历不变**（P0：任务与日历数据统一）。
///
/// 颜色断言之所以能成立，是因为四类取色都收口在 `MonthGrid.dotColorOf`，
/// 事件卡、时间块、图例都从那一个函数拿色——只要有人另写一份，这里就会红。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  Future<void> openCalendar(WidgetTester tester) async {
    // 视口拉高：日历页从上到下是「月份栏 → 类型筛选 → 月网格 → 事件列表」，
    // 默认 800×600 里事件列表整个落在首屏之外，ListView 懒加载不会建它，
    // 于是 `find.byType(EventCard)` 拿到 0 个——不是没渲染，是还没滚到。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // AppShell 在真实运行时由外层 Scaffold 提供 Material，
    // 单独 pump 日历页时得自己补一层，否则 InkWell 找不到 Material。
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: CalendarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 月视图里的小圆点：容器是 5×5 的圆。
  /// 选中日的圆点会被换成白色（onBrand），所以这里把白色也收进来，
  /// 由调用方决定是否排除。
  List<Color> monthDots(WidgetTester tester) {
    final Iterable<Container> containers =
        tester.widgetList<Container>(find.descendant(
      of: find.byType(MonthGrid),
      matching: find.byType(Container),
    ));
    final List<Color> colors = <Color>[];
    for (final Container c in containers) {
      final BoxConstraints? constraints = c.constraints;
      if (constraints == null ||
          constraints.maxWidth != 5 ||
          constraints.maxHeight != 5) {
        continue;
      }
      final Decoration? decoration = c.decoration;
      if (decoration is BoxDecoration && decoration.color != null) {
        colors.add(decoration.color!);
      }
    }
    return colors;
  }

  final DateTime today = AppDateUtils.dateOnly(fixedNow);

  group('模型与演示数据', () {
    test('事件类型是四类，顺序与策划案一致', () {
      expect(
        EventType.values.map((EventType t) => t.label).toList(),
        <String>['考试', '任务', '个人安排', '学习计划'],
      );
    });

    test('四类事件在演示数据里都出现，且没有第五种', () {
      final List<CalendarEvent> events = DemoCalendarStore.instance.events;
      expect(events, isNotEmpty);
      for (final EventType type in EventType.values) {
        expect(
          events.any((CalendarEvent e) => e.type == type),
          isTrue,
          reason: '演示数据里没有「${type.label}」，图例上的这一项就无从验证',
        );
      }
    });

    test('任务分类里没有「课程任务」，个人计划保留', () {
      final List<String> labels =
          TaskCategory.values.map((TaskCategory c) => c.label).toList();
      expect(labels, isNot(contains('课程任务')));
      expect(labels, contains('个人计划'), reason: '个人事务仍要能记，不能一刀砍掉');
      expect(labels.length, 4);
    });

    test('收集箱转安排：课程调整按「任务」预选，不凭空猜成考试', () {
      // V2.7 B3：转清单面板按消息里的说法预选类型，只认「考试」这一类词。
      final InboxMessage message = InboxMockData.items(fixedNow).firstWhere(
        (InboxMessage m) => m.detail.contains('课程调整'),
      );
      expect(
        ConvertToArrangementSheet.guessType(message),
        ArrangementType.task,
      );
    });

    test('收集箱转安排：写了「考试」的消息预选为考试', () {
      final InboxMessage message = InboxMessage(
        id: 'msg-exam',
        summary: '高数期末考试安排',
        detail: '高数期末考试定在 12 月 20 日上午，考场另行通知。',
        receivedAt: fixedNow,
        status: MessageStatus.review,
      );
      expect(
        ConvertToArrangementSheet.guessType(message),
        ArrangementType.exam,
      );
    });

    test('首页与日历读同一份数据（不是各算各的）', () {
      final DateTime today = AppDateUtils.dateOnly(fixedNow);
      final List<Arrangement> todayArrangements = ArrangementStore.instance
          .confirmedArrangements
          .where((Arrangement a) =>
              a.dueAt != null && AppDateUtils.isSameDay(a.dueAt!, today))
          .toList();
      expect(todayArrangements, isNotEmpty, reason: '演示数据里今天应当有安排');

      final List<CalendarEvent> todayEvents =
          DemoCalendarStore.instance.onDay(today);
      // 今天的每条正式安排都必须能在日历今天的事件里找到：
      // 任务派生事件 id 形如 task-<安排id>，独立事件直接用安排 id。
      for (final Arrangement a in todayArrangements) {
        final bool found = todayEvents.any((CalendarEvent e) =>
            e.id == a.id || e.id == 'task-${a.id}' || e.sourceTaskId == a.id);
        expect(found, isTrue,
            reason: '「${a.displayTitle}」在概览里出现，日历今天就必须也有它');
      }
      // 今天至少有考试 1、学习计划 1、任务若干，不写死具体数字：
      // 种子数据以后会调，写死会让这条用例变成「改数据就要改测试」。
      expect(
        todayEvents.map((CalendarEvent e) => e.type).toSet().length,
        greaterThanOrEqualTo(2),
        reason: '今天应当有至少两类事件，否则「多类型共存」根本没被测到',
      );
    });
  });

  group('任务与日历数据统一（P0）', () {
    test('任务页新增任务 → 日历立刻多一条', () {
      final int before = DemoCalendarStore.instance.onDay(today).length;

      DemoTaskStore.instance.add(
        TaskItem(
          id: 'sync-1',
          title: '临时加的任务',
          dueAt: today.add(const Duration(hours: 15)),
          priority: TaskPriority.medium,
          category: TaskCategory.homework,
        ),
      );

      final List<CalendarEvent> after = DemoCalendarStore.instance.onDay(today);
      expect(after.length, before + 1);
      expect(
        after.any((CalendarEvent e) =>
            e.sourceTaskId == 'sync-1' && e.type == EventType.task),
        isTrue,
        reason: '新任务没有变成日历事件，说明两边还是两套数据',
      );
    });

    test('任务页删除任务 → 日历跟着消失', () {
      DemoTaskStore.instance.add(
        TaskItem(
          id: 'sync-2',
          title: '待删除的任务',
          dueAt: today.add(const Duration(hours: 16)),
          priority: TaskPriority.low,
          category: TaskCategory.personal,
        ),
      );
      expect(
        DemoCalendarStore.instance
            .onDay(today)
            .any((CalendarEvent e) => e.sourceTaskId == 'sync-2'),
        isTrue,
      );

      DemoTaskStore.instance.removeById('sync-2');

      expect(
        DemoCalendarStore.instance
            .onDay(today)
            .any((CalendarEvent e) => e.sourceTaskId == 'sync-2'),
        isFalse,
        reason: '任务删了、日历还留着，就是「删不干净」',
      );
    });

    test('任务勾完成后，日历上的那一条也标记为完成', () {
      final String id = DemoTaskStore.instance.items
          .firstWhere((TaskItem t) => t.dueAt != null)
          .id;
      DemoTaskStore.instance.toggle(id);

      final CalendarEvent event = DemoCalendarStore.instance.events.firstWhere(
        (CalendarEvent e) => e.sourceTaskId == id,
      );
      expect(event.isCompleted, isTrue,
          reason: '任务已完成，日历上还画成未完成，两边状态对不上');
    });

    test('没有截止时间的任务不进日历', () {
      final int before = DemoCalendarStore.instance.events.length;
      DemoTaskStore.instance.add(
        const TaskItem(
          id: 'no-due',
          title: '没定时间的任务',
          priority: TaskPriority.low,
          category: TaskCategory.personal,
        ),
      );
      expect(DemoCalendarStore.instance.events.length, before,
          reason: '日历是按时间排的视图，没有时间的任务放进来只会占位误导');
    });
  });

  group('日历界面', () {
    testWidgets('类型筛选（兼图例）四项都在，且带条数',
        (WidgetTester tester) async {
      await openCalendar(tester);

      // 胶囊上的文字是「考试 4」这种「标签 + 条数」的组合，不能用精确匹配。
      final Iterable<AppFilterChip> chips =
          tester.widgetList<AppFilterChip>(find.byType(AppFilterChip));
      final Set<String> labels =
          chips.map((AppFilterChip c) => c.label).toSet();
      for (final EventType type in EventType.values) {
        expect(labels, contains(type.label),
            reason: '类型筛选里缺少「${type.label}」');
      }
      // 每一项都带条数，用户不点进去也知道这类有几条
      expect(chips.every((AppFilterChip c) => c.count != null), isTrue);
      // 旧的两类分类不许再出现在界面上
      expect(find.text('课程'), findsNothing);
      expect(find.text('个人日程'), findsNothing);
    });

    testWidgets('副标题写清四类，不再只说考试与任务',
        (WidgetTester tester) async {
      await openCalendar(tester);
      expect(
        find.textContaining('考试、任务、个人安排、学习计划'),
        findsOneWidget,
      );
    });

    testWidgets('月视图圆点只用四类语义色，不混入别的颜色',
        (WidgetTester tester) async {
      await openCalendar(tester);

      final List<Color> dots = monthDots(tester);
      expect(dots, isNotEmpty, reason: '演示数据里有事件，月视图应该画出了圆点');

      // 选中日的点会被换成白色，比对时排除掉
      final Set<Color> visible =
          dots.where((Color c) => c != AppColors.onPrimary).toSet();
      expect(
        visible.difference(<Color>{
          AppColors.examInkLight,
          AppColors.brandInkLight,
          AppColors.personalInkLight,
          AppColors.studyInkLight,
        }),
        isEmpty,
        reason: '月视图出现了四类语义色以外的圆点颜色',
      );
      // 琥珀留给「逾期/警告」：任务改蓝之后它不该再出现在日历上
      expect(visible.contains(AppColors.warningInkLight), isFalse,
          reason: '琥珀是「逾期/警告」的语义色，日历圆点不该占用它');
    });

    testWidgets('事件卡片的类型标签与月视图圆点同色',
        (WidgetTester tester) async {
      await openCalendar(tester);

      expect(find.byType(EventCard), findsWidgets,
          reason: '今天有安排，列表里应该有事件卡');

      // 每张卡片左侧色条的颜色必须等于该类型的圆点色，
      // 这就是「图例/圆点/卡片三处同色」的可执行版本。
      final AppPalette palette = AppTheme.light.extension<AppPalette>()!;
      for (final Element element in find.byType(EventCard).evaluate()) {
        final EventCard card = element.widget as EventCard;
        final Color expected = MonthGrid.dotColorOf(card.event.type, palette);
        final Iterable<Container> bars = tester.widgetList<Container>(
          find.descendant(
            of: find.byWidget(card),
            matching: find.byType(Container),
          ),
        );
        final bool matched = bars.any((Container c) {
          final Decoration? d = c.decoration;
          return d is BoxDecoration && d.color == expected;
        });
        expect(matched, isTrue,
            reason: '「${card.event.title}」的色条没用到 ${card.event.type.label} 的定义色');
      }
    });

    testWidgets('点日期弹出当日详情面板，而不是只换列表',
        (WidgetTester tester) async {
      await openCalendar(tester);

      await tester.tap(find.descendant(
        of: find.byType(MonthGrid),
        matching: find.text('${today.day}'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 面板能弹出来（标题是「11月16日」），而不是只把下面的列表换掉
      expect(find.byType(DayDetailSheet), findsOneWidget);
      expect(find.text('${today.month}月${today.day}日'), findsOneWidget);
    });

    testWidgets('事件详情按类型标注（今天第一条是考试）',
        (WidgetTester tester) async {
      await openCalendar(tester);

      await tester.tap(find.byType(EventCard).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 面板副标题是「11月16日 周一 · 考试」，今天第一条是随堂测验（08:00）
      expect(find.textContaining('· 考试'), findsOneWidget);
      expect(find.text('时间'), findsOneWidget);
      expect(find.text('地点'), findsOneWidget);
    });

    testWidgets('没有安排的日期：空状态文案不提课程',
        (WidgetTester tester) async {
      await openCalendar(tester);

      // 演示事件分布在 -2 ~ +5 天（11/14 ~ 11/21），22 号是空的。
      // （20 号不空：校医院体检排在 +4 天。）
      final Finder emptyDay = find.descendant(
        of: find.byType(MonthGrid),
        matching: find.text('22'),
      );
      expect(emptyDay, findsOneWidget);
      await tester.tap(emptyDay);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 空态出现在弹出的当日面板里；点面板外的区域关掉之后，
      // 页面列表同样给出空态。
      expect(find.text('这一天还没有安排'), findsWidgets);
      expect(find.textContaining('课程'), findsNothing);
    });

    testWidgets('概览只剩「近期安排」一个入口，不再有「今日日程 / 今日课程」这类统计卡',
        (WidgetTester tester) async {
      await tester.pumpWidget(const TaskFlowApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // B5 删掉了「今日概览」四宫格（今日待办 / 已完成 / 今日日程 / 最近考试），
      // 安排统一进「近期安排」。课程从来不是分类，这里一并守住。
      expect(find.text('近期安排'), findsOneWidget);
      expect(find.text('今日日程'), findsNothing);
      expect(find.text('今日课程'), findsNothing);
      expect(find.text('今日概览'), findsNothing);
    });
  });
}
