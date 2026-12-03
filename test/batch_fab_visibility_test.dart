import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart'
    show InboxPage, inboxBatchMode;
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart'
    show TasksPage, checklistBatchMode;
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';

import 'support/workbench_nav.dart';

/// 工作台「快速添加」浮动按钮的让位行为。
///
/// 背景：批量操作条是固定在页面底部的，右下角还有一个全局的快速添加
/// 浮动按钮（QuickAddFab）。两者叠在一起会互相遮挡——批量条上的
/// 「批量删除」按钮被 FAB 压住一角。
///
/// 清单页从项目三起就有这个约定：**进入批量模式时 FAB 隐藏**。
/// 消息页的批量删除是后加的，同样必须让位。
///
/// 这里刻意**只通过界面操作**（点按钮、长按卡片）进出批量模式，
/// 不直接读写批量状态的单例值——那样测的就不是"工作台有没有让位"，
/// 而是"变量有没有被改"。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    // 批量状态是模块级单例：复位，别把状态漏给别的测试文件。
    checklistBatchMode.value = false;
    inboxBatchMode.value = false;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 用接近真机的高度起应用。
  ///
  /// 默认的 800×600 装不下清单页的第一张安排卡片，
  /// 长按就会按不到东西（hitTestable 找不到元素）。
  void useTallScreen(WidgetTester tester) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('消息批量模式：快速添加按钮让位，退出后恢复',
      (WidgetTester tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    // 从工作台切到「消息」——走真实的工作台与消息页联动。
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
    expect(
      find.byType(QuickAddFab),
      findsOneWidget,
      reason: '平时快速添加按钮在工作台右下角',
    );

    // 进入批量选择（搜索框右侧的「批量选择」）。
    // 清单页也有同名的提示气泡，而两个 Tab 都挂在工作台的 PageView 上，
    // 所以必须限定在消息页内找，否则会点到清单页那个。
    await tester.tap(
      find.descendant(
        of: find.byType(InboxPage),
        matching: find.byTooltip('批量选择'),
      ),
    );
    await settle(tester);
    expect(
      find.byType(QuickAddFab),
      findsNothing,
      reason: '消息的批量条固定在底部，浮动按钮必须让位，'
          '否则会压住「批量删除」按钮',
    );

    // 退出批量选择，按钮要回来。
    await tester.tap(
      find.descendant(
        of: find.byType(InboxPage),
        matching: find.byTooltip('退出批量模式'),
      ),
    );
    await settle(tester);
    expect(
      find.byType(QuickAddFab),
      findsOneWidget,
      reason: '退出批量模式后，浮动按钮必须恢复',
    );
  });

  testWidgets('清单批量模式：快速添加按钮仍然让位（回归保护）',
      (WidgetTester tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddFab), findsOneWidget);

    // 清单页长按卡片进入批量选择（与项目三的交互一致）。
    // 用 hitTestable 过滤：只有真正能被按到的卡片才算数，
    // 否则会按在屏幕外或被遮住的那一张上。
    await tester.longPress(find.byType(ArrangementCard).hitTestable().first);
    await settle(tester);
    expect(
      find.byType(QuickAddFab),
      findsNothing,
      reason: '清单的批量条同样在底部，浮动按钮必须让位',
    );

    await tester.tap(
      find.descendant(
        of: find.byType(TasksPage),
        matching: find.byTooltip('退出批量模式'),
      ),
    );
    await settle(tester);
    expect(find.byType(QuickAddFab), findsOneWidget);
  });

  testWidgets('消息批量模式下切到清单：清单页没有批量条，按钮应回来',
      (WidgetTester tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    await openWorkbenchTab(tester, '消息');
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(InboxPage),
        matching: find.byTooltip('批量选择'),
      ),
    );
    await settle(tester);
    expect(find.byType(QuickAddFab), findsNothing);

    // 切到清单页：那边没有批量条，浮动按钮不该被消息页的状态挡住。
    await openWorkbenchTab(tester, '清单');
    await settle(tester);
    expect(
      find.byType(QuickAddFab),
      findsOneWidget,
      reason: '让位是按当前 Tab 判断的：只有正在显示批量条的那一页才隐藏',
    );
  });
}
