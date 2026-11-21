import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/task_item.dart';

/// B4 验收第 3 条拍板：**允许改类型**，但改完必须四处一致。
///
/// 用户的原话是六个「必须」：
/// 1. 清除旧的 `legacyCalendarType`；
/// 2. 更新 `arrangementType`；
/// 3. 任务改成考试 / 个人安排后，从清单任务投影中消失，并出现在日历；
/// 4. 考试 / 个人安排改成任务后，进入清单并按任务规则显示；
/// 5. 保留标题、来源、原文、时间、耗时和完成状态；
/// 6. 不创建第二条记录、不改变 `messageId`。
///
/// 这一组用例就是这六条的证据。注意第 3 条要的是**投影层**的结论：
/// `DemoTaskStore.items` 里消失、`DemoCalendarStore.events` 里出现——
/// 光看 `ArrangementStore` 里的 `arrangementType` 不足以证明「列表真的变了」。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  /// 找某条安排在日历上的投影。
  CalendarEvent? eventOf(String recordId) {
    for (final CalendarEvent e in DemoCalendarStore.instance.events) {
      final String id = e.sourceTaskId ??
          (e.id.startsWith('task-') ? e.id.substring(5) : e.id);
      if (id == recordId) {
        return e;
      }
    }
    return null;
  }

  bool inTaskProjection(String recordId) =>
      DemoTaskStore.instance.items.any((TaskItem t) => t.id == recordId);

  test('任务 → 考试：离开任务投影、进入日历，来源与原文一个字不丢', () {
    // 用消息派生的任务：这样才能同时验证 messageId / 来源 / 原文都不变。
    final Arrangement? converted = store.convert(
      'msg-002',
      type: ArrangementType.task,
      title: '本来记成作业',
      dueAt: DateTime(2026, 11, 16, 21, 30),
      durationMinutes: 45,
      note: '带学生证',
    );
    expect(converted, isNotNull);
    final String messageId = converted!.messageId!;
    final String originalText = converted.originalText;
    final int totalBefore = store.all.length;

    // 改类型前：任务投影里有它，日历里也有（任务派生事件）。
    expect(inTaskProjection(converted.id), isTrue);
    expect(eventOf(converted.id)?.type, EventType.task);

    // 顺手先勾成完成，验证改类型不会把完成态洗掉。
    expect(store.toggle(converted.id), isTrue);

    final bool ok = store.updateArrangement(
      converted.id,
      type: ArrangementType.exam,
      title: '其实是考试',
      dueAt: DateTime(2026, 11, 16, 21, 30),
      dueHasTime: true,
      durationMinutes: 45,
      note: '带学生证',
    );
    expect(ok, isTrue);

    final Arrangement updated = store.byId(converted.id)!;
    // ① 类型换了
    expect(updated.arrangementType, ArrangementType.exam);
    // ② 旧日历类型清掉了（否则日历还会按「学习计划 / 任务」的样式画）
    expect(updated.legacyCalendarType, isNull);
    // ③ 离开任务投影
    expect(inTaskProjection(converted.id), isFalse,
        reason: '改成考试后不该继续出现在「类型 = 任务」的投影里');
    // ④ 出现在日历，且按考试画
    final CalendarEvent? event = eventOf(converted.id);
    expect(event, isNotNull, reason: '考试必须有日历事件');
    expect(event!.type, EventType.exam);
    expect(event.id, converted.id, reason: '考试事件的 id 就是记录 id，不再带 task- 前缀');

    // ⑤ 保留：标题 / 来源 / 原文 / 时间 / 耗时 / 完成态
    expect(updated.arrangementTitle, '其实是考试');
    expect(updated.dueAt, DateTime(2026, 11, 16, 21, 30));
    expect(updated.durationMinutes, 45);
    expect(updated.note, '带学生证');
    expect(updated.isCompleted, isTrue, reason: '改类型不是重做一遍，完成态要留着');
    expect(updated.origin, isNotNull);
    expect(updated.originalText, originalText);
    expect(updated.receivedAt, isNotNull);

    // ⑥ 不新增记录、messageId 不变
    expect(store.all.length, totalBefore,
        reason: '改类型是就地改，不能删了重建');
    expect(updated.id, converted.id);
    expect(updated.messageId, messageId);
    // 原消息仍然只对应这一条安排。
    expect(store.byMessageId(messageId)!.id, converted.id);
  });

  test('考试 → 任务：进入任务投影并按任务规则显示', () {
    final Arrangement exam = store.createArrangement(
      type: ArrangementType.exam,
      title: '记错成考试的作业',
      dueAt: DateTime(2026, 11, 16, 18),
      durationMinutes: 30,
    );
    expect(inTaskProjection(exam.id), isFalse);
    expect(eventOf(exam.id)?.type, EventType.exam);

    expect(
      store.updateArrangement(
        exam.id,
        type: ArrangementType.task,
        title: '记错成考试的作业',
        dueAt: DateTime(2026, 11, 16, 18),
        dueHasTime: true,
        durationMinutes: 30,
      ),
      isTrue,
    );

    final Arrangement updated = store.byId(exam.id)!;
    expect(updated.arrangementType, ArrangementType.task);
    expect(updated.legacyCalendarType, isNull);

    // 任务投影里出现，且 TaskItem 的字段与安排一致（不是另造一条）。
    expect(inTaskProjection(exam.id), isTrue);
    final TaskItem projected =
        DemoTaskStore.instance.items.firstWhere((TaskItem t) => t.id == exam.id);
    expect(projected.title, '记错成考试的作业');
    expect(projected.dueAt, DateTime(2026, 11, 16, 18));
    expect(projected.durationMinutes, 30);

    // 日历上改按任务画：任务派生事件 id 带 task- 前缀，起点按「截止 − 耗时」反推。
    final CalendarEvent? event = eventOf(exam.id);
    expect(event, isNotNull);
    expect(event!.type, EventType.task);
    expect(event.sourceTaskId, exam.id);
    expect(event.startLabel, '17:30');
    expect(event.endLabel, '18:00');
  });

  test('个人安排 → 任务 → 个人安排：往返不产生第二条记录', () {
    final Arrangement personal = store.createArrangement(
      type: ArrangementType.personal,
      title: '来回改的安排',
      dueAt: DateTime(2026, 11, 16, 20),
      durationMinutes: 60,
      note: '备注也要活到最后',
    );
    final int totalBefore = store.all.length;

    for (final ArrangementType type in <ArrangementType>[
      ArrangementType.task,
      ArrangementType.personal,
    ]) {
      expect(
        store.updateArrangement(
          personal.id,
          type: type,
          title: '来回改的安排',
          dueAt: DateTime(2026, 11, 16, 20),
          dueHasTime: true,
          durationMinutes: 60,
          note: '备注也要活到最后',
        ),
        isTrue,
      );
      expect(store.byId(personal.id)!.arrangementType, type);
      expect(inTaskProjection(personal.id), type == ArrangementType.task,
          reason: '只有任务才进任务投影');
      expect(store.all.length, totalBefore, reason: '每次都必须是就地改');
    }

    final Arrangement finalState = store.byId(personal.id)!;
    expect(finalState.arrangementType, ArrangementType.personal);
    expect(finalState.durationMinutes, 60);
    expect(finalState.note, '备注也要活到最后');
    expect(finalState.messageId, isNull, reason: '手动安排始终没有 messageId');
    expect(store.byMessageId('msg-002')?.id, isNot(personal.id));
  });

  test('改成考试后立刻被正式清单收录，不需要重建', () {
    final Arrangement task = store.createArrangement(
      type: ArrangementType.task,
      title: '要变成考试的安排',
      dueAt: DateTime(2026, 11, 16, 19),
    );
    expect(store.confirmedArrangements.map((Arrangement a) => a.id),
        contains(task.id));

    store.updateArrangement(
      task.id,
      type: ArrangementType.exam,
      title: '要变成考试的安排',
      dueAt: DateTime(2026, 11, 16, 19),
      dueHasTime: true,
    );

    final Arrangement updated =
        store.confirmedArrangements.firstWhere((Arrangement a) => a.id == task.id);
    expect(updated.arrangementType, ArrangementType.exam,
        reason: '清单读正式安排口径，改完立刻按新类型显示，不用重建页面');
  });
}
