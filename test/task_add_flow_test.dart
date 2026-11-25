import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/task_card.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/shared/data/arrangement_progress.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// 任务页的「完整添加流程」（第十七轮）。
///
/// 这一轮要解决的问题很具体：任务页原来只有一行「输入名称 → 直接加」，
/// 加完的任务没有截止时间、优先级固定为「中」（V2.5 起不再展示）、
/// 分类跟着筛选走（V2.5 起筛选已删）、备注是系统文案。
/// 用户想设截止时间只能去概览页的 FAB 或者日历页找一个「快速添加」。
///
/// 现在任务页有一个明确的「添加安排 · 考试 / 任务 / 个人」入口，打开的是
/// **同一个** `QuickAddSheet`（需求明确要求复用统一组件），并把输入栏里
/// 已经写好的名字带进去。
///
/// 覆盖的验收点：
/// 1. 只填名称 → 截止时间为空，显示「未设置截止时间」，不算逾期；
/// 2. 日期 + 时间 + 耗时 + 备注 → 保存值与选择一致；
/// 3. 只选日期 → 不补具体时刻，当天零点不误判逾期；
/// 4. 清空截止时间 / 取消创建 / 空名称提交；
/// 5. 从输入栏打开详细设置时名称保留；
/// 6. 创建后清单、详情、日历、今日进度的数据一致；
/// 7. 长文本 + 深色 + 字体放大不溢出。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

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

  Future<void> openTasksTab(WidgetTester tester) async {
    // 应用是中文的，测试也跑中文环境：日期/时间选择器用 24 小时制、
    // 「确定」这类系统文案才和真机一致（默认的 en_US 是 12 小时制 + AM/PM）。
    tester.binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');
  }

  /// 任务页顶部那行「只填名称」的输入框。
  Finder quickAddField() => find
      .descendant(of: find.byType(TasksPage), matching: find.byType(TextField))
      .first;

  /// 在输入栏里写一个名字。
  Future<void> typeName(WidgetTester tester, String name) async {
    await tester.enterText(quickAddField(), name);
    await tester.pump();
  }

  /// 点「添加安排 · 考试 / 任务 / 个人」，打开详细面板。
  Future<void> openDetailed(WidgetTester tester) async {
    final Finder entry = find.text('添加安排 · 考试 / 任务 / 个人');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
  }

  /// 面板内容比 800×600 的测试画布高，点之前先滚到可见（模拟用户的做法）。
  Future<void> tapInSheet(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 面板里的某个文案。
  ///
  /// 必须限定在 [QuickAddSheet] 内：面板背后的任务列表也可能出现同样的文字
  /// （例如任务标题、种子任务的时间行），直接 `find.text` 会同时命中两处，
  /// `tap` 直接抛 Too many elements。
  Finder sheetText(String text) => find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text(text),
      );

  /// 面板里的主按钮。
  Future<void> submitSheet(WidgetTester tester) =>
      tapInSheet(tester, sheetText('加入任务列表'));

  /// 在日期选择器里点某一天并确定。
  Future<void> pickDay(WidgetTester tester, String day) async {
    await tapInSheet(tester, sheetText('不设截止时间'));
    expect(find.byType(DatePickerDialog), findsOneWidget);
    await tester.tap(find.text(day));
    await tester.pumpAndSettle();
    await tapInSheet(tester, find.text('确定'));
    expect(find.byType(DatePickerDialog), findsNothing);
  }

  /// 在时间选择器里输入具体时刻。
  ///
  /// 表盘上点不准 21:30 这种非整点，测试也没法拖——切到文本输入模式，
  /// 直接填时和分，等于用户在键盘上敲。
  Future<void> pickTime(WidgetTester tester, int hour, int minute) async {
    await tapInSheet(tester, sheetText('选时间'));
    expect(find.byType(Dialog), findsWidgets);

    final Finder toggle = find.byIcon(Icons.keyboard_outlined);
    if (toggle.evaluate().isNotEmpty) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
    }
    final Finder fields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(2), reason: '文本输入模式下应当只有小时、分钟两个输入框');

    // 时间选择器是否分上下午取决于本地化：中文/24 小时制直接填 21，
    // 12 小时制要先点 PM 再填 9。写用例时不能假设只有一种。
    final bool twelveHour = MaterialLocalizations.of(
              tester.element(find.byType(Dialog).last),
            ).timeOfDayFormat(alwaysUse24HourFormat: false) ==
        TimeOfDayFormat.h_colon_mm_space_a;
    int typedHour = hour;
    if (twelveHour) {
      final bool pm = hour >= 12;
      typedHour = hour % 12 == 0 ? 12 : hour % 12;
      final Finder period = find.descendant(
        of: find.byType(Dialog),
        matching: find.text(pm ? 'PM' : 'AM'),
      );
      // 中文环境下这两个按钮写作「下午 / 上午」。
      final Finder periodZh = find.descendant(
        of: find.byType(Dialog),
        matching: find.text(pm ? '下午' : '上午'),
      );
      await tester.tap(period.evaluate().isNotEmpty ? period : periodZh);
      await tester.pump();
    }

    // ⚠️ 只 `enterText` 是不够的：时间选择器把「时/分」写进选中值是在
    // `onSubmitted` 里做的（`_handleHourSavedSubmitted`），只改文本不会
    // 提交，点「确定」时表单校验不通过、对话框会原地不动。
    // 所以填完每一格都要走一次键盘动作，模拟用户按「下一项 / 完成」。
    await tester.enterText(fields.at(0), typedHour.toString().padLeft(2, '0'));
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    await tester.enterText(fields.at(1), minute.toString().padLeft(2, '0'));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tapInSheet(tester, find.text('确定'));
    expect(find.byType(Dialog), findsNothing, reason: '点了确定，时间对话框应当关闭');
  }

  testWidgets('任务页有明确的「添加安排」入口，已输入的名称自动带入',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '写高数作业');

    await openDetailed(tester);

    // 标题是「添加安排」而不是「快速添加」：用户点的是哪件事，面板就该叫什么。
    // B4 起三类都能从这里建，标题不再写死「添加任务」。
    expect(find.text('添加安排'), findsOneWidget);
    final TextField field = tester.widget<TextField>(
      find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first,
    );
    expect(field.controller!.text, '写高数作业',
        reason: '输入栏里已经写好的名字必须带进面板，不能让他再敲一遍');
  });

  testWidgets('只填名称直接添加：截止时间为空，显示「未设置截止时间」且不算逾期',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '交高数作业');

    // 按键盘上的「完成」= 快捷路径，不经过面板。
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.title, '交高数作业');
    expect(added.dueAt, isNull, reason: '用户没设截止时间，不许替他编一个');
    expect(added.dueHasTime, isTrue);
    expect(added.dueLabelAt(fixedNow), '未设置截止时间');
    expect(added.isOverdue(fixedNow), isFalse,
        reason: '没有截止时间就谈不上逾期');
    expect(added.status(fixedNow), TaskStatus.pending);

    // 列表上也要这么说，而不是显示成空或「已逾期」。
    expect(find.textContaining('未设置截止时间'), findsWidgets);
  });

  testWidgets('只选日期：保存为「全天」，不补时刻，当天零点不会被误判逾期',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '交实验报告');
    await openDetailed(tester);

    await pickDay(tester, '16');
    // 面板当场就要说清楚「这是全天」，而不是显示 00:00 让人误会。
    expect(find.text('明天（全天）'), findsOneWidget);
    // 也不许把「明天」和任何时刻拼在一起（说明文字里写「不会替你补一个
    // 00:00」是解释，不是它真的补了）。
    expect(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.textContaining(RegExp(r'明天\s*\d{1,2}:\d{2}')),
      ),
      findsNothing,
      reason: '只选日期时不许渲染出具体时刻',
    );

    await submitSheet(tester);

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.dueAt, DateTime(2026, 11, 16));
    expect(added.dueAt!.hour, 0);
    expect(added.dueAt!.minute, 0);
    expect(added.dueHasTime, isFalse, reason: '只到日，不能标成精确到分钟');

    // 文案：不出现时刻，只说哪一天。
    expect(added.dueLabelAt(fixedNow), '明天（全天）');
    expect(added.dueLabelAt(DateTime(2026, 11, 16, 23, 59)), '今天（全天）');

    // 逾期按日期判断：16 日当天任何时刻都不算逾期，17 日 0 点之后才算。
    expect(added.isOverdue(DateTime(2026, 11, 15, 15, 30)), isFalse);
    expect(added.isOverdue(DateTime(2026, 11, 16, 0, 0)), isFalse,
        reason: '当天零点不是逾期起点');
    expect(added.isOverdue(DateTime(2026, 11, 16, 23, 59)), isFalse);
    expect(added.isOverdue(DateTime(2026, 11, 17, 0, 0)), isTrue);
  });

  testWidgets('日期 + 时间 + 耗时 + 备注：保存值与选择一致，列表/详情/日历一致',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '完成电路实验报告');
    await openDetailed(tester);

    await pickDay(tester, '15');
    await pickTime(tester, 21, 30);
    // 限定在面板内：任务列表里 seed 的「英语四级词汇 List 5」也是今天 21:30，
    // 优先级文字删掉之后，那张卡片的时间行与面板胶囊的文本完全相同了。
    expect(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text('今天 21:30'),
      ),
      findsOneWidget,
    );

    // 分类与优先级已从面板移除（V2.5），这里只设耗时与备注。
    // 耗时改成「小时 + 分钟」自定义：先展开，再填 1 小时 30 分。
    await tapInSheet(tester, sheetText('设置'));
    final Finder sheetFields = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetFields.at(1), '1');
    await tester.enterText(sheetFields.at(2), '30');
    await tester.pump();
    await tapInSheet(tester, sheetText('确定'));
    expect(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.textContaining('1 小时 30 分'),
      ),
      findsWidgets,
      reason: '确定后折叠态应显示刚填的耗时',
    );
    await tester.enterText(
      find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .last,
      '带计算器和学生证',
    );
    await tester.pump();

    await submitSheet(tester);

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.title, '完成电路实验报告');
    expect(added.dueAt, DateTime(2026, 11, 15, 21, 30));
    expect(added.dueHasTime, isTrue);
    // 不再要求用户选分类与优先级：保存下来的是内部默认值，界面上看不到。
    expect(added.category, TaskCategory.personal);
    expect(added.durationMinutes, 90);
    expect(added.note, '带计算器和学生证');

    // ① 任务列表：卡片只写「什么时候、要花多久」，不再有优先级。
    // V2.10 起时长单独占一行（和相对时间挤一行会被长标题挤掉），
    // 所以这里分别断言两行都在，而不是拼在一起的旧字符串。
    expect(find.textContaining('截止 今天 21:30'), findsWidgets);
    expect(find.textContaining('预计 1 小时 30 分'), findsWidgets);
    expect(find.textContaining('优先级'), findsNothing,
        reason: '任务列表不应再出现优先级字样');

    // ② 详情页：完整信息，含备注与预计耗时。
    final Finder createdCard = find.text('完成电路实验报告').first;
    await tester.ensureVisible(createdCard);
    await tester.pumpAndSettle();
    await tester.tap(createdCard);
    await tester.pumpAndSettle();
    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('今天 21:30'), findsOneWidget);
    expect(find.text('预计耗时'), findsOneWidget);
    expect(find.text('1 小时 30 分'), findsOneWidget);
    expect(find.text('带计算器和学生证'), findsOneWidget);
    // 分类与优先级标签都从详情页移除。
    expect(find.text('个人计划'), findsNothing);
    expect(find.text('考试复习'), findsNothing);

    // ③ 日历：任务派生事件读的是同一份数据，开始时刻按「截止 - 耗时」反推。
    final List<CalendarEvent> matches = DemoCalendarStore.instance.confirmedEvents
        .where((CalendarEvent e) => e.id == added.id)
        .toList();
    expect(matches, hasLength(1), reason: '有截止时间的任务必须出现在日历上');
    final CalendarEvent event = matches.single;
    expect(event.date, DateTime(2026, 11, 15));
    expect(event.startLabel, '20:00');
    expect(event.endLabel, '21:30');

    // ④ 今日进度：与清单读同一个数据源（中央 ArrangementStore 的正式安排）。
    final Arrangement? stored = ArrangementStore.instance.byId(added.id);
    expect(stored, isNotNull, reason: '新加的任务必须写进统一数据源');
    expect(stored!.arrangementState, ArrangementState.active);
    expect(stored.arrangementTitle, '完成电路实验报告');

    final List<Arrangement> all =
        ArrangementStore.instance.confirmedArrangements;
    final ({int completed, int pending, int overdue}) withIt =
        todayProgress(all, fixedNow);
    final ({int completed, int pending, int overdue}) withoutIt =
        todayProgress(
      all.where((Arrangement a) => a.id != added.id),
      fixedNow,
    );
    expect(
      withIt.pending,
      withoutIt.pending + 1,
      reason: '今晚 20:00 截止的任务属于「今天」，要进今日进度的分母',
    );
  });

  testWidgets('清空截止时间：保存后回到「未设置截止时间」且不算逾期',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '可改期的任务');
    await openDetailed(tester);

    await pickDay(tester, '16');
    expect(find.text('明天（全天）'), findsOneWidget);

    await tapInSheet(tester, sheetText('清空'));
    expect(find.text('不设截止时间'), findsOneWidget);
    expect(find.text('明天（全天）'), findsNothing);

    await submitSheet(tester);

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.dueAt, isNull);
    expect(added.dueHasTime, isTrue, reason: '没有时间就没有「是否精确到分」这回事');
    expect(added.dueLabelAt(fixedNow), '未设置截止时间');
    expect(added.isOverdue(DateTime(2027, 1, 1)), isFalse);
  });

  testWidgets('取消详细设置：不创建任务，输入栏里的名称原样保留',
      (WidgetTester tester) async {
    await openTasksTab(tester);
    await typeName(tester, '想改主意的任务');

    final int before = DemoTaskStore.instance.total;
    await openDetailed(tester);

    // 用户关掉面板（返回键 / 点遮罩 / 下滑，这里用最直接的一次 pop）。
    final BuildContext sheetContext =
        tester.element(find.byType(QuickAddSheet));
    Navigator.of(sheetContext).pop();
    await tester.pumpAndSettle();

    expect(DemoTaskStore.instance.total, before, reason: '没点确认就不该创建');
    expect(find.byType(QuickAddSheet), findsNothing);
    expect(find.textContaining('已添加'), findsNothing);

    // 注意用 skipOffstage: false + 提示语定位：面板关闭时为了点按钮，
    // 列表被 ensureVisible 推上去了一小段，输入框可能正好滚出视口，
    // 默认的查找器会把它当作「不在台上」。这里要断言的是**控制器里还有字**，
    // 与它此刻是否在可视区内无关。
    final Finder addField = find.byWidgetPredicate(
      (Widget w) =>
          w is TextField &&
          w.decoration?.hintText == '输入任务名称，按回车直接添加',
      skipOffstage: false,
    );
    expect(addField, findsOneWidget);
    expect(tester.widget<TextField>(addField).controller!.text, '想改主意的任务',
        reason: '取消后名字要留在输入栏，方便他回到快捷路径');
  });

  testWidgets('空名称提交：给出提示，不创建任务', (WidgetTester tester) async {
    await openTasksTab(tester);
    final int before = DemoTaskStore.instance.total;

    await openDetailed(tester);
    await submitSheet(tester);

    expect(DemoTaskStore.instance.total, before);
    expect(find.byType(QuickAddSheet), findsOneWidget,
        reason: '校验没过就留在面板里，不要静默关掉');
    expect(find.textContaining('先填任务名称'), findsWidgets);
  });

  testWidgets('长名称 + 深色 + 1.35 倍字体：面板与任务卡片都不溢出',
      (WidgetTester tester) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    const String longTitle =
        '完成电路实验报告的第三部分并整理全部数据、图片与误差分析后交给助教检查';
    const MediaQueryData media = MediaQueryData(
      size: Size(360, 640),
      devicePixelRatio: 3.0,
      textScaler: TextScaler.linear(1.35),
    );

    // ① 面板：所有字段都在一屏滚动里，长名字 + 大字号 + 深色不能撑破。
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: MediaQuery(
        data: media,
        child: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(24),
            child: QuickAddSheet(initialTitle: longTitle, title: '添加任务'),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '深色 + 1.35 倍字体下面板溢出');

    // ② 任务卡片：长标题 + 长备注 + 耗时，时间行要能省略而不是撑破。
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: MediaQuery(
        data: media,
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TaskCard(
              task: TaskItem(
                id: 'long-1',
                title: longTitle,
                dueAt: DateTime(2026, 11, 15, 21, 30),
                priority: TaskPriority.high,
                category: TaskCategory.labReport,
                durationMinutes: 90,
                note: '备注也可能很长：三楼实验室的钥匙在值班室，做完记得关电源和空调。',
              ),
              now: fixedNow,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: '深色 + 1.35 倍字体下任务卡片溢出');
  });
}
