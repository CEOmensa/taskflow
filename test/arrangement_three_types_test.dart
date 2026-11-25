import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// B4 数据层：三类安排（考试 / 任务 / 个人安排）在中央 Store 里必须**平权**。
///
/// 这一组测试盯的是「清单页不再只认任务」这件事的地基：
/// - 三类都能建、都能改（含改类型）、都能勾完成、都能删、都能撤销；
/// - 撤销之后类型与来源一个都不能丢；
/// - 消息派生的安排删掉后，原消息仍留在已处理里，显示「关联安排已删除」。
/// 全局唯一数据源的简写（必须写在顶层，函数体里不能声明 getter）。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    ArrangementStore.instance.resetForTest();
  });

  test('三类都能手动创建，且绝不混进消息域', () async {
    for (final ArrangementType type in ArrangementType.values) {
      final Arrangement created = await store.createArrangement(
        type: type,
        title: '测试·${type.label}',
        dueAt: DateTime(2026, 11, 17, 9),
        durationMinutes: 60,
      );
      expect(created.isActive, isTrue, reason: '新建的安排必须立刻进清单');
      expect(created.isManual, isTrue, reason: '手动安排不能带 messageId');
      expect(created.arrangementType, type);
      expect(created.arrangementTitle, '测试·${type.label}');
      expect(created.messageState, MessageState.processed);
    }

    expect(
      store.arrangements.where((a) => a.id.startsWith('manual-')),
      hasLength(3),
      reason: '三类各建一条，主键不能互相覆盖',
    );

    // 消息域只认 messageId != null：手动安排一条都不能漏进来。
    for (final Arrangement message in store.messages) {
      expect(message.hasMessage, isTrue);
    }
    expect(store.pendingMessages.where((a) => a.isManual), isEmpty);
    expect(store.processedMessages.where((a) => a.isManual), isEmpty);
  });

  test('同一微秒连建两条：第二个 id 自动加后缀，不覆盖第一条', () async {
    final Arrangement first =
        await store.createArrangement(type: ArrangementType.task, title: '第一条');
    final Arrangement second =
        await store.createArrangement(type: ArrangementType.task, title: '第二条');

    expect(second.id, isNot(first.id));
    final List<String> titles = store.arrangements
        .where((a) => a.id == first.id || a.id == second.id)
        .map((a) => a.arrangementTitle ?? '')
        .toList();
    expect(titles, containsAll(<String>['第一条', '第二条']));
  });

  test('编辑：三类字段都能改，且允许改类型', () async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '原任务',
      dueAt: DateTime(2026, 11, 17, 9),
    );

    final bool ok = await store.updateArrangement(
      created.id,
      type: ArrangementType.exam,
      title: '其实是考试',
      dueAt: DateTime(2026, 11, 18, 14),
      dueHasTime: true,
      durationMinutes: 120,
      note: '闭卷',
    );
    expect(ok, isTrue);

    final Arrangement updated = store.byId(created.id)!;
    expect(updated.arrangementType, ArrangementType.exam);
    expect(updated.arrangementTitle, '其实是考试');
    expect(updated.dueAt, DateTime(2026, 11, 18, 14));
    expect(updated.durationMinutes, 120);
    expect(updated.note, '闭卷');
    expect(updated.id, created.id, reason: '编辑是改这一条，不是删了重建');
    // B6：历史「学习计划」那个字段已经删除，类型只有一个来源。
  });

  test('编辑：清空时间与耗时是真的清空，不是回到默认值', () async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.personal,
      title: '班会',
      dueAt: DateTime(2026, 11, 17, 19),
      durationMinutes: 90,
    );

    expect(
      await store.updateArrangement(
        created.id,
        type: ArrangementType.personal,
        title: '班会',
      ),
      isTrue,
    );

    final Arrangement updated = store.byId(created.id)!;
    expect(updated.dueAt, isNull);
    expect(updated.durationMinutes, isNull);
  });

  test('三类都能勾完成，且改完成态不影响类型与时间', () async {
    for (final ArrangementType type in ArrangementType.values) {
      final Arrangement created = await store.createArrangement(
        type: type,
        title: '勾选·${type.label}',
        dueAt: DateTime(2026, 11, 17, 9),
      );

      expect(await store.toggle(created.id), isTrue);
      final Arrangement done = store.byId(created.id)!;
      expect(done.isCompleted, isTrue, reason: '${type.label} 也必须能勾完成');
      expect(done.arrangementType, type);
      expect(done.dueAt, DateTime(2026, 11, 17, 9));

      expect(await store.toggle(created.id), isTrue);
      expect(store.byId(created.id)!.isCompleted, isFalse);
    }
  });

  test('删除 + 撤销：三类都原样回来，类型与时间一秒不差', () async {
    for (final ArrangementType type in ArrangementType.values) {
      final Arrangement created = await store.createArrangement(
        type: type,
        title: '删除·${type.label}',
        dueAt: DateTime(2026, 11, 17, 9, 30),
        durationMinutes: 45,
        note: '备注也要回来',
      );

      final ({Arrangement snapshot, int index})? removed =
          await store.removeArrangementSnapshot(created.id);
      expect(removed, isNotNull, reason: '${type.label} 必须能删');
      final Arrangement recycled = store.byId(created.id)!;
      expect(recycled.isActive, isFalse, reason: '从清单消失');
      expect(recycled.isRecycled, isTrue,
          reason: 'V2.11 起手动安排也进回收站，不再物理删除');
      expect(recycled.recycleSource, RecycleSource.checklist);

      expect(
        await store.restoreRemoved(removed!.snapshot, index: removed.index),
        isTrue,
      );
      final Arrangement back = store.byId(created.id)!;
      expect(back.isActive, isTrue);
      expect(back.arrangementType, type, reason: '撤销不能把考试还原成任务');
      expect(back.arrangementTitle, '删除·${type.label}');
      expect(back.dueAt, DateTime(2026, 11, 17, 9, 30));
      expect(back.durationMinutes, 45);
      expect(back.note, '备注也要回来');
    }
  });

  test('消息派生的安排删除后：原消息一起进回收站，撤销后成对复活', () async {
    final Arrangement message = store.pendingMessages.first;
    final Arrangement? converted = await store.convert(
      message.messageId!,
      type: ArrangementType.exam,
      title: '由消息转来的考试',
      dueAt: DateTime(2026, 11, 18, 9),
    );
    expect(converted, isNotNull);

    final ({Arrangement snapshot, int index})? removed =
        await store.removeArrangementSnapshot(converted!.id);
    expect(removed, isNotNull);

    final Arrangement afterRemove = store.byId(converted.id)!;
    expect(afterRemove.arrangementState, ArrangementState.deleted,
        reason: '安排失效，从清单消失');
    expect(afterRemove.messageState, MessageState.recycle,
        reason: 'V2.11 原消息与安排一起进回收站');
    expect(
      store.recycled.map((a) => a.messageId),
      contains(message.messageId),
      reason: '回收站只有一条关联记录',
    );

    expect(await store.restoreRemoved(removed!.snapshot, index: removed.index),
        isTrue);
    final Arrangement afterUndo = store.byId(converted.id)!;
    expect(afterUndo.isActive, isTrue);
    expect(afterUndo.arrangementType, ArrangementType.exam,
        reason: '撤销后类型不能丢');
    expect(afterUndo.messageId, message.messageId,
        reason: '撤销也把消息关联带回来');
  });

  test('清单查询只给 active 三类，回收站与待处理消息都不混进来', () async {
    final List<Arrangement> list = store.arrangements;
    expect(list, isNotEmpty);

    for (final Arrangement a in list) {
      expect(a.isActive, isTrue);
      expect(a.arrangementType, isNotNull);
      expect(a.isRecycled, isFalse);
    }

    // 三类都在（种子数据里本来就有考试、任务、个人安排）。
    expect(list.map((a) => a.arrangementType).toSet(),
        containsAll(ArrangementType.values));
  });

  test('正式安排口径：未确认的 AI 建议不进清单，但仍在日历口径里', () async {
    // 种子里本来就带未确认的 AI 学习计划建议。
    final List<Arrangement> suggestions = store.aiSuggestions;
    expect(suggestions, isNotEmpty, reason: '这条用例需要至少一条未确认的 AI 建议');

    final List<Arrangement> confirmed = store.confirmedArrangements;
    for (final Arrangement a in confirmed) {
      expect(a.isActive, isTrue);
      expect(a.isAiSuggested, isFalse,
          reason: '正式安排里不能有未确认的 AI 建议：模型不能替用户认下待办');
    }
    expect(
      confirmed.map((Arrangement a) => a.id).toSet()
          .intersection(suggestions.map((Arrangement a) => a.id).toSet()),
      isEmpty,
      reason: '两个口径不能重叠',
    );

    // `arrangements` 是日历口径：建议必须留着，否则日历上的虚线块会消失。
    expect(
      store.arrangements.map((Arrangement a) => a.id).toSet(),
      containsAll(suggestions.map((Arrangement a) => a.id)),
      reason: 'AI 建议要留在日历建议区等 B7 处理，不能被一刀切掉',
    );
    expect(
      confirmed.length + suggestions.length,
      store.arrangements.length,
      reason: 'active ≈ 正式 + 建议，不能有第三条路',
    );

    // 三类正式安排都还在（不是把考试 / 个人安排顺手过滤掉了）。
    expect(confirmed.map((Arrangement a) => a.arrangementType).toSet(),
        containsAll(ArrangementType.values));
  });

  test('确认 AI 建议后它才进正式清单（B7 确认动作的数据前提）', () async {
    final Arrangement suggestion = store.aiSuggestions.first;
    expect(store.confirmedArrangements.map((Arrangement a) => a.id),
        isNot(contains(suggestion.id)));

    expect(await store.confirmSuggestion(suggestion.id), isTrue);

    expect(
      store.confirmedArrangements.map((Arrangement a) => a.id),
      contains(suggestion.id),
      reason: '用户点过确认之后，它才算正式安排，清单才能显示',
    );
    expect(store.aiSuggestions.map((Arrangement a) => a.id),
        isNot(contains(suggestion.id)));
  });
}
