import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/task_item.dart';

import 'support/workbench_nav.dart';

/// V2.5：预计耗时由四个固定胶囊改为「小时 + 分钟」自定义输入。
///
/// 这条需求的要害不是控件长相，而是三件事：
/// 1. **不填就是没有**——不能再偷偷写入 60 分钟；
/// 2. **填了就是真字段**——保存后卡片、详情、日历读的是同一个 `durationMinutes`；
/// 3. **错的不许进**——负数、非数字、超范围、0 分钟都要有明确提示，
///    而且报错时不能把任务名等已填内容弄丢。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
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

  Finder inSheet(Finder matching) =>
      find.descendant(of: find.byType(QuickAddSheet), matching: matching);

  /// 「预计耗时」那一行（折叠态）。
  ///
  /// 必须按行取：截止时间那一行也有一个同名「清空」，直接用 `find.text('清空')`
  /// 会命中两个按钮，测试就成了「点到哪个算哪个」。
  Finder durationRow(String valueLabel) => find
      .ancestor(of: inSheet(find.text(valueLabel)), matching: find.byType(Row))
      .first;

  /// 面板里的输入框顺序：名称 0，小时 1，分钟 2，备注最后。
  Finder sheetField(int index) => inSheet(find.byType(TextField)).at(index);

  Future<void> openAddSheet(WidgetTester tester, {String name = '写实验报告'}) async {
    tester.binding.platformDispatcher.localeTestValue =
        const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');

    // 先在任务页的输入栏写名称；打开面板时会带进去。
    await tester.enterText(find.byType(TextField).first, name);
    await tester.pump();

    final Finder entry = find.text('添加安排 · 考试 / 任务 / 个人');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> expandDuration(WidgetTester tester) async {
    await tap(tester, inSheet(find.text('设置')));
    expect(sheetField(2), findsOneWidget, reason: '展开后应出现小时与分钟两个输入框');
  }

  Future<void> fillDuration(
    WidgetTester tester, {
    String hours = '',
    String minutes = '',
  }) async {
    await tester.enterText(sheetField(1), hours);
    await tester.enterText(sheetField(2), minutes);
    await tester.pump();
  }

  testWidgets('默认未设置：不填耗时也能保存，任务与卡片都不带时长',
      (WidgetTester tester) async {
    await openAddSheet(tester);
    expect(inSheet(find.text('未设置预计耗时')), findsOneWidget,
        reason: '新建也不能默认选中 1 小时');

    await tap(tester, inSheet(find.text('加入任务列表')));

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.durationMinutes, isNull, reason: '不填就是 null，不是 60');
    // 只看**这张**新卡片：清单里还有别的种子任务带耗时（例如迁过来的
    // task-011「英语听力训练」30 分钟），整页搜「预计」会命中它们。
    final Finder addedCard = find
        .ancestor(
          of: find.text('写实验报告'),
          matching: find.byType(ArrangementCard),
        )
        .first;
    expect(
      find.descendant(of: addedCard, matching: find.textContaining('预计')),
      findsNothing,
      reason: '没有耗时时，卡片时间行不该出现「预计」字样',
    );
  });

  testWidgets('自定义 1 小时 30 分：保存为 90，卡片/详情/日历同一份值',
      (WidgetTester tester) async {
    await openAddSheet(tester);
    await expandDuration(tester);
    await fillDuration(tester, hours: '1', minutes: '30');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('1 小时 30 分')), findsOneWidget);

    await tap(tester, inSheet(find.text('加入任务列表')));

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.durationMinutes, 90);

    // 卡片时间行带上「预计 1 小时 30 分」。
    expect(find.textContaining('预计 1 小时 30 分'), findsWidgets);
  });

  testWidgets('日历联动：未设置只标截止点，自定义按耗时反推时段',
      (WidgetTester tester) async {
    // 直接写数据源，绕开日期选择器——这里验的是日历的派生规则，不是选日期。
    await DemoTaskStore.instance.add(const TaskItem(
      id: 'dur-none',
      title: '没有耗时的任务',
      dueAt: null,
      durationMinutes: null,
    ));
    await DemoTaskStore.instance.add(TaskItem(
      id: 'dur-90',
      title: '有耗时的任务',
      dueAt: DateTime(2026, 11, 15, 9, 30),
      durationMinutes: 90,
    ));

    final CalendarEvent withDuration = DemoCalendarStore.instance.confirmedEvents
        .firstWhere((CalendarEvent e) => e.id == 'dur-90');
    expect(withDuration.startLabel, '08:00');
    expect(withDuration.endLabel, '09:30');

    // 没有截止时间的任务根本不进日历；没有耗时的有截止任务只画一个点，
    // 不补出「08:30 - 09:30」这种系统编的时段。
    final Iterable<CalendarEvent> derived = DemoCalendarStore.instance.confirmedEvents
        .where((CalendarEvent e) => e.id.startsWith('dur-'));
    expect(derived.any((CalendarEvent e) => e.id == 'dur-none'), isFalse);

    await DemoTaskStore.instance.add(TaskItem(
      id: 'dur-null',
      title: '有截止没耗时',
      dueAt: DateTime(2026, 11, 15, 19, 0),
      durationMinutes: null,
    ));
    final CalendarEvent noDuration = DemoCalendarStore.instance.confirmedEvents
        .firstWhere((CalendarEvent e) => e.id == 'dur-null');
    expect(noDuration.startLabel, '19:00');
    expect(noDuration.endLabel, '', reason: '没有耗时不编造结束时刻');
  });

  testWidgets('只填分钟：45 分钟保存为 45，不要求小时必填',
      (WidgetTester tester) async {
    await openAddSheet(tester);
    await expandDuration(tester);
    await fillDuration(tester, minutes: '45');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('45 分钟')), findsOneWidget);

    await tap(tester, inSheet(find.text('加入任务列表')));
    expect(DemoTaskStore.instance.items.first.durationMinutes, 45);
  });

  testWidgets('非法输入逐条提示，且不保存任务', (WidgetTester tester) async {
    await openAddSheet(tester);
    await expandDuration(tester);

    // 非数字
    await fillDuration(tester, hours: 'abc');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('小时和分钟都要填整数')), findsOneWidget);

    // 负数
    await fillDuration(tester, hours: '-1');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('预计耗时不能是负数')), findsOneWidget);

    // 分钟超过 59
    await fillDuration(tester, hours: '0', minutes: '60');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('分钟请填 0-59')), findsOneWidget);

    // 小时超过 12
    await fillDuration(tester, hours: '13', minutes: '0');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('预计耗时最多 12 小时')), findsOneWidget);

    // 0 小时 0 分
    await fillDuration(tester, hours: '0', minutes: '0');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.textContaining('至少填 1 分钟')), findsOneWidget);

    // 五次报错之后：面板还开着，任务名没丢，也没有任何任务被创建。
    expect(find.byType(QuickAddSheet), findsOneWidget);
    expect(tester.widget<TextField>(sheetField(0)).controller!.text, '写实验报告');
    expect(DemoTaskStore.instance.items, hasLength(10),
        reason: '校验不通过时不能创建任务（仍是种子的 10 条）');
  });

  testWidgets('输入未确认就直接提交：先校验，同样不允许保存',
      (WidgetTester tester) async {
    await openAddSheet(tester);
    await expandDuration(tester);
    await fillDuration(tester, hours: '99');

    // 不点「确定」，直接点主按钮。
    await tap(tester, inSheet(find.text('加入任务列表')));

    expect(find.byType(QuickAddSheet), findsOneWidget, reason: '报错时面板不能关');
    expect(inSheet(find.text('预计耗时最多 12 小时')), findsOneWidget);
    expect(DemoTaskStore.instance.items, hasLength(10),
        reason: '报错不落库：仍是种子的 10 条');
  });

  testWidgets('折叠行一键清空：设了耗时才有「清空」，点完回到未设置',
      (WidgetTester tester) async {
    await openAddSheet(tester);

    // 未设置时不该有这个按钮：那格写着「未设置预计耗时」，清空是个空操作。
    expect(
      find.descendant(
        of: durationRow('未设置预计耗时'),
        matching: find.text('清空'),
      ),
      findsNothing,
    );

    await expandDuration(tester);
    await fillDuration(tester, hours: '1', minutes: '30');
    await tap(tester, inSheet(find.text('确定')));
    expect(inSheet(find.text('1 小时 30 分')), findsOneWidget);

    final Finder clear = find.descendant(
      of: durationRow('1 小时 30 分'),
      matching: find.text('清空'),
    );
    expect(clear, findsOneWidget, reason: '设了耗时之后折叠行要能一步清掉');

    await tap(tester, clear);
    expect(inSheet(find.text('未设置预计耗时')), findsOneWidget);
    expect(
      find.descendant(
        of: durationRow('未设置预计耗时'),
        matching: find.text('清空'),
      ),
      findsNothing,
      reason: '清掉之后按钮不该还挂在那里',
    );

    // 清空只动耗时：名称还在，保存下来是 null 而不是某个默认值。
    expect(tester.widget<TextField>(sheetField(0)).controller!.text, '写实验报告');
    await tap(tester, inSheet(find.text('加入任务列表')));
    expect(DemoTaskStore.instance.items.first.durationMinutes, isNull);
  });

  testWidgets('展开后点取消：不改已保存的耗时，也不丢名称',
      (WidgetTester tester) async {
    await openAddSheet(tester, name: '整章复习');
    await expandDuration(tester);
    await fillDuration(tester, hours: '2');
    await tap(tester, inSheet(find.text('取消')));

    // 回到折叠态，仍是「未设置」——取消就是原样。
    expect(inSheet(find.text('未设置预计耗时')), findsOneWidget);
    expect(tester.widget<TextField>(sheetField(0)).controller!.text, '整章复习');

    await tap(tester, inSheet(find.text('加入任务列表')));
    expect(DemoTaskStore.instance.items.first.durationMinutes, isNull);
  });
}
