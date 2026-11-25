import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';

/// V2.9.8 验收修复：撤销编辑不能覆盖后续改动。
///
/// 用户点名的场景全部在这里：完成态、日历改时间、再次编辑、消息回收站 /
/// 永久删除、安排已删除、写库失败、排队的修改与撤销。
///
/// 策略（与 store 实现一致）：
/// - **安全合并**：只有当前记录与「这次编辑保存后的快照」逐字段一致，
///   才把编辑前快照整条写回；
/// - **拒绝撤销**：任何后续改动都让当前状态偏离基线，一律 conflict，
///   一个字节都不写，提示「内容已发生变化，本次编辑无法安全撤销」；
/// - **不复活**：记录已删 / 不存在返回 missing，不新建不恢复。
///
/// 这些是员工执行的自动化测试，不是验收方独立复现，也不替代物理真机。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 24, 10, 0);
  late FailingArrangementRepository repo;

  setUp(() async {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    repo = FailingArrangementRepository();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    AttachmentService.detachRuntimeForTest();
    await store.loadFromRepository(
      repo,
      seedIfEmpty: ArrangementStore.buildInitialSeed(),
    );
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    store.detachRepositoryForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    AttachmentService.detachRuntimeForTest();
  });

  /// 造一条手动任务（无消息来源），编辑它，返回 before / saved 两个快照。
  Future<({Arrangement before, Arrangement saved})> editManualTask() async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '原始标题',
      dueAt: DateTime(2026, 11, 26, 9),
      durationMinutes: 120,
      note: '原始备注',
    );
    final Arrangement before = store.byId(created.id)!;
    final bool ok = await store.updateArrangement(
      created.id,
      type: ArrangementType.personal,
      title: '编辑后标题',
      dueAt: DateTime(2026, 11, 27, 15),
      note: '编辑后备注',
    );
    expect(ok, isTrue);
    return (before: before, saved: store.byId(created.id)!);
  }

  // ---------------------------------------------------------------------------
  // 1. 编辑后立即撤销：原字段正确恢复
  // ---------------------------------------------------------------------------
  test('1. 编辑后立即撤销：类型/名称/时间/备注恢复到编辑前', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    expect(saved.arrangementTitle, '编辑后标题');

    expect(await store.undoEdit(before: before, saved: saved), UndoResult.done);

    final Arrangement current = store.byId(before.id)!;
    expect(current.arrangementType, before.arrangementType);
    expect(current.arrangementTitle, before.arrangementTitle);
    expect(current.dueAt, before.dueAt);
    expect(current.durationMinutes, before.durationMinutes);
    expect(current.note, before.note);
    expect(store.all.where((Arrangement a) => a.id == before.id).length, 1);
    // 库里也确实写回去了，而不只是内存。
    expect(repo.rows[before.id]!.arrangementTitle, before.arrangementTitle);
  });

  // ---------------------------------------------------------------------------
  // 2. 编辑后标记完成，再撤销：不能把完成状态改回
  // ---------------------------------------------------------------------------
  test('2. 编辑后标记完成再撤销：conflict，完成态与各字段都保持现状', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    expect(await store.toggle(before.id), isTrue);
    expect(store.byId(before.id)!.isCompleted, isTrue);
    final Arrangement afterToggle = store.byId(before.id)!;
    final int commitsBefore = repo.commits;

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);

    final Arrangement current = store.byId(before.id)!;
    expect(current.isCompleted, isTrue, reason: '完成态不能被撤销悄悄改回');
    expect(current.arrangementTitle, afterToggle.arrangementTitle,
        reason: '冲突时连编辑字段也不恢复，一个字节都不写');
    expect(current.arrangementType, afterToggle.arrangementType);
    expect(current.dueAt, afterToggle.dueAt);
    expect(repo.commits, commitsBefore, reason: '冲突不能产生任何写入');
  });

  test('2b. 编辑后取消完成（原本已完成）再撤销：同样 conflict', () async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '已完成任务',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    await store.toggle(created.id); // 置为完成
    final Arrangement before = store.byId(created.id)!;
    await store.updateArrangement(
      created.id,
      type: ArrangementType.task,
      title: '改标题',
      note: '改备注',
    );
    final Arrangement saved = store.byId(created.id)!;
    await store.toggle(created.id); // 取消完成

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);
    expect(store.byId(created.id)!.isCompleted, isFalse);
  });

  // ---------------------------------------------------------------------------
  // 3. 编辑后调整时间 / 再次编辑，再撤销旧编辑：不能覆盖新值
  // ---------------------------------------------------------------------------
  test('3a. 编辑后调整日历时间再撤销：conflict，时间保持新值', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    // 日历拖动最终走 move(id, newStartMinutes)，任务无 startAt 时改 dueAt。
    expect(await store.move(before.id, 19 * 60), isTrue);
    final Arrangement moved = store.byId(before.id)!;
    expect(moved.dueAt, isNot(saved.dueAt));

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);

    final Arrangement current = store.byId(before.id)!;
    expect(current.dueAt, moved.dueAt, reason: '日历新时间不能被旧撤销覆盖');
    expect(current.arrangementTitle, '编辑后标题');
  });

  test('3b. 编辑后再次编辑名称/类型/备注再撤销旧编辑：conflict，内容保持最新', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    expect(
      await store.updateArrangement(
        before.id,
        type: ArrangementType.exam,
        title: '第三次编辑的标题',
        note: '第三次备注',
      ),
      isTrue,
    );
    final Arrangement latest = store.byId(before.id)!;

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);

    final Arrangement current = store.byId(before.id)!;
    expect(current.arrangementTitle, '第三次编辑的标题');
    expect(current.arrangementType, ArrangementType.exam);
    expect(current.note, '第三次备注');
    expect(current.dueAt, latest.dueAt);
  });

  // ---------------------------------------------------------------------------
  // 4. 编辑后关联消息进回收站 / 永久删除，再撤销：不能恢复旧消息状态
  // ---------------------------------------------------------------------------
  Future<({Arrangement before, Arrangement saved, String messageId})>
      editMessageBacked() async {
    final Arrangement? converted = await store.convert(
      'msg-004',
      type: ArrangementType.task,
      title: '消息转来的原任务',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    expect(converted, isNotNull);
    expect(converted!.hasMessage, isTrue);
    final Arrangement before = store.byId(converted.id)!;
    expect(
      await store.updateArrangement(
        converted.id,
        type: ArrangementType.task,
        title: '消息任务被编辑',
        note: '编辑备注',
      ),
      isTrue,
    );
    final Arrangement saved = store.byId(converted.id)!;
    return (before: before, saved: saved, messageId: converted.messageId!);
  }

  test('4a. 编辑后关联消息进回收站再撤销：conflict，消息状态不被恢复', () async {
    final (:Arrangement before, :Arrangement saved, :String messageId) =
        await editMessageBacked();
    expect(await store.moveToRecycle(messageId), isTrue);
    final Arrangement recycled = store.byId(before.id)!;
    expect(recycled.messageState, MessageState.recycle);

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);

    final Arrangement current = store.byId(before.id)!;
    expect(current.messageState, MessageState.recycle,
        reason: '不能把已进回收站的消息悄悄恢复');
    expect(current.deletedAt, recycled.deletedAt);
    expect(current.originalText, recycled.originalText);
  });

  test('4b. 编辑后消息被永久删除再撤销：conflict，不重新附回已删消息', () async {
    final (:Arrangement before, :Arrangement saved, :String messageId) =
        await editMessageBacked();
    expect(await store.purgeMessage(messageId), isTrue);
    // active 安排被保留，但消息字段被 clearMessage 清掉。
    final Arrangement purged = store.byId(before.id)!;
    expect(purged.messageId, isNull);

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);

    final Arrangement current = store.byId(before.id)!;
    expect(current.messageId, isNull, reason: '不能把已永久删除的消息重新挂回');
    expect(current.originalText, '');
    expect(current.origin, isNull);
  });

  // ---------------------------------------------------------------------------
  // 5. 安排已删除时撤销：不复活、不新建
  // ---------------------------------------------------------------------------
  test('5a. 手动安排被物理删除后撤销：missing，不新建', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    final int countBefore = store.all.length;
    expect(await store.removeArrangement(before.id), isTrue);
    expect(store.byId(before.id), isNull);

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.missing);

    expect(store.byId(before.id), isNull, reason: '不能复活已删安排');
    expect(store.all.length, countBefore - 1);
  });

  test('5b. 带消息的安排被删除（标记态）后撤销：missing，不复活', () async {
    final (:Arrangement before, :Arrangement saved, :String messageId) =
        await editMessageBacked();
    expect(await store.removeArrangement(before.id), isTrue);
    final Arrangement deleted = store.byId(before.id)!;
    expect(deleted.arrangementState, ArrangementState.deleted);

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.missing);

    final Arrangement current = store.byId(before.id)!;
    expect(current.arrangementState, ArrangementState.deleted,
        reason: '不能把已删安排复活成 active');
    expect(current.messageState, deleted.messageState);
    // 消息本体仍在，且没有被重新挂上安排。
    expect(store.byId(before.id)!.messageId, messageId);
  });

  // ---------------------------------------------------------------------------
  // 6. 写库失败：内存和数据库都不出现半成功，提示由调用方给
  // ---------------------------------------------------------------------------
  test('6. 撤销时写库失败：内存与库都不变，抛 LocalWriteException', () async {
    final (:Arrangement before, :Arrangement saved) = await editManualTask();
    final Arrangement expectedBeforeWrite = store.byId(before.id)!;
    final Map<String, Arrangement> rowsSnapshot = Map<String, Arrangement>.of(repo.rows);

    repo.failWrites = true;
    expect(
      () => store.undoEdit(before: before, saved: saved),
      throwsA(isA<LocalWriteException>()),
    );
    await Future<void>.delayed(Duration.zero); // 让串行队列排空

    expect(store.byId(before.id)!.arrangementTitle,
        expectedBeforeWrite.arrangementTitle,
        reason: '写失败不能只在内存里恢复');
    expect(repo.rows, equals(rowsSnapshot), reason: '库里不能有半成功');

    repo.failWrites = false;
  });

  // ---------------------------------------------------------------------------
  // 7. 同时排队的修改与撤销：冲突检查发生在正确的串行/写入边界
  // ---------------------------------------------------------------------------
  test('7a. 排队顺序：先编辑保存、再标记完成、最后撤销 → 看到完成态，conflict',
      () async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '排队用',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    final Arrangement before = store.byId(created.id)!;

    // 不 await，三个写操作依次进入同一串行队列。
    final Future<bool> saving = store.updateArrangement(
      created.id,
      type: ArrangementType.task,
      title: '排队后的标题',
      note: '排队备注',
    );
    final Future<bool> toggling = store.toggle(created.id);
    // saved 基线必须是「编辑保存完成后」的快照，所以先等保存。
    await saving;
    final Arrangement saved = store.byId(created.id)!;
    await toggling;

    expect(await store.undoEdit(before: before, saved: saved),
        UndoResult.conflict);
    final Arrangement current = store.byId(created.id)!;
    expect(current.isCompleted, isTrue);
    expect(current.arrangementTitle, '排队后的标题');
  });

  test('7b. 多个写操作排队时，撤销的冲突检查在同一串行边界内看到最新状态',
      () async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '排队用 B',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    final Arrangement before = store.byId(created.id)!;
    // 先做一次编辑并取基线。
    await store.updateArrangement(
      created.id,
      type: ArrangementType.task,
      title: '排队编辑后',
      note: '基线备注',
    );
    final Arrangement saved = store.byId(created.id)!;

    // 不 await：完成写与撤销写依次排进 store 的串行队列。
    // 若冲突判断在页面先做、写入却在队列后做，这里就会误判为可撤销。
    final Future<bool> toggling = store.toggle(created.id);
    final Future<UndoResult> undoing =
        store.undoEdit(before: before, saved: saved);
    await toggling;
    final UndoResult result = await undoing;

    expect(result, UndoResult.conflict,
        reason: '撤销的冲突检查必须发生在队列里、读到完成态之后');
    expect(store.byId(created.id)!.isCompleted, isTrue);
    expect(store.byId(created.id)!.arrangementTitle, '排队编辑后');
  });
}
