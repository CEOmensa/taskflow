import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';
import 'package:taskflow/features/dashboard/presentation/dashboard_page.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/workbench/presentation/workbench_page.dart';

/// V2.5：工作台左右滑动切换（真机反馈第 2 条）。
///
/// 这条需求真正的难点不是「能滑」，而是四件事同时成立：
/// 1. 首尾止住，不循环；
/// 2. 顶部胶囊与当前页始终同源；
/// 3. 切走再切回，搜索词/筛选/滚动位置还在（`KeepAlivePage` 守的就是这个）；
/// 4. **消息卡片的左右滑不能把工作台翻页**——两个水平手势必须在竞技场里
///    正确分家，这是最容易被「加了 PageView 就坏」的地方。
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

  /// 消息页有无限循环的「AI 提取中」动画，`pumpAndSettle` 等不到静止。
  /// 分几次推进：PageView 的收尾惯性比 220ms 的点击动画长，一次 500ms 不够，
  /// 会留下几个像素的余量，让位置断言看起来「差一点」。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> openWorkbench(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue =
        const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  int selectedTab(WidgetTester tester) => tester
      .widget<AppSegmentedControl>(find.byType(AppSegmentedControl))
      .selectedIndex;

  double pageLeft(WidgetTester tester, Type page) =>
      tester.getTopLeft(find.byType(page)).dx;

  /// 从页面上方的非横向滚动区起手：避开卡片、搜索框与横向列表，
  /// 否则手势会被 [SwipeConfirmCard] / 输入框 / 横滑轨道抢走，
  /// 测的就不是翻页了。
  ///
  /// y=170 落在三个页面都存在的「页头与第一张卡片之间」那条空白带上
  /// （V2.7 B3 起消息页的搜索框在最上面，y=100 会正好压在输入框上）。
  Future<void> swipeLeft(WidgetTester tester) async {
    await tester.flingFrom(const Offset(400, 170), const Offset(-420, 0), 1200);
    await settle(tester);
  }

  Future<void> swipeRight(WidgetTester tester) async {
    await tester.flingFrom(const Offset(400, 170), const Offset(420, 0), 1200);
    await settle(tester);
  }

  testWidgets('左滑依次到任务、消息；右滑回退；首尾不循环',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    expect(selectedTab(tester), 0);

    await swipeLeft(tester);
    expect(selectedTab(tester), 1, reason: '左滑应到「任务」，顶部同时选中');
    expect(pageLeft(tester, TasksPage), closeTo(0, 0.5));

    await swipeLeft(tester);
    expect(selectedTab(tester), 2, reason: '再左滑到「消息」');
    expect(pageLeft(tester, InboxPage), closeTo(0, 0.5));

    // 已经是最后一页：继续左滑仍然停在消息，不会绕回概览。
    await swipeLeft(tester);
    expect(selectedTab(tester), 2);
    expect(pageLeft(tester, InboxPage), closeTo(0, 0.5));

    // 往回滑两次回到概览，第三次右滑仍在概览。
    await swipeRight(tester);
    expect(selectedTab(tester), 1);
    await swipeRight(tester);
    expect(selectedTab(tester), 0);
    await swipeRight(tester);
    expect(selectedTab(tester), 0);
    expect(pageLeft(tester, DashboardPage), closeTo(0, 0.5));
  });

  testWidgets('点顶部胶囊：页面滑到位，顶部立即选中',
      (WidgetTester tester) async {
    await openWorkbench(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(AppSegmentedControl),
        matching: find.text('消息'),
      ),
    );
    // 点击当帧顶部就该选中，不等动画结束。
    await tester.pump();
    expect(selectedTab(tester), 2);

    await settle(tester);
    expect(pageLeft(tester, InboxPage), closeTo(0, 0.5));

    await tester.tap(
      find.descendant(
        of: find.byType(AppSegmentedControl),
        matching: find.text('概览'),
      ),
    );
    await settle(tester);
    expect(pageLeft(tester, DashboardPage), closeTo(0, 0.5));
  });

  testWidgets('切走再切回：任务页的搜索词与结果都还在',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    await swipeLeft(tester);

    // 打开搜索并输入关键词。
    await tester.tap(find.byIcon(Icons.search_rounded).first);
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).first, '电路');
    await settle(tester);
    expect(find.text('电路'), findsOneWidget);

    // 滑到消息再滑回来。
    await swipeLeft(tester);
    expect(selectedTab(tester), 2);
    await swipeRight(tester);
    expect(selectedTab(tester), 1);

    expect(find.text('电路'), findsOneWidget,
        reason: 'PageView 里的页面被 KeepAlivePage 保住，搜索词不能丢');
    // 计数行还在就够了：B4 起清单含三类，数字不再是固定的 9。
    expect(find.textContaining('项 · 演示数据'), findsWidgets);
  });

  testWidgets('消息卡片左右滑不会误切工作台',
      (WidgetTester tester) async {
    await openWorkbench(tester);
    // 直接点到消息 Tab，免得滑动过程干扰。
    await tester.tap(
      find.descendant(
        of: find.byType(AppSegmentedControl),
        matching: find.text('消息'),
      ),
    );
    await settle(tester);
    expect(selectedTab(tester), 2);

    final Finder card = find.byType(InboxMessageCard).first;
    await tester.ensureVisible(card);
    await settle(tester);

    // 右滑卡片：应弹出「转为任务」面板，而不是切到别的 Tab。
    await tester.drag(card, const Offset(220, 0));
    await settle(tester);
    expect(selectedTab(tester), 2, reason: '滑卡片不能翻页');
    expect(find.byType(AppBottomSheet), findsOneWidget,
        reason: '卡片手势应当胜出并打开转化面板');
    expect(tester.takeException(), isNull);

    // 关掉面板，再左滑卡片：进入删除确认，同样不翻页。
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.drag(find.byType(InboxMessageCard).first, const Offset(-220, 0));
    await settle(tester);
    expect(selectedTab(tester), 2);
  });

  testWidgets('减少动画时点胶囊立即到位，不留过渡位移',
      (WidgetTester tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await openWorkbench(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(AppSegmentedControl),
        matching: find.text('清单'),
      ),
    );
    // 只给一帧：若还在滑动，这里会是几百像素的偏移。
    await tester.pump();
    expect(pageLeft(tester, TasksPage), closeTo(0, 0.5));
    expect(selectedTab(tester), 1);
  });

  testWidgets('滑动时长契约：220ms，轻量不拖沓',
      (WidgetTester tester) async {
    expect(WorkbenchPage.tabSlideDuration,
        const Duration(milliseconds: 220));
  });
}
