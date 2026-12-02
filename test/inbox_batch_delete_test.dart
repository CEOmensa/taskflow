import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';

import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/workbench_nav.dart';

/// 消息 → 待处理的**批量删除**。
///
/// ## 为什么单独一个文件
///
/// 消息与安排的批量删除**语义相反**，必须各自钉死：
/// - 清单的 [ArrangementStore.recycleAll] 删的是**安排**：消息派生记录与消息
///   **同一行一起**进回收站；
/// - 消息页的单条删除（[ArrangementStore.moveToRecycle]）**只动消息**，
///   关联安排保持原样。
///
/// 所以这里既测界面（选择、确认、结果提示），也测数据层
/// （[ArrangementStore.recycleMessages]）——最怕的是界面看起来对、
/// 数据却按清单那套语义走，把用户的安排一起弄没了。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => fixedNow);
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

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

  /// 卡片左侧的勾选框（key 用消息 id）。
  Finder checkBoxOf(String messageId) =>
      find.byKey(ValueKey<String>('batch-check-$messageId'));

  // ---------------------------------------------------------------------------
  // 一、数据层契约
  // ---------------------------------------------------------------------------

  group('数据层：recycleMessages', () {
    test('选中的待处理消息进回收站：关联安排保持原样（单条删除语义）',
        () async {
      final List<Arrangement> pending = store.pendingMessages;
      expect(pending.length, greaterThanOrEqualTo(2));
      final Arrangement target = pending.first;
      final String messageId = target.messageId!;

      // 先把它转成有安排的记录：消息与安排是同一行。
      final Arrangement converted = (await store.convert(
        target.id,
        type: ArrangementType.task,
        title: '由消息转来的安排',
        dueAt: fixedNow.add(const Duration(days: 1)),
      ))!;
      expect(converted.arrangementState, ArrangementState.active);

      final BatchResult result = await store.recycleMessages(<String>[messageId]);

      expect(result.requested, 1);
      expect(result.succeeded, 1);
      expect(result.skipped, 0);

      final Arrangement after = store.byId(target.id)!;
      expect(after.messageState, MessageState.recycle, reason: '消息应进回收站');
      expect(after.recycleSource, RecycleSource.message);
      // **关键**：安排不动。清单那套 recycleAll 会让安排与消息同行进站。
      expect(after.arrangementState, ArrangementState.active,
          reason: '消息页删除消息，关联安排必须保持原样');
      expect(after.isActive, isTrue, reason: '关联安排仍在清单里');
    });

    test('不存在的消息 id 记为 skipped，不会新建任何记录', () async {
      final int before = store.recycled.length;

      final BatchResult result =
          await store.recycleMessages(<String>['not-exist-id']);

      expect(result.requested, 1);
      expect(result.succeeded, 0);
      expect(result.skipped, 1);
      expect(store.recycled.length, before);
    });

    test('已经在回收站里的再删一次：幂等跳过，不刷新保留期', () async {
      final String messageId = store.pendingMessages.first.messageId!;
      await store.recycleMessages(<String>[messageId]);
      final DateTime? deletedAt = store.recycled.first.deletedAt;

      final BatchResult again = await store.recycleMessages(<String>[messageId]);

      expect(again.succeeded, 0);
      expect(again.skipped, 1);
      expect(store.recycled.first.deletedAt, deletedAt,
          reason: '重复删不能偷偷把 7 天倒计时续上');
    });

    test('写库失败：抛异常、内存与库都不变（不半成功）', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo, seedIfEmpty: <Arrangement>[
        Arrangement(
          id: 'f1',
          messageId: 'f1',
          originalText: '原文 f1',
          messageState: MessageState.pending,
          arrangementState: ArrangementState.none,
        ),
        Arrangement(
          id: 'f2',
          messageId: 'f2',
          originalText: '原文 f2',
          messageState: MessageState.pending,
          arrangementState: ArrangementState.none,
        ),
      ]);
      repo.failWrites = true;

      await expectLater(
        store.recycleMessages(<String>['f1', 'f2']),
        throwsA(isA<LocalWriteException>()),
      );

      expect(store.byId('f1')!.messageState, MessageState.pending);
      expect(store.byId('f2')!.messageState, MessageState.pending);
      expect((await repo.findById('f1'))!.messageState, MessageState.pending);
      store.detachRepositoryForTest();
    });

    test('与清单的 recycleAll 语义不同：删安排才会让消息同行进站', () async {
      final Arrangement target = store.pendingMessages.first;
      final String messageId = target.messageId!;
      await store.convert(
        target.id,
        type: ArrangementType.task,
        title: '转成安排',
        dueAt: fixedNow.add(const Duration(days: 1)),
      );

      // 消息批量删除：只动消息。
      await store.recycleMessages(<String>[messageId]);
      expect(store.byId(target.id)!.arrangementState, ArrangementState.active);

      // 清单批量删除：安排与消息同一行进站（这是另一套语义，别混用）。
      // recycleAll 只处理**有效安排**，所以先把它转成安排。
      final Arrangement other = store.pendingMessages.first;
      await store.convert(
        other.id,
        type: ArrangementType.task,
        title: '转成安排',
        dueAt: fixedNow.add(const Duration(days: 1)),
      );
      await store.recycleAll(<String>[other.id]);
      expect(store.byId(other.id)!.arrangementState, ArrangementState.deleted,
          reason: '清单那套会把安排一起送走');
      expect(store.byId(other.id)!.recycleSource, RecycleSource.checklist);
    });
  });

  // ---------------------------------------------------------------------------
  // 二、界面：选择模式
  // ---------------------------------------------------------------------------

  group('界面：选择模式', () {
    testWidgets('进入与退出选择模式：工具条出现再消失，数据不变',
        (WidgetTester tester) async {
      await openInbox(tester);
      final int pendingBefore = store.pendingMessages.length;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      expect(find.text('已选择 0 条'), findsOneWidget);

      await tester.tap(find.byTooltip('退出批量模式'));
      await settle(tester);
      expect(find.text('已选择 0 条'), findsNothing);
      expect(store.pendingMessages.length, pendingBefore,
          reason: '进出选择模式不改任何数据');
    });

    testWidgets('单选与取消选择：计数跟着变', (WidgetTester tester) async {
      await openInbox(tester);
      final String messageId = store.pendingMessages.first.messageId!;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);

      await tester.tap(checkBoxOf(messageId));
      await settle(tester);
      expect(find.text('已选择 1 条'), findsOneWidget);

      await tester.tap(checkBoxOf(messageId));
      await settle(tester);
      expect(find.text('已选择 0 条'), findsOneWidget);
    });

    testWidgets('全选当前结果 / 取消全选', (WidgetTester tester) async {
      await openInbox(tester);
      final int visible = store.pendingMessages.length;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);

      await tester.tap(find.text('全选当前结果'));
      await settle(tester);
      expect(find.text('已选择 $visible 条'), findsOneWidget);

      await tester.tap(find.text('取消全选'));
      await settle(tester);
      expect(find.text('已选择 0 条'), findsOneWidget);
    });

    testWidgets('没选中任何消息时，批量删除按钮不可点', (WidgetTester tester) async {
      await openInbox(tester);

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);

      final PrimaryButton button = tester.widget<PrimaryButton>(
        find.widgetWithText(PrimaryButton, '批量删除'),
      );
      expect(button.onPressed, isNull, reason: '没选中就不该能点');

      // 点了也不会弹确认框。
      await tester.tap(find.widgetWithText(PrimaryButton, '批量删除'),
          warnIfMissed: false);
      await settle(tester);
      expect(find.textContaining('删除选中的'), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // 三、界面：确认与执行
  // ---------------------------------------------------------------------------

  group('界面：批量删除', () {
    testWidgets('取消确认：数据不变，选择状态保留', (WidgetTester tester) async {
      await openInbox(tester);
      final String messageId = store.pendingMessages.first.messageId!;
      final int pendingBefore = store.pendingMessages.length;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      await tester.tap(checkBoxOf(messageId));
      await settle(tester);

      await tester.tap(find.widgetWithText(PrimaryButton, '批量删除（1 条）'));
      await settle(tester);
      expect(find.text('删除选中的 1 条消息？'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await settle(tester);

      expect(store.pendingMessages.length, pendingBefore, reason: '数据不能变');
      expect(find.text('已选择 1 条'), findsOneWidget,
          reason: '取消确认后应保留当前选择状态');
    });

    testWidgets('确认后：只有选中的待处理消息进回收站',
        (WidgetTester tester) async {
      await openInbox(tester);
      final List<Arrangement> pending = store.pendingMessages;
      final Arrangement target = pending.first;
      final String messageId = target.messageId!;
      final int pendingBefore = pending.length;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      await tester.tap(checkBoxOf(messageId));
      await settle(tester);

      await tester.tap(find.widgetWithText(PrimaryButton, '批量删除（1 条）'));
      await settle(tester);
      await tester.tap(find.text('删除 1 条'));
      await settle(tester);

      // 选中的那条进回收站。
      expect(store.byId(target.id)!.messageState, MessageState.recycle);
      expect(store.pendingMessages.length, pendingBefore - 1);
      // 没选中的还在待处理。
      for (final Arrangement other in pending.skip(1)) {
        expect(store.byId(other.id)!.messageState, MessageState.pending,
            reason: '未选中的消息不受影响');
      }
      // 已处理的消息不受影响。
      for (final Arrangement processed in store.processedMessages) {
        expect(store.byId(processed.id)!.messageState, MessageState.processed,
            reason: '已处理消息不在批量操作范围内');
      }
      // 成功后退出选择模式。
      expect(find.text('已选择 1 条'), findsNothing);
    });

    testWidgets('搜索后不可见的选中项被清掉，不会误删',
        (WidgetTester tester) async {
      await openInbox(tester);
      final List<Arrangement> pending = store.pendingMessages;
      final Arrangement target = pending.first;
      final String messageId = target.messageId!;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      await tester.tap(checkBoxOf(messageId));
      await settle(tester);
      expect(find.text('已选择 1 条'), findsOneWidget);

      // 搜一个匹配不到的结果：这条消息不可见了，选中必须被清掉。
      await tester.drag(
        pageScrollableOf(InboxPage),
        const Offset(0, 3000),
        warnIfMissed: false,
      );
      await settle(tester);
      await tester.enterText(find.byType(TextField).first, 'zzz-匹配不到-zzz');
      await settle(tester);

      expect(find.text('已选择 0 条'), findsOneWidget,
          reason: '不可见的选中项必须被清掉，不能暗中删掉');
      expect(store.byId(target.id)!.messageState, MessageState.pending,
          reason: '不可见的消息一条都不能被删');
    });

    testWidgets('确认前状态变化：那条已被别处删掉，如实报告跳过了几条',
        (WidgetTester tester) async {
      await openInbox(tester);
      final Arrangement target = store.pendingMessages.first;
      final String messageId = target.messageId!;

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      await tester.tap(checkBoxOf(messageId));
      await settle(tester);

      // 选完之后、确认之前，这条消息被别处删掉了。
      await store.moveToRecycle(messageId);

      await tester.tap(find.widgetWithText(PrimaryButton, '批量删除（1 条）'));
      await settle(tester);
      await tester.tap(find.text('删除 1 条'));
      await settle(tester);

      expect(
        find.textContaining('已跳过'),
        findsOneWidget,
        reason: '实际成功 0 条、跳过 1 条，必须如实说，不能显示"已删除 1 条"',
      );
      expect(find.textContaining('已将 1 条消息移入回收站'), findsNothing);
    });

    testWidgets('批量进行中：按钮禁用，重复点击不会重复执行',
        (WidgetTester tester) async {
      await openInbox(tester);
      final Arrangement target = store.pendingMessages.first;
      final String messageId = target.messageId!;
      final String recordId = target.id;

      // App 起好后把仓储换成"提交要等放行"的替身：内存数据不变（替身先装上
      // 当前记录），只是把写盘卡在中间，"批量进行中"这个窗口就固定住了。
      final GatedArrangementRepository repo = GatedArrangementRepository();
      repo.gate = Completer<void>();
      // 兜底：即使本用例中途失败，也把闸门放掉，
      // 不让后面的用例卡在这个还没提交的事务上。
      addTearDown(() {
        if (!(repo.gate?.isCompleted ?? true)) {
          repo.gate!.complete();
        }
        store.detachRepositoryForTest();
      });
      repo.rows.addEntries(
        store.pendingMessages.map((Arrangement a) => MapEntry<String, Arrangement>(a.id, a)),
      );
      await store.loadFromRepository(repo, seedIfEmpty: null);
      await settle(tester);

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);
      await tester.tap(checkBoxOf(messageId));
      await settle(tester);

      await tester.tap(find.widgetWithText(PrimaryButton, '批量删除（1 条）'));
      await settle(tester);
      await tester.tap(find.text('删除 1 条'));
      // 写入被仓储卡住：此刻界面处于"批量进行中"。
      await tester.pump();

      final PrimaryButton busyButton = tester.widget<PrimaryButton>(
        find.widgetWithText(PrimaryButton, '批量删除（1 条）'),
      );
      expect(busyButton.onPressed, isNull, reason: '进行中必须禁用，防重复点击');
      expect(find.byTooltip('退出批量模式'), findsOneWidget);

      // 再点一次：不会产生第二次执行。
      await tester.tap(
        find.widgetWithText(PrimaryButton, '批量删除（1 条）'),
        warnIfMissed: false,
      );
      await tester.pump();

      repo.gate!.complete();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));

      expect(store.byId(recordId)!.messageState, MessageState.recycle);
      expect(repo.commits, 1, reason: '重复点击不能提交两次');
    });

    testWidgets('小屏 + 放大字体：批量入口可见、不溢出', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(1.35),
          ),
          child: const TaskFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      await openWorkbenchTab(tester, '消息');
      await settle(tester);

      expect(find.byTooltip('批量选择'), findsOneWidget);
      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);

      expect(find.text('已选择 0 条'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '不允许 RenderFlex overflow');
    });
  });

  // ---------------------------------------------------------------------------
  // 四、回收站：批量删掉的能按现有规则恢复
  // ---------------------------------------------------------------------------

  group('回收站：批量删除后能恢复', () {
    test('恢复一条批量删除的消息：按现有恢复规则回到待处理', () async {
      final Arrangement target = store.pendingMessages.first;
      final String messageId = target.messageId!;

      final BatchResult result =
          await store.recycleMessages(<String>[messageId]);
      expect(result.succeeded, 1);
      expect(store.byId(target.id)!.messageState, MessageState.recycle);

      // 走**现有的**恢复入口（回收站页面用的就是它）：
      // 没有安排的消息恢复时要选类型与名称——恢复即"恢复到清单"。
      final Arrangement? restored = await store.restoreFromRecycle(
        messageId,
        type: ArrangementType.task,
        title: '恢复出来的安排',
        dueAt: fixedNow.add(const Duration(days: 1)),
      );
      expect(restored, isNotNull, reason: '回收站里应当能恢复这条消息');
      final Arrangement after = store.byId(target.id)!;
      expect(after.messageState, MessageState.processed,
          reason: '恢复后消息回到已处理，并挂上一条有效安排');
      expect(after.arrangementState, ArrangementState.active);
      expect(after.deletedAt, isNull, reason: '恢复后不再算回收站记录');
    });
  });

  // ---------------------------------------------------------------------------
  // 五、界面只操作待处理消息
  // ---------------------------------------------------------------------------

  group('界面：只作用在待处理消息上', () {
    testWidgets('已处理消息不出现在选择范围里', (WidgetTester tester) async {
      await openInbox(tester);
      final List<String> processedIds = store.processedMessages
          .map((Arrangement a) => a.messageId)
          .whereType<String>()
          .toList();

      await tester.tap(find.byTooltip('批量选择'));
      await settle(tester);

      for (final String id in processedIds) {
        expect(checkBoxOf(id), findsNothing,
            reason: '已处理消息不能被选中');
      }
      expect(find.byType(InboxMessageCard), findsWidgets);
    });
  });
}
