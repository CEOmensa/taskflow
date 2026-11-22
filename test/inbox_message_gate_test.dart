import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// V2.7 B3：重复生成保护。
///
/// 一个 `messageId` 最多只能有一条记录、最多只能挂一条有效安排。
/// 下面每一条都对应一个具体的入口，任何一条漏掉，用户就能从某个角落
/// 把已经删掉的安排「复活」，或者给同一个消息建出第二条清单。
void main() {
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => DateTime(2026, 11, 15, 15, 30));
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    store.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  Future<Arrangement> convertMsg(String messageId, {String title = '转化出来的安排'}) async {
    return (await store.convert(
      messageId,
      type: ArrangementType.task,
      title: title,
      dueAt: DateTime(2026, 11, 16, 18),
    ))!;
  }

  void expectSingleRecord(String messageId) {
    expect(
      store.all.where((Arrangement a) => a.messageId == messageId).length,
      1,
      reason: '同一 messageId 必须只有一条记录（B1 底线）',
    );
  }

  group('数据层门禁', () {
    test('已有 active 安排：再次转换返回原记录，不覆盖任何字段', () async {
      final Arrangement first = await convertMsg('msg-007', title: '第一次的名称');
      final Arrangement again = await convertMsg('msg-007', title: '第二次的名称');

      expect(again.id, first.id);
      expect(again.arrangementTitle, '第一次的名称', reason: '不能覆盖用户确认过的字段');
      expect(again.dueAt, DateTime(2026, 11, 16, 18));
      expectSingleRecord('msg-007');
      expect(
        store.arrangements
            .where((Arrangement a) => a.messageId == 'msg-007')
            .length,
        1,
        reason: '清单里也只能有一条',
      );
    });

    test('已有 active 安排：旧入口 addTask(messageId:) 同样不新建、不覆盖', () async {
      await convertMsg('msg-007', title: '原安排');
      final TaskItem? viaLegacy = await store.addTask(
        TaskItem(
          id: 'draft-x',
          title: '绕过 convert 的草稿',
          dueAt: DateTime(2026, 11, 20, 9),
        ),
        messageId: 'msg-007',
      );

      expect(viaLegacy, isNotNull);
      expect(viaLegacy!.title, '原安排', reason: '旧入口也必须幂等');
      expectSingleRecord('msg-007');
    });

    test('processed + deleted：不能直接转换（msg-003 就是这一档）', () async {
      final Arrangement before = store.byMessageId('msg-003')!;
      expect(before.messageState, MessageState.processed);
      expect(before.arrangementState, ArrangementState.deleted);

      final Arrangement? result = await store.convert(
        'msg-003',
        type: ArrangementType.task,
        title: '想复活',
      );
      expect(result, isNull);
      expect(store.byMessageId('msg-003')!.arrangementState,
          ArrangementState.deleted);
      expectSingleRecord('msg-003');
    });

    test('recycle + active：不能直接转换，只能先恢复到清单', () async {
      await convertMsg('msg-002', title: '高数作业');
      await store.moveToRecycle('msg-002');
      expect(store.byMessageId('msg-002')!.messageState, MessageState.recycle);
      expect(store.byMessageId('msg-002')!.arrangementState,
          ArrangementState.active);

      expect(
        await store.convert('msg-002', type: ArrangementType.task, title: '再来一条'),
        isNull,
      );
      expect(store.byMessageId('msg-002')!.arrangementTitle, '高数作业');
      expectSingleRecord('msg-002');

      // 恢复到清单：沿用原安排，不新建、不改名
      final Arrangement? restored = await store.restoreFromRecycle('msg-002');
      expect(restored!.id, 'msg-002');
      expect(restored.arrangementTitle, '高数作业');
      expect(restored.messageState, MessageState.processed);
      expectSingleRecord('msg-002');
    });

    test('recycle + deleted：不能直接转换，只能经回收站恢复', () async {
      await store.moveToRecycle('msg-003');
      final Arrangement recycled = store.byMessageId('msg-003')!;
      expect(recycled.messageState, MessageState.recycle);
      expect(recycled.arrangementState, ArrangementState.deleted);

      expect(
        await store.convert('msg-003', type: ArrangementType.task, title: '复活'),
        isNull,
      );

      // 恢复到清单才会新建一条
      final Arrangement? restored = await store.restoreFromRecycle(
        'msg-003',
        type: ArrangementType.task,
        title: '重新做一条',
      );
      expect(restored!.arrangementTitle, '重新做一条');
      expect(restored.arrangementState, ArrangementState.active);
      expect(restored.messageState, MessageState.processed);
      expectSingleRecord('msg-003');
    });

    test('processed + none：不能重新转成清单（msg-005 是这一档）', () async {
      final Arrangement before = store.byMessageId('msg-005')!;
      expect(before.messageState, MessageState.processed);
      expect(before.arrangementState, ArrangementState.none);

      expect(
        await store.convert('msg-005', type: ArrangementType.task, title: '补一条'),
        isNull,
      );
      expect(store.byMessageId('msg-005')!.arrangementState,
          ArrangementState.none);

      // markProcessed 对这一档是幂等的（重复点不报错、也不改字段）
      expect(await store.markProcessed('msg-005'), isTrue);
      expect(store.byMessageId('msg-005')!.arrangementState,
          ArrangementState.none);
    });

    test('markProcessed 不会降级「已转为清单」的消息', () async {
      await convertMsg('msg-007', title: '已转为清单');
      expect(await store.markProcessed('msg-007'), isFalse);
      final Arrangement after = store.byMessageId('msg-007')!;
      expect(after.arrangementState, ArrangementState.active);
      expect(after.messageState, MessageState.processed);
    });

    test('回收站里的消息不能被 markProcessed 拽回已处理', () async {
      await convertMsg('msg-007');
      await store.moveToRecycle('msg-007');
      expect(await store.markProcessed('msg-007'), isFalse);
      expect(store.byMessageId('msg-007')!.messageState, MessageState.recycle);
    });

    test('手动安排（messageId == null）永远进不了消息域', () async {
      await store.addTask(TaskItem(id: 'manual-1', title: '手动安排'));
      expect(
        store.messages.any((Arrangement a) => a.id == 'manual-1'),
        isFalse,
      );
      expect(
        store.pendingMessages.any((Arrangement a) => a.id == 'manual-1'),
        isFalse,
      );
      expect(
        store.processedMessages.any((Arrangement a) => a.id == 'manual-1'),
        isFalse,
      );
    });

    test('全流程之后：每个 messageId 仍只有一条记录', () async {
      await convertMsg('msg-001');
      await convertMsg('msg-007');
      await store.markProcessed('msg-002');
      await store.moveToRecycle('msg-004');
      await store.undoRecycle('msg-004');
      await store.moveToRecycle('msg-003');
      await store.restoreFromRecycle(
        'msg-003',
        type: ArrangementType.exam,
        title: '重做',
      );

      for (final String id in <String>[
        'msg-001',
        'msg-002',
        'msg-003',
        'msg-004',
        'msg-007',
      ]) {
        expectSingleRecord(id);
      }
    });
  });

  group('界面上的重复生成保护', () {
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

    /// 面板里的元素：卡片上也有一模一样的处理结果标签，
    /// 不限定范围会同时命中两个。
    Finder inSheet(Finder matching) => find.descendant(
          of: find.byType(AppBottomSheet),
          matching: matching,
        );

    Future<void> openProcessed(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.byKey(const Key('inbox-processed-summary')),
        300,
        scrollable: pageScrollableOf(InboxPage),
      );
      await settle(tester);
      await tester.tap(find.byKey(const Key('inbox-processed-summary')));
      await settle(tester);
    }

    testWidgets('已处理且有安排：详情里没有「转为清单」，只有查看与删除',
        (WidgetTester tester) async {
      await convertMsg('msg-002', title: '高数作业要交');
      await openInbox(tester);
      await openProcessed(tester);

      await tester.tap(find.text('高数作业要交'));
      await settle(tester);

      expect(inSheet(find.textContaining('已转为清单')), findsOneWidget);
      expect(inSheet(find.widgetWithText(PrimaryButton, '查看关联安排')),
          findsOneWidget);
      expect(inSheet(find.widgetWithText(SecondaryButton, '删除')),
          findsOneWidget);
      expect(find.text('转为清单'), findsNothing,
          reason: '已处理的卡片与详情都不该再给一次「转为清单」');
    });

    testWidgets('已处理且安排已删除：显示「关联安排已删除」，没有转换入口',
        (WidgetTester tester) async {
      await openInbox(tester);
      await openProcessed(tester);

      // msg-003：种子数据里「标了已转化但任务不存在」
      await tester.tap(find.text('实验小组：周六早上九点实验室集合'));
      await settle(tester);

      expect(inSheet(find.text('关联安排已删除')), findsOneWidget);
      expect(find.text('转为清单'), findsNothing);
      expect(find.text('查看关联安排'), findsNothing);
      expect(inSheet(find.widgetWithText(SecondaryButton, '删除')),
          findsOneWidget);
    });

    testWidgets('已转化为已处理：详情说明不进入清单，也没有转换入口',
        (WidgetTester tester) async {
      await openInbox(tester);
      await openProcessed(tester);

      await tester.tap(find.text('记一笔：买电路实验用的面包板'));
      await settle(tester);

      expect(inSheet(find.text('已转化为已处理')), findsOneWidget);
      expect(find.text('转为清单'), findsNothing);
    });
  });
}
