import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// V2.7 B4：清单页真正把三类安排摆在同一张单子上。
///
/// B3 验收留下的两条硬要求，这里逐条变成断言：
/// 1. 清单要展示**三类**：考试、任务、个人安排；
/// 2. 三类的**标签 / 完成 / 详情 / 编辑 / 删除 / 来源与原文**都要能用。
///
/// 另外守一条边界：B4 期间不许让考试与个人安排走 `TaskItem` 那条旧投影，
/// 所以这里断言的是 `ArrangementStore` 里的记录与卡片上的类型标签，
/// **不借 `DemoTaskStore.items` 做中间核对**——那条路本来就只能看见任务。
/// 全局唯一数据源的简写。
///
/// 必须写在顶层：`main()` 里不能声明 getter，写在函数体内会被当成名为
/// `get` 的局部变量，于是所有 `store.xxx` 都报 undefined_method。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  /// 打开清单页。视口拉高，减少为了看一张卡片来回滚动。
  Future<void> openTasks(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 卡片本体（靠标题定位到 [ArrangementCard]）。
  Finder cardOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ArrangementCard));

  /// 卡片里的类型标签。
  Finder typeTagOf(String title, String label) => find.descendant(
        of: cardOf(title),
        matching: find.text(label),
      );

  /// 勾选圆环（卡片里唯一的 InkResponse，48dp 触控区）。
  Finder circleOf(String title) => find
      .descendant(of: cardOf(title), matching: find.byType(InkResponse))
      .first;

  /// 把某条安排滚进视口。
  Future<void> reveal(WidgetTester tester, String title) async {
    if (find.text(title).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text(title),
        400,
        scrollable: pageScrollableOf(TasksPage),
      );
    }
    await tester.ensureVisible(find.text(title));
    await tester.pumpAndSettle();
  }

  /// 让提示条与勾选/收起计时器走完，避免测试结束时留下 pending timer。
  Future<void> flush(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  /// 让 SnackBar、路由动画都落定。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 面板里的文字（面板背后也可能有同名文字，必须限定）。
  Finder sheetText(String text) => find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text(text),
      );

  /// 面板内容比画布高，点之前先滚到可见。
  Future<void> tapInSheet(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('清单页同屏展示三类安排，每张卡片都带类型标签',
      (WidgetTester tester) async {
    // 三类各建一条，时间都落在今天下午：会排进「今天」分组，不用翻很远。
    await store.createArrangement(
      type: ArrangementType.exam,
      title: '期中考试·电磁场',
      dueAt: DateTime(2026, 11, 16, 15),
      durationMinutes: 120,
    );
    await store.createArrangement(
      type: ArrangementType.task,
      title: '交大学物理实验报告',
      dueAt: DateTime(2026, 11, 16, 16),
      durationMinutes: 45,
    );
    await store.createArrangement(
      type: ArrangementType.personal,
      title: '去取快递·三号柜',
      dueAt: DateTime(2026, 11, 16, 17),
    );

    await openTasks(tester);

    // 数据层：三类都在同一份清单里（不是三张各看各的单子）。
    expect(
      store.arrangements.map((Arrangement a) => a.arrangementType).toSet(),
      containsAll(ArrangementType.values),
      reason: 'B4 起清单的数据源必须同时含考试、任务、个人安排',
    );

    // UI 层：三张卡片都在，且各自带着自己的类型标签。
    for (final (String title, String label) in <(String, String)>[
      ('期中考试·电磁场', '考试'),
      ('交大学物理实验报告', '任务'),
      ('去取快递·三号柜', '个人安排'),
    ]) {
      await reveal(tester, title);
      expect(cardOf(title), findsOneWidget, reason: '清单里必须有「$title」这张卡');
      expect(
        typeTagOf(title, label),
        findsOneWidget,
        reason: '「$title」的卡片上必须标着「$label」，否则三类混在一起分不清',
      );
      // 三类都是「待完成」，不是「已逾期」。
      expect(
        find.descendant(of: cardOf(title), matching: find.text('待完成')),
        findsOneWidget,
      );
    }

    // 时间文案按类型分开说：任务写「截止」，考试与个人安排只说时刻。
    expect(
      find.descendant(
        of: cardOf('交大学物理实验报告'),
        matching: find.textContaining('截止 今天 16:00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cardOf('期中考试·电磁场'),
        matching: find.textContaining('今天 15:00'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cardOf('期中考试·电磁场'),
        matching: find.textContaining('截止'),
      ),
      findsNothing,
      reason: '考试没有「晚交」这回事，不能写「截止」',
    );

    // 计数说的是三类合起来的正式安排条数，不是「只有任务」。
    final int expected = store.confirmedArrangements.length;
    expect(find.textContaining('共 $expected 项'), findsWidgets);
  });

  testWidgets('三类都能在清单里直接勾完成', (WidgetTester tester) async {
    final Arrangement exam = await store.createArrangement(
      type: ArrangementType.exam,
      title: '单元测验·信号与系统',
      dueAt: DateTime(2026, 11, 16, 15),
    );
    final Arrangement task = await store.createArrangement(
      type: ArrangementType.task,
      title: '写概率论作业',
      dueAt: DateTime(2026, 11, 16, 16),
    );
    final Arrangement personal = await store.createArrangement(
      type: ArrangementType.personal,
      title: '班会·选课说明',
      dueAt: DateTime(2026, 11, 16, 17),
    );

    await openTasks(tester);

    for (final (Arrangement item, String title) in <(Arrangement, String)>[
      (exam, '单元测验·信号与系统'),
      (task, '写概率论作业'),
      (personal, '班会·选课说明'),
    ]) {
      await reveal(tester, title);
      await tester.tap(circleOf(title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        store.byId(item.id)!.isCompleted,
        isTrue,
        reason: '${item.arrangementType!.label}也必须能在清单上勾完成',
      );
      expect(
        store.byId(item.id)!.arrangementType,
        item.arrangementType,
        reason: '勾完成不许顺手改掉类型',
      );
      // 勾选后原位已经显示「已完成」，不用等它跳到分组里才看见。
      expect(
        find.descendant(of: cardOf(title), matching: find.text('已完成')),
        findsOneWidget,
      );

      await flush(tester);
      await tester.pumpAndSettle();
    }

    // 三条都落进「已完成」分组。
    expect(find.textContaining('已完成 · '), findsWidgets);
  });

  testWidgets('点考试卡片进的是统一安排详情：类型标签 + 「时间」而不是「截止时间」',
      (WidgetTester tester) async {
    final Arrangement exam = await store.createArrangement(
      type: ArrangementType.exam,
      title: '期末考试·数字电路',
      dueAt: DateTime(2026, 11, 16, 15),
      durationMinutes: 120,
      note: '带学生证和计算器',
    );

    await openTasks(tester);
    await reveal(tester, '期末考试·数字电路');
    await tester.tap(find.text('期末考试·数字电路'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget,
        reason: '三类共用一个详情页，不叫「任务详情」');
    // 类型标签：考试
    expect(find.text('考试'), findsOneWidget);
    expect(find.text('待完成'), findsOneWidget);
    // 字段名按类型走：考试是「时间」，不是「截止时间」。
    expect(find.text('时间'), findsOneWidget);
    expect(find.text('截止时间'), findsNothing,
        reason: '考试的字段名写成「截止时间」会让用户以为要卡点交东西');
    expect(find.text('今天 15:00'), findsOneWidget);
    expect(find.text('2 小时'), findsOneWidget);
    expect(find.text('带学生证和计算器'), findsOneWidget);
    // 手动安排没有来源：这两块整块不出现，也不写「来源未知」。
    expect(find.text('来源信息'), findsNothing);
    expect(find.text('原消息'), findsNothing);

    // 操作三类共用。
    expect(find.text('标记为已完成'), findsOneWidget);
    expect(find.text('编辑安排'), findsOneWidget);
    expect(find.text('删除安排'), findsOneWidget);

    expect(store.byId(exam.id)!.arrangementType, ArrangementType.exam);
  });

  testWidgets('从消息转来的考试：详情里能看到来源与原消息',
      (WidgetTester tester) async {
    final Arrangement message = store.pendingMessages.first;
    final String originalText = message.originalText.trim();
    final Arrangement? converted = await store.convert(
      message.messageId!,
      type: ArrangementType.exam,
      title: '转成考试的消息安排',
      dueAt: DateTime(2026, 11, 16, 15),
    );
    expect(converted, isNotNull);

    await openTasks(tester);
    await reveal(tester, '转成考试的消息安排');
    expect(typeTagOf('转成考试的消息安排', '考试'), findsOneWidget);

    await tester.tap(find.text('转成考试的消息安排'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    // 来源块与原消息块都在：消息派生的安排与消息是同一条记录。
    expect(find.text('来源信息'), findsOneWidget);
    expect(find.text('原消息'), findsOneWidget);
    expect(
      find.textContaining(originalText.isEmpty ? '　' : originalText),
      findsWidgets,
      reason: '原文必须原样出现，不做删改',
    );
    expect(find.textContaining('接收时间：'), findsOneWidget);
  });

  testWidgets('编辑安排：三类都能改，且允许把任务改成考试',
      (WidgetTester tester) async {
    final Arrangement task = await store.createArrangement(
      type: ArrangementType.task,
      title: '原来以为是作业',
      dueAt: DateTime(2026, 11, 16, 15),
    );

    await openTasks(tester);
    await reveal(tester, '原来以为是作业');
    await tester.tap(find.text('原来以为是作业'));
    await tester.pumpAndSettle();

    await tapInSheet(tester, find.text('编辑安排'));
    expect(find.byType(QuickAddSheet), findsOneWidget);
    // 编辑态的主按钮是「保存修改」而不是「加入任务列表」——比标题更能说明
    // 这不是新建流程，避免用户以为点错了会多出一条。
    expect(sheetText('保存修改'), findsOneWidget);

    // 编辑时类型三选一必须在：否则「其实是考试」这种改法根本做不到。
    expect(sheetText('类型'), findsOneWidget);
    expect(sheetText('考试'), findsOneWidget);
    expect(sheetText('任务'), findsOneWidget);
    expect(sheetText('个人安排'), findsOneWidget);

    // 名称原样带进来。
    final TextField titleField = tester.widget<TextField>(
      find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first,
    );
    expect(titleField.controller!.text, '原来以为是作业');

    await tapInSheet(tester, sheetText('考试'));
    // 换类型后标签随之变化，面板当场就要说清楚它会被当成考试。
    expect(sheetText('类型：考试'), findsOneWidget);
    expect(sheetText('时间'), findsOneWidget, reason: '考试不再叫「截止」');

    await tapInSheet(tester, sheetText('保存修改'));

    final Arrangement updated = store.byId(task.id)!;
    expect(updated.arrangementType, ArrangementType.exam);
    expect(updated.id, task.id, reason: '编辑是改这一条，不是删了重建');
    // B6：旧「日历类型」字段随第四类一起删除，类型只有一个来源，
    // 不存在「清单写考试、日历还按旧样式画」这种分叉了。
    expect(updated.arrangementTitle, '原来以为是作业');

    await flush(tester);
  });

  testWidgets('删除考试安排：确认后从清单消失，撤销回来还是考试',
      (WidgetTester tester) async {
    final Arrangement exam = await store.createArrangement(
      type: ArrangementType.exam,
      title: '待删的考试安排',
      dueAt: DateTime(2026, 11, 16, 15),
    );

    await openTasks(tester);
    await reveal(tester, '待删的考试安排');
    await tester.tap(find.text('待删的考试安排'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('删除安排'));
    await tester.pumpAndSettle();
    expect(find.text('删除安排？'), findsOneWidget);
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();

    // V2.11：手动安排也进回收站，详情页随之退回清单。
    expect(store.byId(exam.id)!.isRecycled, isTrue);
    expect(store.byId(exam.id)!.recycleSource, RecycleSource.checklist);
    expect(find.text('安排详情'), findsNothing);
    expect(find.text('待删的考试安排'), findsNothing);
    expect(find.textContaining('已移入回收站'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await settle(tester);

    final Arrangement back = store.byId(exam.id)!;
    expect(back.isActive, isTrue);
    expect(back.arrangementType, ArrangementType.exam,
        reason: '撤销不能把考试还原成任务');
    expect(back.dueAt, DateTime(2026, 11, 16, 15));
    await reveal(tester, '待删的考试安排');
    expect(typeTagOf('待删的考试安排', '考试'), findsOneWidget);

    await flush(tester);
  });

  testWidgets('清单左滑删除个人安排：确认文案说「安排」而不是「任务」',
      (WidgetTester tester) async {
    await store.createArrangement(
      type: ArrangementType.personal,
      title: '待滑走的个人安排',
      dueAt: DateTime(2026, 11, 16, 15),
    );

    await openTasks(tester);
    await reveal(tester, '待滑走的个人安排');

    await tester.drag(cardOf('待滑走的个人安排'), const Offset(-500, 0));
    await tester.pumpAndSettle();

    expect(find.text('删除这条安排？'), findsOneWidget);
    expect(
      find.textContaining('移入回收站'),
      findsOneWidget,
      reason: '三类都在清单里，文案不能再说「任务列表」',
    );
  });

  testWidgets('未确认的 AI 建议不进清单，计数也不把它算进去',
      (WidgetTester tester) async {
    // 种子数据自带 AI 建议；没有就自己造一条，保证这条用例不是空转。
    if (store.aiSuggestions.isEmpty) {
      // B6 起没有 addEvent 这条中间层：建议就是一条带 isAiSuggested 的普通安排。
      await store.add(
        Arrangement(
          id: 'ai-test-1',
          messageState: MessageState.processed,
          arrangementType: ArrangementType.task,
          arrangementTitle: 'AI 建议的自习时段',
          dueAt: DateTime(2026, 11, 16, 20),
          durationMinutes: 60,
          arrangementState: ArrangementState.active,
          isAiSuggested: true,
        ),
      );
    }
    final List<Arrangement> aiItems = store.aiSuggestions;
    expect(aiItems, isNotEmpty, reason: '这条用例需要至少一条未确认的 AI 建议');

    // 清单口径是 `confirmedArrangements`（active 且未确认建议已排除）。
    final int expected = store.confirmedArrangements.length;
    expect(expected, lessThan(store.arrangements.length),
        reason: 'AI 建议仍留在日历口径里，只是不进清单');

    await openTasks(tester);

    // 计数只算用户自己认下的安排。
    expect(find.textContaining('共 $expected 项'), findsWidgets);
    for (final Arrangement ai in aiItems) {
      expect(find.text(ai.displayTitle), findsNothing,
          reason: '模型建议还没被确认，不能替用户当成待办摆进清单');
    }
  });
}
