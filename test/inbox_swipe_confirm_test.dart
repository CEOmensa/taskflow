import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/app_card.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// 第六轮：收集箱左滑删除的二次确认。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  /// 收集箱里的 AI 状态蓝点是无限循环动画，`pumpAndSettle` 永远等不到静止，
  /// 所以统一用固定步进的 pump。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Finder firstCard() => find.byType(InboxMessageCard).first;

  /// 位移发生在 SwipeConfirmCard 内部的 Transform 上，而
  /// `InboxMessageCard` 的根节点是外层 Stack（不参与位移），
  /// 所以量位置必须量卡片表面 AppCard，而不是量 InboxMessageCard。
  Finder cardSurface() =>
      find.descendant(of: firstCard(), matching: find.byType(AppCard)).first;

  int cardCount(WidgetTester tester) =>
      tester.widgetList(find.byType(InboxMessageCard)).length;

  /// 左滑越过触发位并松手，返回静止后的卡片左边界。
  Future<double> swipeToTrigger(WidgetTester tester) async {
    await tester.drag(firstCard(), const Offset(-140, 0));
    await settle(tester);
    return tester.getTopLeft(cardSurface()).dx;
  }

  testWidgets('左滑越过触发位：弹确认窗口，卡片停在触发位而不是消失',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);

    final double stuckX = await swipeToTrigger(tester);

    expect(find.text('删除这条消息？'), findsOneWidget);
    expect(cardCount(tester), before, reason: '弹窗期间卡片不得从列表移除');
    // 吸附到 88dp 的触发位：既滑开了，又没有滑出屏幕。
    expect(restX - stuckX, closeTo(88, 8),
        reason: '卡片应停在触发位，而不是像 Dismissible 那样先滑出屏幕');
  });

  testWidgets('确认窗口的标题、说明、按钮与危险样式都符合要求',
      (WidgetTester tester) async {
    await openInbox(tester);
    await swipeToTrigger(tester);

    expect(find.text('删除这条消息？'), findsOneWidget);
    expect(find.text('删除后将移入回收站，保留 7 天，期间可以恢复到清单。'), findsOneWidget);
    expect(find.widgetWithText(SecondaryButton, '取消'), findsOneWidget);

    final Finder deleteBtn = find.widgetWithText(PrimaryButton, '删除');
    expect(deleteBtn, findsOneWidget);
    expect(tester.widget<PrimaryButton>(deleteBtn).dangerous, isTrue,
        reason: '删除是破坏性操作，必须用危险样式');

    // 要求 6：让用户知道这次操作不会写真实数据库（V2.7 B2 改成「本地演示数据」）。
    expect(find.textContaining('本地演示数据'), findsOneWidget);
  });

  testWidgets('点「删除」才真的移除，并给出可撤销的底部提示',
      (WidgetTester tester) async {
    await openInbox(tester);

    final int before = cardCount(tester);
    final int records = ArrangementStore.instance.all.length;
    await swipeToTrigger(tester);

    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await settle(tester);

    expect(find.text('删除这条消息？'), findsNothing);
    expect(cardCount(tester), before - 1);
    expect(find.text('已移入回收站，7 天后自动清除（演示数据）'), findsOneWidget);

    // 删除是**改状态**不是删记录：回收站里那条仍然在中央 Store 里。
    expect(ArrangementStore.instance.all.length, records,
        reason: '删除不许新增或减少记录');
    expect(ArrangementStore.instance.recycledCount, 1);
    final String recycledId =
        ArrangementStore.instance.recycled.single.messageId!;
    expect(ArrangementStore.instance.byMessageId(recycledId)!.deletedAt,
        isNotNull);

    // 撤销沿用原有能力
    await tester.ensureVisible(find.byType(SnackBarAction));
    await settle(tester);
    await tester.tap(find.byType(SnackBarAction));
    await settle(tester);
    expect(cardCount(tester), before);

    // 撤销走的是「原地改状态」，不是重新插一条：记录数不变、id 不变、
    // 一个 messageId 只有一条记录、deletedAt 清空。
    final ArrangementStore store = ArrangementStore.instance;
    expect(store.all.length, records, reason: '撤销不能新增记录');
    expect(store.recycledCount, 0);
    expect(store.byMessageId(recycledId)!.deletedAt, isNull);
    expect(
      store.all.where((Arrangement a) => a.messageId == recycledId),
      hasLength(1),
      reason: '同一 messageId 出现两条记录就违反了 B1 的底线',
    );
  });

  testWidgets('点「取消」：不删除，卡片平滑滑回原位',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);
    final double stuckX = await swipeToTrigger(tester);

    await tester.tap(find.widgetWithText(SecondaryButton, '取消'));

    // 回弹是动画，中途应处在"触发位"与"原位"之间，而不是瞬间跳回。
    // 多给一帧：点击 -> pop -> showGeneralDialog 的 Future 落地 -> _runTo(0) 启动，
    // 这条链要跨两帧才真正动起来。
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final double midX = tester.getTopLeft(cardSurface()).dx;
    expect(midX, greaterThan(stuckX));
    expect(midX, lessThan(restX + 0.5));

    await settle(tester);
    expect(tester.getTopLeft(cardSurface()).dx, closeTo(restX, 0.5));
    expect(cardCount(tester), before);
    expect(find.text('已删除该消息（演示数据）'), findsNothing);
  });

  testWidgets('系统返回键关闭确认窗口：同样取消删除并复原卡片',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);
    await swipeToTrigger(tester);

    // 模拟 Android 返回键：交给 Navigator 处理顶层的弹窗路由。
    await tester.binding.handlePopRoute();
    await settle(tester);
    await settle(tester);

    expect(find.text('删除这条消息？'), findsNothing);
    expect(cardCount(tester), before);
    expect(tester.getTopLeft(cardSurface()).dx, closeTo(restX, 0.5));
  });

  testWidgets('点确认窗口外部关闭：同样取消删除并复原卡片',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);
    await swipeToTrigger(tester);

    // 左上角一定落在遮罩上（弹窗居中）。
    await tester.tapAt(const Offset(8, 8));
    await settle(tester);
    await settle(tester);

    expect(find.text('删除这条消息？'), findsNothing);
    expect(cardCount(tester), before);
    expect(tester.getTopLeft(cardSurface()).dx, closeTo(restX, 0.5));
  });

  testWidgets('右滑打开「转为任务」面板：卡片停在触发位，不触发删除确认',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);

    await tester.drag(firstCard(), const Offset(140, 0));
    await settle(tester);

    expect(find.text('删除这条消息？'), findsNothing,
        reason: '右滑不该触发删除确认');
    expect(cardCount(tester), before, reason: '右滑不删除任何消息');
    expect(find.byType(ConvertToArrangementSheet), findsOneWidget,
        reason: '右滑应打开真正的转化面板');
    // 第九轮起右滑和左滑共用同一套位移：面板弹起时卡片停在触发位（+88）可见，
    // 而不是提前归位或提前滑走。
    expect(tester.getTopLeft(cardSurface()).dx - restX, closeTo(88, 8),
        reason: '面板期间卡片应停在触发位，与左滑删除一致');
  });

  testWidgets('取消转化面板：卡片平滑滑回原位，与取消左滑删除一致',
      (WidgetTester tester) async {
    await openInbox(tester);

    final double restX = tester.getTopLeft(cardSurface()).dx;
    final int before = cardCount(tester);

    await tester.drag(firstCard(), const Offset(140, 0));
    await settle(tester);
    final double stuckX = tester.getTopLeft(cardSurface()).dx;
    expect(stuckX - restX, closeTo(88, 8));

    // 面板比屏幕高，按钮可能落在裁剪区外，先滚到可见再点。
    final Finder cancel = find.widgetWithText(SecondaryButton, '取消');
    await tester.ensureVisible(cancel);
    await settle(tester);
    await tester.tap(cancel);
    // 关面板 -> pop 的 Future 落地 -> 回调返回 -> 回弹启动，这条链要跨几帧。
    for (int i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 60));
    final double midX = tester.getTopLeft(cardSurface()).dx;
    expect(midX, lessThan(stuckX), reason: '应当在往回收，而不是停在触发位');
    expect(midX, greaterThan(restX - 0.5));

    await settle(tester);
    expect(tester.getTopLeft(cardSurface()).dx, closeTo(restX, 0.5),
        reason: '取消后必须精确回到原位');
    expect(cardCount(tester), before);
    expect(find.byType(ConvertToArrangementSheet), findsNothing);
  });
}
