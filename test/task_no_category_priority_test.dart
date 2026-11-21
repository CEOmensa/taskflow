import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/task_item.dart';

import 'support/workbench_nav.dart';

/// V2.5：分类与优先级从界面退役（真机反馈第 5、7 条）。
///
/// 这一轮删掉的东西分两层，测试也要分两层守住：
/// - **界面层**：筛选栏里的四个分类、添加面板里的「任务分类」与「优先级」、
///   任务卡上的分类标签与优先级色条/文字、详情页的两个标签、排序入口。
/// - **数据层**：`TaskItem.category` / `priority` 必须**继续存在且不被改写**。
///   界面不展示不等于把旧数据抹掉，编辑一次标题也不能顺手把优先级重置。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  Future<void> openTasks(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue =
        const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');
  }

  testWidgets('任务页：分类筛选行与排序行都不再出现',
      (WidgetTester tester) async {
    await openTasks(tester);

    // 状态筛选仍然在——删的只是分类，不是所有筛选。
    for (final String label in <String>['全部', '今日', '待完成', '已逾期', '已完成']) {
      expect(
        find.widgetWithText(AppFilterChip, label),
        findsOneWidget,
        reason: '状态筛选「$label」必须保留',
      );
    }

    // 分类的四个值不再作为筛选项出现。
    for (final TaskCategory category in TaskCategory.values) {
      expect(
        find.widgetWithText(AppFilterChip, category.label),
        findsNothing,
        reason: '分类筛选「${category.label}」应当已删除',
      );
    }
    expect(find.widgetWithText(AppFilterChip, '全部分类'), findsNothing);
    expect(find.text('排序'), findsNothing, reason: '优先级排序删掉后，排序行已无意义');
    expect(find.textContaining('按优先级'), findsNothing);
  });

  testWidgets('任务卡与详情页：不再显示优先级与分类',
      (WidgetTester tester) async {
    await openTasks(tester);

    // 种子 task-001 是「作业 + 高优先级」，正好用来验证两种标签都已消失。
    final Finder card = find.text('高等数学第 3 章习题').first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();

    expect(find.text('高优先级'), findsNothing);
    expect(find.text('中优先级'), findsNothing);
    expect(find.text('低优先级'), findsNothing);
    expect(find.textContaining('优先级'), findsNothing,
        reason: '列表里不该残留任何优先级文案');

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('高优先级'), findsNothing);
    expect(find.text('作业'), findsNothing, reason: '详情页不再显示分类标签');
    // 与优先级无关的状态仍然展示。
    expect(find.text('待完成'), findsWidgets);
  });

  testWidgets('添加面板：不再要求选择优先级与分类',
      (WidgetTester tester) async {
    await openTasks(tester);

    final Finder entry = find.text('添加安排 · 考试 / 任务 / 个人');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byType(QuickAddSheet), findsOneWidget);
    final Finder sheet = find.byType(QuickAddSheet);
    expect(find.descendant(of: sheet, matching: find.text('优先级')), findsNothing);
    expect(find.descendant(of: sheet, matching: find.text('任务分类')), findsNothing);
    expect(find.descendant(of: sheet, matching: find.text('高优先级')), findsNothing);
    expect(find.descendant(of: sheet, matching: find.text('个人计划')), findsNothing,
        reason: '面板底部也不再标「分类：个人计划」');
    // 截止、耗时、备注这些仍在。
    expect(find.descendant(of: sheet, matching: find.text('截止')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('预计耗时')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('备注（可选）')), findsOneWidget);
  });

  testWidgets('旧数据不迁移：分类与优先级字段仍然保留原值',
      (WidgetTester tester) async {
    // 不需要打开界面，直接看数据源——界面删了标签，数据不能跟着丢。
    final TaskItem seed = DemoTaskStore.instance.byId('task-001')!;
    expect(seed.category, TaskCategory.homework);
    expect(seed.priority, TaskPriority.high);

    // 九条种子里四种分类都还在，说明没有做破坏性迁移。
    final Set<TaskCategory> categories =
        DemoTaskStore.instance.items.map((TaskItem t) => t.category).toSet();
    expect(categories, containsAll(TaskCategory.values));

    // 另一条低优先级任务也保持原样。
    expect(DemoTaskStore.instance.byId('task-006')!.priority, TaskPriority.low);
  });
}
