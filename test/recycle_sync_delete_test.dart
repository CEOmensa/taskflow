import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';
import 'support/fake_arrangement_repository.dart';

/// V2.11：清单左滑删除 → 回收站；关联消息同步；恢复 / 永久删除成对处理。
///
/// 这里先写规则再改实现。所有用例都跑在纯内存模式下——语义与落库模式
/// 相同（`ArrangementStore` 的 write-through 对两者一视同仁），只有失败
/// 那两条显式接 [FailingArrangementRepository]。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 25, 10);
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => fixedNow);
    store.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    store.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  /// 造一条手动安排（消息来源为空）。
  Future<Arrangement> manual({
    required String id,
    ArrangementType type = ArrangementType.task,
    bool completed = false,
  }) async {
    final Arrangement a = (await store.createArrangement(
      type: type,
      title: id,
      id: id,
      dueAt: fixedNow.add(const Duration(days: 1)),
      durationMinutes: 45,
      note: '手动备注',
    ));
    if (completed) {
      await store.toggle(id);
    }
    return a;
  }

  /// 造一条从消息转来的安排，返回落库后的完整记录。
  Future<Arrangement> fromMessage(String id, ArrangementType type) async {
    return (await store.convert(
      id,
      type: type,
      title: '来自 $id 的安排',
      dueAt: fixedNow.add(const Duration(days: 2)),
      durationMinutes: 60,
      note: '原备注',
    ))!;
  }

  // ---------------------------------------------------------------------------
  // ① 手动安排：能进回收站、能恢复、完成态不变
  // ---------------------------------------------------------------------------

  test('手动任务删除后进入回收站，完成态不变，不在清单里', () async {
    final Arrangement created = await manual(id: 'manual-1', completed: true);
    final int total = store.all.length;

    final removed = await store.recycleArrangementSnapshot(created.id);

    expect(removed, isNotNull);
    expect(store.byId(created.id)!.isActive, isFalse, reason: '从清单消失');
    expect(store.recycled, hasLength(1), reason: '手动安排也必须进回收站');
    expect(store.recycled.single.id, created.id);
    expect(store.recycled.single.isCompleted, isTrue,
        reason: '删除不改变原来的完成状态');
    expect(store.recycled.single.arrangementType, ArrangementType.task);
    expect(store.recycled.single.recycleSource, RecycleSource.checklist);
    expect(store.all.length, total, reason: '回收是改状态，不新增记录');
  });

  test('手动考试 / 个人安排同样可进回收站、原样恢复', () async {
    for (final ArrangementType type in <ArrangementType>[
      ArrangementType.exam,
      ArrangementType.personal,
    ]) {
      final String id = 'manual-${type.name}';
      await manual(id: id, type: type);
      await store.recycleArrangementSnapshot(id);
      expect(store.recycled.single.arrangementType, type);

      expect(await store.restoreRecycledArrangement(id), isTrue);
      final Arrangement back = store.byId(id)!;
      expect(back.isActive, isTrue);
      expect(back.arrangementType, type, reason: '恢复不能退化成任务');
      expect(back.arrangementTitle, id);
      expect(back.durationMinutes, 45);
      expect(back.recycleSource, isNull, reason: '恢复后不再是回收项');
      await store.recycleArrangementSnapshot(id); // 清场，下一轮只剩一条
      await store.purgeRecycledArrangement(id);
    }
    expect(store.recycled, isEmpty);
  });

  // ---------------------------------------------------------------------------
  // ② 消息派生：一起进、只显示一条、一起恢复
  // ---------------------------------------------------------------------------

  test('消息派生安排删除：清单和消息列表都消失，回收站只有一条关联记录', () async {
    const String id = 'msg-002';
    final Arrangement before = await fromMessage(id, ArrangementType.task);
    final int total = store.all.length;

    await store.recycleArrangementSnapshot(id);

    final Arrangement recycled = store.byId(id)!;
    expect(recycled.isActive, isFalse, reason: '清单里不再显示');
    expect(recycled.messageState, MessageState.recycle, reason: '原消息同步进回收站');
    expect(store.pendingMessages.any((Arrangement a) => a.id == id), isFalse);
    expect(store.processedMessages.any((Arrangement a) => a.id == id), isFalse);
    expect(store.recycled.where((Arrangement a) => a.messageId == id), hasLength(1),
        reason: '回收站只显示一条，不是安排一条 + 消息一条');
    expect(store.all.length, total, reason: '没有新建第二条记录');
    expect(recycled.originalText, before.originalText, reason: '原文保留');
    expect(recycled.origin, before.origin, reason: '来源保留');
    expect(recycled.arrangementTitle, before.arrangementTitle);
  });

  test('恢复关联记录：两侧一起回来，类型 / 时间 / 完成态 / 原文 / 来源一处不丢',
      () async {
    const String id = 'msg-002';
    await fromMessage(id, ArrangementType.exam);
    await store.toggle(id); // 先标完成，删除不能把它改回待完成
    final Arrangement completed = store.byId(id)!;
    final int total = store.all.length;

    await store.recycleArrangementSnapshot(id);
    expect(await store.restoreRecycledArrangement(id), isTrue);

    final Arrangement back = store.byId(id)!;
    expect(store.all.length, total, reason: '恢复是复用原记录，不是新建');
    expect(back.isActive, isTrue);
    expect(back.messageState, MessageState.processed, reason: '原消息回到已处理');
    expect(back.arrangementType, ArrangementType.exam);
    expect(back.isCompleted, isTrue, reason: '完成态原样保留');
    expect(back.dueAt, completed.dueAt);
    expect(back.durationMinutes, completed.durationMinutes);
    expect(back.originalText, completed.originalText);
    expect(back.origin, completed.origin);
    expect(back.deletedAt, isNull);
    expect(store.recycled, isEmpty);
    expect(
      store.all.where((Arrangement a) => a.messageId == id),
      hasLength(1),
      reason: '一个 messageId 始终只能有一条',
    );
  });

  test('关联安排来自消息时，完成态为false也不会被恢复成true', () async {
    const String id = 'msg-004';
    await fromMessage(id, ArrangementType.personal);
    await store.recycleArrangementSnapshot(id);
    await store.restoreRecycledArrangement(id);
    expect(store.byId(id)!.isCompleted, isFalse);
  });

  // ---------------------------------------------------------------------------
  // ③ 撤销 / 永久删除
  // ---------------------------------------------------------------------------

  test('提示条撤销：整条快照原样回库，不新建、不丢后续字段', () async {
    const String id = 'msg-007';
    final Arrangement before = await fromMessage(id, ArrangementType.task);
    final int total = store.all.length;

    final removed = await store.recycleArrangementSnapshot(id);
    expect(removed, isNotNull);
    expect(await store.undoRecycledArrangement(removed!.snapshot, index: removed.index),
        isTrue);

    final Arrangement back = store.byId(id)!;
    expect(store.all.length, total);
    expect(back.messageState, MessageState.processed);
    expect(back.arrangementState, ArrangementState.active);
    expect(back.arrangementTitle, before.arrangementTitle);
    expect(back.deletedAt, isNull);
    expect(store.recycled, isEmpty);
  });

  test('永久删除关联回收项：安排与原消息一起消失，其他记录不受影响', () async {
    const String id = 'msg-002';
    await fromMessage(id, ArrangementType.task);
    await manual(id: 'manual-keep');
    final Arrangement other = store.byId('msg-005')!;

    await store.recycleArrangementSnapshot(id);
    expect(await store.purgeRecycledArrangement(id), isTrue);

    expect(store.byId(id), isNull, reason: '安排没了');
    expect(store.byMessageId(id), isNull, reason: '原消息也没了');
    expect(store.byId('manual-keep'), isNotNull, reason: '其他安排不受影响');
    expect(store.byId(other.id)!.arrangementTitle, other.arrangementTitle,
        reason: '其他记录字段不变');
  });

  test('永久删除手动安排：只删这一条，回收站其余记录保留', () async {
    await manual(id: 'manual-a');
    await manual(id: 'manual-b');
    await store.recycleArrangementSnapshot('manual-a');
    await store.recycleArrangementSnapshot('manual-b');

    expect(await store.purgeRecycledArrangement('manual-a'), isTrue);
    expect(store.byId('manual-a'), isNull);
    expect(store.recycled.map((Arrangement a) => a.id), <String>['manual-b']);
  });

  // ---------------------------------------------------------------------------
  // ④ 消息页规则：单独删消息不动安排
  // ---------------------------------------------------------------------------

  test('消息页单独删除消息：安排继续有效，7 天期限，安排不算回收', () async {
    const String id = 'msg-002';
    await fromMessage(id, ArrangementType.task);
    final int total = store.all.length;

    expect(await store.moveToRecycle(id, now: fixedNow), isTrue);

    final Arrangement a = store.byId(id)!;
    expect(a.arrangementState, ArrangementState.active, reason: '安排继续保留');
    expect(a.recycleSource, RecycleSource.message);
    expect(store.confirmedArrangements.any((Arrangement x) => x.id == id), isTrue);
    expect(store.all.length, total);
  });

  test('消息页删除的撤销：回到删除前状态，不新建记录', () async {
    const String id = 'msg-004';
    await fromMessage(id, ArrangementType.task);
    final int total = store.all.length;
    await store.moveToRecycle(id, now: fixedNow);
    expect(await store.undoRecycle(id), isTrue);
    expect(store.byId(id)!.messageState, MessageState.processed);
    expect(store.byId(id)!.recycleSource, isNull);
    expect(store.all.length, total);
  });

  // ---------------------------------------------------------------------------
  // ⑤ 期限与历史数据
  // ---------------------------------------------------------------------------

  test('项目三 D1：清单删除与消息页删除统一保留 7 天', () async {
    await manual(id: 'manual-7');
    await fromMessage('msg-004', ArrangementType.task);
    await store.recycleArrangementSnapshot(
      'manual-7',
      now: fixedNow.subtract(const Duration(days: 6)),
    );
    await store.moveToRecycle(
      'msg-004',
      now: fixedNow.subtract(const Duration(days: 8)),
    );

    expect(store.byId('manual-7')!.recycleRetentionDays, 7);
    expect(
      store.byId('manual-7')!.isExpired(fixedNow),
      isFalse,
      reason: '清单侧 6 天未满 7 天，不能清掉',
    );
    expect(
      store.byId('msg-004')!.isExpired(fixedNow),
      isTrue,
      reason: '消息页删除 8 天已过 7 天',
    );

    final int removed = await store.purgeExpired(now: fixedNow);
    expect(removed, 1);
    expect(store.byId('manual-7'), isNotNull, reason: '清单回收项还在');
    // msg-004 是消息页删除、安排仍 active：过期后只解绑消息，安排保留。
    expect(store.byId('msg-004'), isNotNull);
    expect(store.byId('msg-004')!.hasMessage, isFalse);
  });

  test('清单删除满 7 天：整条连同关联消息一起清掉', () async {
    await fromMessage('msg-002', ArrangementType.task);
    await store.recycleArrangementSnapshot(
      'msg-002',
      now: fixedNow.subtract(const Duration(days: 7)),
    );
    expect(await store.purgeExpired(now: fixedNow), 1);
    expect(store.byId('msg-002'), isNull);
    expect(store.byMessageId('msg-002'), isNull);
  });

  test('历史删除状态不猜测、不自动清理', () async {
    // v2 库里进回收站的消息没有 recycle_source，迁移后落 legacy。
    final Arrangement legacy = Arrangement(
      id: 'legacy-1',
      messageId: 'legacy-1',
      messageState: MessageState.recycle,
      arrangementState: ArrangementState.deleted,
      deletedAt: fixedNow.subtract(const Duration(days: 90)),
      recycleSource: RecycleSource.legacy,
    );
    await store.add(legacy);

    expect(legacy.isExpired(fixedNow), isFalse,
        reason: '来源未知的历史项不能靠猜 7 天或 30 天自动清除');
    expect(await store.purgeExpired(now: fixedNow), 0);
    expect(store.byId('legacy-1'), isNotNull);
    // 用户手动永久删除仍然可用。
    expect(await store.purgeRecycledArrangement('legacy-1'), isTrue);
  });

  // ---------------------------------------------------------------------------
  // ⑥ 写入失败：一处失败，两侧都保持原状
  // ---------------------------------------------------------------------------

  test('删除写库失败：抛异常，内存与库都不出现半删除', () async {
    final FailingArrangementRepository repository = FailingArrangementRepository();
    final Arrangement seed = Arrangement(
      id: 'msg-fail',
      messageId: 'msg-fail',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
      arrangementType: ArrangementType.task,
      arrangementTitle: '写失败也不能丢',
      origin: const MessageOrigin(app: MessageSource.wechat),
    );
    repository.rows[seed.id] = seed;
    await store.loadFromRepository(repository);

    repository.failWrites = true;
    await expectLater(
      store.recycleArrangementSnapshot('msg-fail'),
      throwsA(isA<LocalWriteException>()),
    );

    expect(store.byId('msg-fail')!.arrangementState, ArrangementState.active);
    expect(store.byId('msg-fail')!.messageState, MessageState.processed);
    expect(store.recycled, isEmpty);
    expect(repository.rows['msg-fail']!.arrangementState, ArrangementState.active);

    store.detachRepositoryForTest();
  });

  test('恢复写库失败：回收站里的记录保持原样，不提示成功', () async {
    final FailingArrangementRepository repository = FailingArrangementRepository();
    final Arrangement seed = Arrangement(
      id: 'manual-fail',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
      arrangementType: ArrangementType.task,
      arrangementTitle: '待恢复',
    );
    await store.loadFromRepository(repository, seedIfEmpty: <Arrangement>[seed]);
    await store.recycleArrangementSnapshot('manual-fail');
    repository.failWrites = true;

    await expectLater(
      store.restoreRecycledArrangement('manual-fail'),
      throwsA(isA<LocalWriteException>()),
    );
    expect(store.byId('manual-fail')!.isRecycled, isTrue);
    expect(store.byId('manual-fail')!.isActive, isFalse);
    expect(repository.rows['manual-fail']!.isRecycled, isTrue);

    store.detachRepositoryForTest();
  });
}
