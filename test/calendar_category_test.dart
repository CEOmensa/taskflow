import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/core/utils/date_utils.dart';
import 'package:taskflow/design_system/colors.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/day_detail_sheet.dart';
import 'package:taskflow/features/calendar/presentation/widgets/month_grid.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'package:taskflow/features/inbox/mock/inbox_mock_data.dart';

/// **类型体系收口 + 日历数据口径**（V2.7 B6）。
///
/// 这一组守的是 B6 最容易被「看起来还行」蒙过去的两类问题：
/// 1. **第四类还活着**——某个角落里还留着一支「学习计划」的分支，
///    界面上不显示，但数据里、筛选里、颜色映射里都还在；
/// 2. **两个数据源**——日历自己算一份事件，和清单/概览对不上。
///
/// 类型取色现在只有一处（`MonthGrid.dotColorOf`），标签色调只有一处
/// （`arrangementTypeTone`）——只要有人另写一份，这里就会红。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  Future<void> openCalendar(WidgetTester tester) async {
    // 视口拉高：日历页从上到下是「月份栏 → 类型筛选 → 月网格 → 列表」，
    // 默认 800×600 里列表整个落在首屏之外，ListView 懒加载不会建它。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: CalendarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 月视图里的小圆点（5×5 的圆）。
  List<Color> monthDots(WidgetTester tester) {
    final Iterable<Container> containers = tester.widgetList<Container>(
      find.descendant(
        of: find.byType(MonthGrid),
        matching: find.byType(Container),
      ),
    );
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

  group('类型体系', () {
    test('只有三类，顺序固定为 考试 → 任务 → 个人安排', () async {
      expect(
        ArrangementType.values.map((ArrangementType t) => t.label).toList(),
        <String>['考试', '任务', '个人安排'],
      );
      // 第四类不许以任何名字回来。
      expect(
        ArrangementType.values.map((ArrangementType t) => t.name).toList(),
        isNot(contains('study')),
      );
    });

    test('三类在演示数据里都出现，且没有第四种', () async {
      final List<CalendarEvent> events = DemoCalendarStore.instance.boardEvents;
      expect(events, isNotEmpty);
      for (final ArrangementType type in ArrangementType.values) {
        expect(
          events.any((CalendarEvent e) => e.type == type),
          isTrue,
          reason: '演示数据里没有「${type.label}」，筛选胶囊上的这一项就无从验证',
        );
      }
    });

    test('历史「学习计划」种子已按内容迁移成任务，未确认的仍是建议', () async {
      final ArrangementStore store = ArrangementStore.instance;

      // 原来那三条紫色块：复习、听力训练、错题复盘——都是「要做完的事」。
      for (final String id in <String>['task-010', 'task-011', 'task-012']) {
        final Arrangement? a = store.byId(id);
        expect(a, isNotNull, reason: '迁移后的记录 $id 应当还在');
        expect(
          a!.arrangementType,
          ArrangementType.task,
          reason: '$id 应当迁移成任务，而不是留在第四类',
        );
      }

      // 其中两条原本是「AI 建议、待确认」，迁移后建议状态要保住。
      expect(store.byId('task-010')!.isAiSuggested, isTrue);
      expect(store.byId('task-012')!.isAiSuggested, isTrue);
      expect(
        store.byId('task-011')!.isAiSuggested,
        isFalse,
        reason: '这条原来就是确认过的，迁移后不该突然变成建议',
      );
    });

    test('全应用不再有「学习计划」这类文案', () async {
      final List<String> forbidden = <String>['学习计划', '课程任务', '个人计划'];
      // 模型层：类型名里没有。
      for (final ArrangementType type in ArrangementType.values) {
        for (final String word in forbidden) {
          expect(type.label.contains(word), isFalse);
        }
      }
      // 任务分类里「个人计划」保留（那是任务标签，不是安排类型），
      // 但「课程任务」已经删了。
      expect(
        TaskCategory.values.map((TaskCategory c) => c.label).toList(),
        contains('个人计划'),
      );
      expect(
        TaskCategory.values.map((TaskCategory c) => c.label).toList(),
        isNot(contains('课程任务')),
      );
    });

    test('收集箱转安排：课程调整按「任务」预选，不凭空猜成考试', () async {
      final InboxMessage message = InboxMockData.items(fixedNow)
          .firstWhere((InboxMessage m) => m.detail.contains('课程调整'));
      expect(
        ConvertToArrangementSheet.guessType(message),
        ArrangementType.task,
      );
    });

    test('收集箱转安排：写了「考试」的消息预选为考试', () async {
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
  });

  group('数据口径', () {
    test('正式事件来自 confirmedArrangements，建议来自 aiSuggestions', () async {
      final ArrangementStore store = ArrangementStore.instance;
      final DemoCalendarStore calendar = DemoCalendarStore.instance;

      final Set<String> formalIds = calendar.confirmedEvents
          .map((CalendarEvent e) => e.id)
          .toSet();
      // 正式区里每条都能在 confirmedArrangements 找到，反之亦然（都有时间）。
      expect(
        formalIds,
        store.confirmedArrangements
            .where((Arrangement a) => a.dueAt != null)
            .map((Arrangement a) => a.id)
            .toSet(),
        reason: '日历正式区不能自己再筛一遍，否则两个口径迟早分叉',
      );

      final Set<String> suggestionIds = calendar.aiSuggestionEvents
          .map((CalendarEvent e) => e.id)
          .toSet();
      expect(
        suggestionIds,
        store.aiSuggestions
            .where((Arrangement a) => a.dueAt != null)
            .map((Arrangement a) => a.id)
            .toSet(),
      );

      // 两边不许有交集：一条要么是正式安排，要么是建议。
      expect(formalIds.intersection(suggestionIds), isEmpty);
    });

    test('未确认 AI 建议不进正式区，也不进类型筛选的计数', () async {
      final DemoCalendarStore calendar = DemoCalendarStore.instance;
      final List<String> suggested = calendar.aiSuggestionEvents
          .map((CalendarEvent e) => e.id)
          .toList();
      expect(suggested, isNotEmpty, reason: '种子里必须有建议，否则这条是空转');

      for (final String id in suggested) {
        expect(
          calendar.confirmedEvents.any((CalendarEvent e) => e.id == id),
          isFalse,
          reason: '「$id」还是建议，不该出现在正式区',
        );
      }
      // 计数只算正式：建议条数加进去会让胶囊上的数字比列表多。
      final int confirmedTotal = calendar.confirmedEvents.length;
      final int countedTotal = ArrangementType.values
          .map(calendar.countOf)
          .fold<int>(0, (int sum, int n) => sum + n);
      expect(countedTotal, confirmedTotal, reason: '三类计数之和应当等于正式事件总数（建议不计入）');
    });

    test('确认建议后，它立刻进入正式区（三处共用同一个 id）', () async {
      final DemoCalendarStore calendar = DemoCalendarStore.instance;
      final ArrangementStore store = ArrangementStore.instance;
      final String id = calendar.aiSuggestionEvents.first.id;

      expect(await store.confirmSuggestion(id), isTrue);

      expect(
        calendar.confirmedEvents.any((CalendarEvent e) => e.id == id),
        isTrue,
      );
      expect(
        calendar.aiSuggestionEvents.any((CalendarEvent e) => e.id == id),
        isFalse,
      );
      expect(
        store.confirmedArrangements.any((Arrangement a) => a.id == id),
        isTrue,
      );
    });

    test('任务改了，日历跟着变（同一份数据，不是各算各的）', () async {
      final int before = DemoCalendarStore.instance.onDay(today).length;

      await DemoTaskStore.instance.add(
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
        after.any(
          (CalendarEvent e) =>
              e.id == 'sync-1' && e.type == ArrangementType.task,
        ),
        isTrue,
        reason: '新任务没有变成日历事件，说明两边还是两套数据',
      );
    });

    test('任务删了，日历跟着消失', () async {
      await DemoTaskStore.instance.add(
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
            .any((CalendarEvent e) => e.id == 'sync-2'),
        isTrue,
      );

      await DemoTaskStore.instance.removeById('sync-2');

      expect(
        DemoCalendarStore.instance
            .onDay(today)
            .any((CalendarEvent e) => e.id == 'sync-2'),
        isFalse,
        reason: '任务删了、日历还留着，就是「删不干净」',
      );
    });

    test('任务勾完成后，日历上的那一条也标记为完成', () async {
      final String id = DemoTaskStore.instance.items
          .firstWhere((TaskItem t) => t.dueAt != null)
          .id;
      await DemoTaskStore.instance.toggle(id);

      final CalendarEvent event = DemoCalendarStore.instance.confirmedEvents
          .firstWhere((CalendarEvent e) => e.id == id);
      expect(event.isCompleted, isTrue, reason: '任务已完成，日历上还画成未完成，两边状态对不上');
    });

    test('没有截止时间的任务不进日历', () async {
      final int before = DemoCalendarStore.instance.boardEvents.length;
      await DemoTaskStore.instance.add(
        const TaskItem(
          id: 'no-due',
          title: '没定时间的任务',
          priority: TaskPriority.low,
          category: TaskCategory.personal,
        ),
      );
      expect(
        DemoCalendarStore.instance.boardEvents.length,
        before,
        reason: '日历是按时间排的视图，没有时间的任务放进来只会占位误导',
      );
    });
  });

  group('日历界面', () {
    testWidgets('类型筛选只有三格，且都带条数', (WidgetTester tester) async {
      await openCalendar(tester);

      // 胶囊上的文字是「考试 4」这种组合，不能精确匹配文字。
      final Iterable<AppFilterChip> chips = tester.widgetList<AppFilterChip>(
        find.byType(AppFilterChip),
      );
      final Set<String> labels = chips
          .map((AppFilterChip c) => c.label)
          .toSet();
      expect(labels, <String>{
        '考试',
        '任务',
        '个人安排',
      }, reason: 'B6 只允许三类：多一格就是第四类又回来了');
      expect(chips.every((AppFilterChip c) => c.count != null), isTrue);
      // 旧的遗留文案不许再出现。
      expect(find.text('学习计划'), findsNothing);
      expect(find.text('课程'), findsNothing);
      expect(find.text('个人日程'), findsNothing);
    });

    testWidgets('不展示顶部说明，保留分类筛选', (WidgetTester tester) async {
      await openCalendar(tester);
      expect(find.textContaining('考试、任务、个人安排'), findsNothing);
      expect(find.textContaining('学习计划'), findsNothing);
    });

    testWidgets('月视图圆点只用三种语义色，紫（旧第四类）不再出现', (WidgetTester tester) async {
      await openCalendar(tester);

      final List<Color> dots = monthDots(tester);
      expect(dots, isNotEmpty, reason: '演示数据里有事件，月视图应该画出了圆点');

      // 选中日的点会被换成白色，比对时排除掉。
      final Set<Color> visible = dots
          .where((Color c) => c != AppColors.onPrimary)
          .toSet();
      expect(
        visible.difference(<Color>{
          AppColors.examInkLight,
          AppColors.brandInkLight,
          AppColors.personalInkLight,
        }),
        isEmpty,
        reason: '月视图出现了三类以外的圆点颜色',
      );
      // B6 起紫色这组常量本身已经删了（连 `AppColors.studyInkLight` 都不存在），
      // 所以这里只能正面断言「日历上只用三类色」，由上面那条 difference 兜住。
      // 琥珀留给「逾期/警告」：任务改蓝之后它不该再出现在日历上。
      expect(visible.contains(AppColors.warningInkLight), isFalse);
    });

    testWidgets('列表卡片只写三类标签，和圆点同色', (WidgetTester tester) async {
      await openCalendar(tester);

      expect(
        find.byType(ArrangementCard),
        findsWidgets,
        reason: '今天有安排，列表里应该有卡片',
      );

      final Set<String> typeLabels = <String>{};
      for (final Element element in find.byType(ArrangementCard).evaluate()) {
        final ArrangementCard card = element.widget as ArrangementCard;
        final ArrangementType? type = card.arrangement.arrangementType;
        if (type == null) {
          continue;
        }
        typeLabels.add(type.label);
      }
      expect(typeLabels.isNotEmpty, isTrue);
      expect(
        typeLabels.every(<String>{'考试', '任务', '个人安排'}.contains),
        isTrue,
        reason: '卡片上出现了三类以外的标签',
      );
    });

    testWidgets('点日期弹出当日详情面板，而不是只换列表', (WidgetTester tester) async {
      await openCalendar(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(MonthGrid),
          matching: find.text('${today.day}'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(DayDetailSheet), findsOneWidget);
      // 面板标题写的是日期，由 AppBottomSheet 渲染（不在 DayDetailSheet 子树里）。
      // V2.10 起卡片左侧也带日期（月列表里到处都是「11月16日」），
      // 所以断言必须限定在面板外壳内，而不是全屏只许有一个。
      expect(
        find.descendant(
          of: find.byType(AppBottomSheet),
          matching: find.text('${today.month}月${today.day}日'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('没有安排的日期：空状态文案不提课程', (WidgetTester tester) async {
      await openCalendar(tester);

      // 演示事件分布在 -2 ~ +5 天（11/14 ~ 11/21），22 号是空的。
      final Finder emptyDay = find.descendant(
        of: find.byType(MonthGrid),
        matching: find.text('22'),
      );
      expect(emptyDay, findsOneWidget);
      await tester.tap(emptyDay);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('这一天还没有安排'), findsWidgets);
      expect(find.textContaining('课程'), findsNothing);
      expect(find.textContaining('学习计划'), findsNothing);
    });

    testWidgets('工作台默认清单，不再有独立概览页与旧统计卡', (WidgetTester tester) async {
      await tester.pumpWidget(const TaskFlowApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('今日进度'), findsOneWidget);
      expect(find.text('近期安排'), findsNothing);
      expect(find.text('今日日程'), findsNothing);
      expect(find.text('今日课程'), findsNothing);
      expect(find.text('今日概览'), findsNothing);
    });
  });
}
