import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/swipe_confirm_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/recycle/presentation/recycle_bin_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.11：左滑删除的界面路径与回收站详情文案。
///
/// 数据层的原子性与期限在 `recycle_sync_delete_test.dart`；这里只守
/// 「手势 → 二次确认 → 卡片复位 / 删除」以及「回收站里一条关联记录」。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 25, 10);
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    store.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    store.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
  });

  /// 测试内切到消息 Tab（不走 support 里的公共入口，避免依赖工作台初始页）。
  Future<void> openWorkbenchTabForTest(WidgetTester tester) async {
    final Finder messageTab = find.text('消息').first;
    await tester.tap(messageTab);
    await tester.pumpAndSettle();
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 3000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  Future<void> openRecycle(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(412, 915)),
          child: const RecycleBinPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder cardOf(String title) => find.ancestor(
        of: find.text(title),
        matching: find.byType(SwipeConfirmCard),
      );

  Future<void> swipeDelete(WidgetTester tester, String title) async {
    final Finder card = cardOf(title);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.drag(card, const Offset(-220, 0));
    await tester.pumpAndSettle();
  }

  testWidgets('左滑到删除后点取消：卡片复位，数据一点没变',
      (WidgetTester tester) async {
    await openApp(tester);
    final Arrangement before = store.confirmedArrangements.first;
    final int activeBefore = store.confirmedArrangements.length;
    expect(store.recycledCount, 0);

    await swipeDelete(tester, before.arrangementTitle!);
    expect(find.text('删除这条安排？'), findsOneWidget);
    expect(find.textContaining('回收站'), findsWidgets,
        reason: '确认框要说清删完去哪');

    await tester.tap(find.widgetWithText(SecondaryButton, '取消'));
    await tester.pumpAndSettle();

    expect(store.recycledCount, 0, reason: '取消不能写任何数据');
    expect(store.confirmedArrangements.length, activeBefore);
    expect(store.byId(before.id)!.isActive, isTrue);
    expect(cardOf(before.arrangementTitle!), findsOneWidget,
        reason: '卡片平滑滑回原位，仍在列表里');
  });

  testWidgets('手动任务左滑确认删除：进回收站，完成态不变', (WidgetTester tester) async {
    await store.createArrangement(
      type: ArrangementType.task,
      title: '左滑删除的手动任务',
      id: 'ui-manual',
      dueAt: fixedNow.add(const Duration(days: 1)),
    );
    await store.toggle('ui-manual');
    await openApp(tester);

    await swipeDelete(tester, '左滑删除的手动任务');
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();

    expect(store.recycledCount, 1);
    expect(store.recycled.single.isCompleted, isTrue);
    expect(store.recycled.single.recycleSource, RecycleSource.checklist);
    expect(find.text('左滑删除的手动任务'), findsNothing,
        reason: '确认后从清单消失');
  });

  testWidgets('消息派生的安排左滑删除：清单与消息列表都消失，回收站仅一条',
      (WidgetTester tester) async {
    await store.convert('msg-002',
        type: ArrangementType.task, title: '消息来的待删安排');
    await openApp(tester);

    await swipeDelete(tester, '消息来的待删安排');
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();

    final Arrangement? a = store.byMessageId('msg-002');
    expect(a, isNotNull, reason: '记录还在，只是改了状态');
    expect(a!.isActive, isFalse);
    expect(a.messageState, MessageState.recycle, reason: '原消息同步进回收站');
    expect(store.recycled.where((Arrangement x) => x.messageId == 'msg-002'),
        hasLength(1));
    expect(find.text('消息来的待删安排'), findsNothing);

    // 消息页也不再显示这条。
    await openWorkbenchTabForTest(tester);
    expect(find.text('消息来的待删安排'), findsNothing);
  });

  testWidgets('回收站详情：关联项提示成对删除，手动项也能恢复',
      (WidgetTester tester) async {
    await store.convert('msg-002',
        type: ArrangementType.exam, title: '成对删除的考试');
    await store.recycleArrangementSnapshot('msg-002');
    await store.createArrangement(
      type: ArrangementType.personal,
      title: '手动个人安排',
      id: 'ui-personal',
      dueAt: fixedNow,
    );
    await store.recycleArrangementSnapshot('ui-personal');

    await openRecycle(tester);
    expect(find.byType(RecycleBinPage), findsOneWidget);
    expect(store.recycledCount, 2, reason: '两条不同来源的记录各显示一条');

    // 手动安排点恢复：不打开表单、直接原样回清单。
    await tester.tap(find.text('手动个人安排'));
    await tester.pumpAndSettle();
    expect(find.byType(AppBottomSheet), findsOneWidget);
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复到清单'));
    await tester.pumpAndSettle();
    expect(store.byId('ui-personal')!.isActive, isTrue);
    expect(store.byId('ui-personal')!.arrangementType, ArrangementType.personal);
  });
}
