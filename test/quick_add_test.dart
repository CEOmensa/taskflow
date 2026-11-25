import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// 全局快速添加面板（策划案 3.2 / 第七章）。
///
/// 覆盖的要点：
/// 1. 工作台与日历共用同一个入口，面板长得一样；
/// 2. 一句话输入 + **手动表单**都在，表单在识别不出时间时仍然可用；
/// 3. 识别只在点「识别」时发生，不做逐字解析（防抖）；
/// 4. 认不出时间就留空并说明原因，不编一个时刻；
/// 5. 落库后能撤销；任务、考试、个人安排三类都能通过同一个面板创建。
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

  Future<void> openWorkbench(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  /// 点右下角 FAB 打开面板。
  ///
  /// V2.10 起工作台默认页是清单，页内快速输入栏也用 `add_rounded` 作前缀，
  /// 所以按 key 点全局 FAB，不能再用 `find.byIcon`。
  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('quick-add-fab')));
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
  }

  /// 面板里的输入框。背景清单页也有一个，必须限定在面板内。
  Finder sheetInput() => find
      .descendant(
        of: find.byType(QuickAddSheet),
        matching: find.byType(TextField),
      )
      .first;

  /// 点面板底部的主按钮。
  ///
  /// 面板内容（一句话输入 + 类型 + 任务分类 + 截止 + 优先级 + 手动表单）在
  /// 800×600 的测试画布上比可视区高，按钮落在滚动区外，直接 tap 会打空。
  /// 真机竖屏一般放得下，但小屏一样要滚——所以测试按用户的做法先滚到可见。
  Future<void> tapSheetButton(WidgetTester tester, String label) async {
    final Finder button = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.text(label),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('工作台右下角的 FAB 打开快速添加面板', (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    expect(find.text('快速添加'), findsOneWidget);
    // 一句话输入 + 手动表单并存。
    expect(find.byType(TextField), findsWidgets);
    expect(find.text('加入任务列表'), findsOneWidget);
    expect(find.text('识别'), findsOneWidget);
  });

  testWidgets('输入一句话并识别：把「明天下午三点」落到具体时刻',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '明天下午三点交高数作业');
    await tester.pump();
    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();

    // 识别结果会写明命中的原文片段，让用户能核对。
    expect(find.textContaining('明天下午三点'), findsWidgets);
  });

  testWidgets('打断识别：改了文字不重新点识别，结果不会偷偷变',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '明天下午三点交高数作业');
    await tester.pump();
    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();

    // 再改文字但不点识别：说明文字必须还在提示「需要重新识别」，
    // 而不是自动跟着新文本变（逐字解析既费电又会闪）。
    await tester.enterText(sheetInput(), '下周交高数作业');
    await tester.pump();

    expect(find.textContaining('重新识别'), findsWidgets);
  });

  testWidgets('认出日期就填进表单，提交后任务进列表并带截止时间',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '明天下午三点交高数作业');
    await tester.pump();
    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();

    final int before = DemoTaskStore.instance.total;
    await tapSheetButton(tester, '加入任务列表');

    expect(DemoTaskStore.instance.total, before + 1);
    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(added.title, '明天下午三点交高数作业');
    expect(added.dueAt, DateTime(2026, 11, 16, 15));

    // 提示条能撤销。
    expect(find.textContaining('已添加'), findsOneWidget);
  });

  testWidgets('认不出时间：日期留空并说明原因，表单仍可手动填',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '交高数作业');
    await tester.pump();
    await tester.tap(find.text('识别'));
    await tester.pumpAndSettle();

    // 不许编一个时刻：明确说明「没有能落到具体某一天的时间」。
    expect(find.textContaining('没有能落到具体某一天'), findsWidgets);
    // 手动入口仍然在：日期按钮在未设置时显示「不设截止时间」，
    // 旁边还有独立的时间选择，认不出时间也能自己填。
    expect(find.text('不设截止时间'), findsOneWidget);
    expect(find.text('选时间'), findsOneWidget);

    final int before = DemoTaskStore.instance.total;
    await tapSheetButton(tester, '加入任务列表');

    final TaskItem added = DemoTaskStore.instance.items.first;
    expect(DemoTaskStore.instance.total, before + 1);
    expect(added.dueAt, isNull, reason: '没识别到日期就不该凭空补一个');
  });

  testWidgets('空标题不能提交：给提示、不建任务', (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    final int before = DemoTaskStore.instance.total;
    await tapSheetButton(tester, '加入任务列表');

    expect(DemoTaskStore.instance.total, before);
    expect(find.textContaining('先填任务名称'), findsWidgets);
  });

  testWidgets('三类都能创建：任务进任务页，考试与个人安排进日历',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    // 三个类型按钮都在，不再是「考试（未开放）」。
    for (final String label in <String>['任务', '考试', '个人安排']) {
      expect(
        find.descendant(
          of: find.byType(QuickAddSheet),
          matching: find.text(label),
        ),
        findsWidgets,
        reason: '类型选择里缺少「$label」',
      );
    }
    expect(find.textContaining('未开放'), findsNothing);

    final int taskBefore = DemoTaskStore.instance.total;
    final int examBefore = DemoCalendarStore.instance.countOf(ArrangementType.exam);

    // ① 考试：点类型 → 写标题 → 提交，进日历不进任务页。
    //
    // 必须限定在面板内：面板后面的概览页也有「考试」这两个字
    // （「重点与今日安排」里考试行的状态标签），全树 `.first` 会点到背景上。
    await tester.tap(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text('考试'),
      ).first,
    );
    await tester.pump();
    await tester.enterText(sheetInput(), '电路期末');
    await tester.pump();
    await tapSheetButton(tester, '加入日历');

    expect(DemoTaskStore.instance.total, taskBefore,
        reason: '考试不是待办，不该进任务页');
    expect(DemoCalendarStore.instance.countOf(ArrangementType.exam), examBefore + 1);
    expect(
      DemoCalendarStore.instance.confirmedEvents.any((CalendarEvent e) =>
          e.title == '电路期末' && e.type == ArrangementType.exam),
      isTrue,
      reason: '新建的考试没有写进日历数据源',
    );

    // ② 个人安排：同样只进日历。
    final int personalBefore =
        DemoCalendarStore.instance.countOf(ArrangementType.personal);
    await openSheet(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text('个人安排'),
      ).first,
    );
    await tester.pump();
    await tester.enterText(sheetInput(), '取快递');
    await tester.pump();
    await tapSheetButton(tester, '加入日历');

    expect(DemoCalendarStore.instance.countOf(ArrangementType.personal),
        personalBefore + 1);
    expect(DemoTaskStore.instance.total, taskBefore);
  });

  testWidgets('撤销：提示条上的「撤销」把刚加的任务删掉',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '临时任务');
    await tester.pump();
    final int before = DemoTaskStore.instance.total;
    await tapSheetButton(tester, '加入任务列表');

    expect(DemoTaskStore.instance.total, before + 1);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();

    expect(DemoTaskStore.instance.total, before);
  });

  testWidgets('嵌入的任务页也能看到快速添加的结果', (WidgetTester tester) async {
    await openWorkbench(tester);
    await openSheet(tester);

    await tester.enterText(sheetInput(), '给工作台看的任务');
    await tester.pump();
    await tapSheetButton(tester, '加入任务列表');

    await openWorkbenchTab(tester, '清单');
    expect(find.text('给工作台看的任务'), findsWidgets);
  });
}
