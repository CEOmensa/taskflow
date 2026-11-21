import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// 任务编辑（第十八轮）。
///
/// 项目一此前的「编辑任务」是占位：点一下只弹「开发中」，建错了只能删了重建。
/// 这一轮把编辑接到**同一个** [QuickAddSheet] 上——字段、截止语义、逾期口径
/// 全部沿用，不另写一套编辑表单。
///
/// 覆盖的契约：
/// 1. 打开编辑面板时，原值全部带出来（名称 / 分类 / 优先级 / 截止 / 备注）；
/// 2. 保存后详情页、任务列表、日历三处一起变；
/// 3. 编辑不影响完成状态与消息来源；
/// 4. 取消不改任何东西；
/// 5. 清空截止时间后不再算逾期，也不再出现在日历上；
/// 6. 编辑模式下允许把预计耗时取消掉。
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

  /// 进任务页并打开某条种子任务的详情。
  Future<void> openTaskDetail(WidgetTester tester, String title) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '任务');

    final Finder card = find.text(title).first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('安排详情'), findsOneWidget);
  }

  /// 点详情页的「编辑安排」，等面板出来。
  Future<void> openEditSheet(WidgetTester tester) async {
    final Finder entry = find.text('编辑安排');
    expect(entry, findsOneWidget, reason: '详情页必须有可用的编辑入口');
    // 详情页内容比 800×600 的测试画布高，按钮在折叠线以下，先滚到可见。
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
  }

  Future<void> tapInSheet(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// 面板里的某个文案。必须限定在面板内：详情页与列表页背后有同名文字。
  Finder sheetText(String text) => find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text(text),
      );

  Finder sheetContaining(String text) => find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.textContaining(text),
      );

  Future<void> save(WidgetTester tester) async {
    await tapInSheet(tester, sheetText('保存修改'));
    // 提示条带「撤销」，让它自己消失，免得挡住下面要点的按钮。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  /// 面板里的名称输入框（第一个 TextField）。
  Finder nameField() => find
      .descendant(of: find.byType(QuickAddSheet), matching: find.byType(TextField))
      .first;

  Finder noteField() => find
      .descendant(of: find.byType(QuickAddSheet), matching: find.byType(TextField))
      .last;

  testWidgets('打开编辑：原值全部带出来，不给「识别」但可以改类型',
      (WidgetTester tester) async {
    await openTaskDetail(tester, '高等数学第 3 章习题');
    await openEditSheet(tester);

    // 标题在面板的 header 里（不在 QuickAddSheet 子树内），
    // 详情页背后那个「编辑安排」按钮是同名文字，所以按面板祖先限定。
    expect(
      find.descendant(
        of: find.byType(AppBottomSheet),
        matching: find.text('编辑安排'),
      ),
      findsOneWidget,
      reason: '面板标题要说清在做什么',
    );

    // 名称、备注按原值预填。
    expect(tester.widget<TextField>(nameField()).controller!.text, '高等数学第 3 章习题');
    expect(
      tester.widget<TextField>(noteField()).controller!.text,
      '教材 P78 第 1、4、7 题，需写出完整推导。',
    );

    // 截止时间按原值带出；分类与优先级已从表单移除（V2.5），
    // 这里反过来断言它们**不在**面板里，避免哪天又被加回来。
    expect(sheetText('今天 23:59'), findsOneWidget);
    expect(sheetText('作业'), findsNothing);
    expect(sheetText('高优先级'), findsNothing);

    // 原任务没有预计耗时，面板不能擅自给它选一个 60 分钟。
    expect(sheetContaining('未设置预计耗时'), findsOneWidget);

    // 编辑安排时**保留「类型」三选一**：B4 起三类平权，把任务改成考试
    // 是正常操作，不该逼用户删掉重建。
    expect(sheetText('类型'), findsOneWidget);
    expect(sheetText('考试'), findsOneWidget);
    expect(sheetText('个人安排'), findsOneWidget);
    // 但「识别」仍然不给：一句话重跑会覆盖用户已经改好的字段。
    expect(sheetText('识别'), findsNothing);
    expect(sheetText('加入任务列表'), findsNothing);
    expect(sheetText('保存修改'), findsOneWidget);
  });

  testWidgets('保存修改：详情 / 列表 / 日历一起更新，完成状态与来源保留',
      (WidgetTester tester) async {
    await openTaskDetail(tester, '高等数学第 3 章习题');
    await openEditSheet(tester);

    await tester.enterText(nameField(), '高数第 3 章习题（改）');
    await tester.pump();
    await tester.enterText(noteField(), '改完记得拍照存档');
    await tester.pump();
    await save(tester);

    // 数据源：字段全对，来源还在（这条是消息转来的），完成状态没被顺手改掉。
    final TaskItem updated = DemoTaskStore.instance.byId('task-001')!;
    expect(updated.title, '高数第 3 章习题（改）');
    // 分类与优先级不在表单里，保存时也不能被顺手改掉——它们仍保留原值。
    expect(updated.priority, TaskPriority.high);
    expect(updated.category, TaskCategory.homework);
    expect(updated.note, '改完记得拍照存档');
    expect(updated.origin, isNotNull, reason: '编辑不能把消息来源弄丢');
    expect(updated.origin!.sender, '李静');
    expect(updated.isCompleted, isFalse);
    expect(updated.id, 'task-001', reason: '编辑是改这一条，不是删了重建');

    // 详情页当场刷新（靠 store 监听，不需要手动重建）。
    expect(find.text('高数第 3 章习题（改）'), findsOneWidget);
    // 优先级与分类不再出现在详情页（V2.5）。
    expect(find.text('低优先级'), findsNothing);
    expect(find.text('实验报告'), findsNothing);
    expect(find.text('改完记得拍照存档'), findsOneWidget);
    expect(find.text('来源信息'), findsOneWidget);

    // 日历：任务事件是从任务派生的，标题要跟着改。
    final List<CalendarEvent> events = DemoCalendarStore.instance.events
        .where((CalendarEvent e) => e.sourceTaskId == 'task-001')
        .toList();
    expect(events, hasLength(1));
    expect(events.single.title, '高数第 3 章习题（改）');

    // 返回列表：卡片也是新标题，不是旧值。
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('高数第 3 章习题（改）'), findsOneWidget);
    expect(find.text('高等数学第 3 章习题'), findsNothing);
  });

  testWidgets('取消编辑：什么都不改，也不会弹「已保存」',
      (WidgetTester tester) async {
    await openTaskDetail(tester, '电路分析实验报告');
    await openEditSheet(tester);

    await tester.enterText(nameField(), '这个改动不该生效');
    await tester.pump();

    final BuildContext sheetContext = tester.element(find.byType(QuickAddSheet));
    Navigator.of(sheetContext).pop();
    await tester.pumpAndSettle();

    expect(DemoTaskStore.instance.byId('task-002')!.title, '电路分析实验报告');
    expect(find.text('这个改动不该生效'), findsNothing);
    expect(find.textContaining('已保存'), findsNothing);
    expect(find.text('电路分析实验报告'), findsWidgets);
  });

  testWidgets('清空截止时间：不再算逾期，也不再出现在日历上',
      (WidgetTester tester) async {
    await openTaskDetail(tester, '电路分析实验报告');
    await openEditSheet(tester);

    await tapInSheet(tester, sheetText('清空'));
    await save(tester);

    final TaskItem updated = DemoTaskStore.instance.byId('task-002')!;
    expect(updated.dueAt, isNull);
    expect(updated.dueHasTime, isTrue, reason: '没有时间就没有「是否精确到分」这回事');
    expect(updated.isOverdue(DateTime(2027, 1, 1)), isFalse,
        reason: '没有截止时间就谈不上逾期');

    expect(find.text('未设置截止时间'), findsOneWidget);
    expect(
      DemoCalendarStore.instance.events
          .where((CalendarEvent e) => e.sourceTaskId == 'task-002'),
      isEmpty,
      reason: '日历是按时间排的视图，没有截止时间的任务不该占一格',
    );
  });

  testWidgets('编辑模式下可以把预计耗时取消掉', (WidgetTester tester) async {
    await openTaskDetail(tester, '英语四级词汇 List 5');

    // 先给这条任务加上 1 小时耗时（自定义输入：1 小时 0 分）。
    await openEditSheet(tester);
    await tapInSheet(tester, sheetText('设置'));
    final Finder sheetFields = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.byType(TextField),
    );
    await tester.enterText(sheetFields.at(1), '1');
    await tester.enterText(sheetFields.at(2), '0');
    await tester.pump();
    await tapInSheet(tester, sheetText('确定'));
    await save(tester);
    expect(DemoTaskStore.instance.byId('task-003')!.durationMinutes, 60);
    expect(find.text('预计耗时'), findsOneWidget);
    expect(find.text('1 小时'), findsOneWidget);

    // 再进编辑：折叠态显示原值，点「修改」展开后选「不设耗时」。
    await openEditSheet(tester);
    expect(sheetContaining('1 小时'), findsWidgets);
    await tapInSheet(tester, sheetText('修改'));
    await tapInSheet(tester, sheetText('不设耗时'));
    expect(sheetContaining('未设置预计耗时'), findsOneWidget);
    await save(tester);

    final TaskItem updated = DemoTaskStore.instance.byId('task-003')!;
    expect(updated.durationMinutes, isNull, reason: '取消就是真的没有，不是回到 60');
    // 详情页如实说「未设置」，而不是藏掉整行、更不是拿 60 分钟顶上。
    expect(find.text('预计耗时'), findsOneWidget);
    expect(find.text('未设置预计耗时'), findsOneWidget);
    expect(find.text('1 小时'), findsNothing);
  });

  testWidgets('已完成的任务编辑后仍然是已完成', (WidgetTester tester) async {
    await openTaskDetail(tester, 'C 语言课程设计选题上报');
    await openEditSheet(tester);

    await tester.enterText(nameField(), 'C 语言课程设计选题上报（已交）');
    await tester.pump();
    await save(tester);

    final TaskItem updated = DemoTaskStore.instance.byId('task-005')!;
    expect(updated.title, 'C 语言课程设计选题上报（已交）');
    expect(updated.isCompleted, isTrue, reason: '编辑表单里没有「完成」这一项，就不能动它');
    expect(updated.origin, isNotNull);
    expect(find.text('已完成'), findsWidgets);
  });
}
