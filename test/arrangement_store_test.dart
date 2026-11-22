import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';

/// V2.7 B1：唯一数据源的**行为契约**。
///
/// 这一组不看界面，只看数据：如果这里错了，上面四个页面怎么改都是错的。
/// 覆盖：
/// - 用户 B1 指令第 9 条列的十一条；
/// - 两条守门（已完成可挪不改完成态、copyWith 能清空）；
/// - 第八组十三条状态门禁（B1 验收时发现 `convert` 会复活已删除安排的补丁）。
///
/// 注意：这个 getter 必须写在文件顶层。写在 `main()` 里 Dart 会当成
/// 局部函数声明，`store.xxx` 变成「对函数调用成员」，编译期就报错。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    store.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    store.resetForTest();
  });

  /// 概览页读的那份列表（与 `DashboardPage` 用的是同一个入口）。
  ///
  /// B5 起概览不再有中间快照：它读的就是 [ArrangementStore.confirmedArrangements]。
  List<Arrangement> overviewArrangements() => store.confirmedArrangements;

  // ---------------------------------------------------------------------------
  // ① 唯一数据源：写一次，四端同时看得到
  // ---------------------------------------------------------------------------

  test('清单新增一条安排：中央 Store、概览、日历立即是同一个 id', () async {
    final TaskItem created = (await DemoTaskStore.instance.add(
      TaskItem(
        id: 'task-b1-1',
        title: 'B1 联调用例',
        dueAt: DateTime(2026, 11, 15, 15),
        durationMinutes: 60,
      ),
    ))!;

    // 中央 Store
    final Arrangement? inStore = store.byId(created.id);
    expect(inStore, isNotNull, reason: '新增的安排必须落进中央 Store');
    expect(inStore!.arrangementTitle, 'B1 联调用例');
    expect(inStore.messageId, isNull, reason: '手动创建的安排没有消息');

    // 清单投影
    final TaskItem? inTasks = DemoTaskStore.instance.byId(created.id);
    expect(inTasks?.title, 'B1 联调用例');

    // 日历投影（事件 id 就是安排 id，B6 起没有 task- 前缀）
    final Iterable<CalendarEvent> calendarMatches = DemoCalendarStore.instance
        .confirmedEvents
        .where((CalendarEvent e) => e.id == created.id);
    expect(calendarMatches, isNotEmpty, reason: '同一条安排必须出现在日历上');
    expect(calendarMatches.first.startLabel, '14:00',
        reason: '15:00 截止、耗时 60 分钟 → 块的起点是 14:00');

    // 概览投影
    final Iterable<Arrangement> overviewMatches = overviewArrangements()
        .where((Arrangement a) => a.id == created.id);
    expect(overviewMatches, isNotEmpty, reason: '同一条安排必须出现在概览「近期安排」里');
    expect(overviewMatches.first.displayTitle, 'B1 联调用例');
  });

  test('日历挪了时间：清单与详情读到的就是新时间', () async {
    // task-002：明天 20:00 截止，没有耗时（单点事件）
    expect(await DemoCalendarStore.instance.moveEvent('task-002', 9 * 60), isTrue);

    final TaskItem? task = DemoTaskStore.instance.byId('task-002');
    expect(task?.dueAt?.hour, 9);
    expect(task?.dueAt?.minute, 0, reason: '拖到 09:00 就得是 09:00');

    final CalendarEvent? event = DemoCalendarStore.instance.eventById('task-002');
    expect(event?.startLabel, '09:00');
  });

  test('概览勾选完成：日历与清单同时变成已完成', () async {
    // 概览那一行的勾选最终调的就是这个方法
    await DemoTaskStore.instance.toggle('task-003');

    expect(DemoTaskStore.instance.byId('task-003')?.isCompleted, isTrue);
    final CalendarEvent? event =
        DemoCalendarStore.instance.eventById('task-003');
    expect(event?.isCompleted, isTrue,
        reason: '日历上的同一条也必须显示为已完成');
  });

  // ---------------------------------------------------------------------------
  // ② 消息 ↔ 安排：同一个 messageId，一条 active
  // ---------------------------------------------------------------------------

  test('转为清单后：消息与安排共用同一个 messageId', () async {
    final Arrangement? created = await store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '把活动策划发部长',
      dueAt: DateTime(2026, 11, 15, 17),
      durationMinutes: 30,
    );

    expect(created, isNotNull);
    expect(created!.messageId, 'msg-007');
    expect(created.id, 'msg-007', reason: '消息派生的记录以消息 id 为主键');
    expect(created.messageState, MessageState.processed);
    expect(created.arrangementState, ArrangementState.active);

    // 消息侧读到的是同一个 id，而不是另造一个
    final InboxMessage message = DemoInboxStore.instance.items
        .firstWhere((InboxMessage m) => m.id == 'msg-007');
    expect(message.convertedTaskId, 'msg-007');
    expect(message.convertedToTask, isTrue);
    expect(message.isPending, isFalse);
  });

  test('同一条消息重复转换：不建第二条，返回原安排', () async {
    final Arrangement? first = await store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '第一次',
      dueAt: DateTime(2026, 11, 15, 17),
    );
    final int activeBefore = store.activeCount;
    final int recordCountBefore = store.all.length;

    final Arrangement? second = await store.convert(
      'msg-007',
      type: ArrangementType.exam,
      title: '第二次（不该生效）',
      dueAt: DateTime(2026, 11, 16, 9),
    );

    expect(second!.id, first!.id);
    expect(second.arrangementTitle, '第一次',
        reason: '已有有效安排时不新建、不覆盖，直接返回原安排');
    expect(store.activeCount, activeBefore);
    expect(store.all.length, recordCountBefore);
    expect(
      store.all.where((Arrangement a) => a.messageId == 'msg-007').length,
      1,
      reason: '同一个 messageId 只能有一条记录',
    );
  });

  test('「转化为已处理」不创建任何安排', () async {
    final int activeBefore = store.activeCount;

    expect(await store.markProcessed('msg-002'), isTrue);

    expect(store.activeCount, activeBefore, reason: '这一步绝不能建出安排');
    final Arrangement a = store.byMessageId('msg-002')!;
    expect(a.messageState, MessageState.processed);
    expect(a.arrangementState, ArrangementState.none);
    expect(a.isActive, isFalse);

    // 消息域：在已处理里，不在待处理里
    expect(
      DemoInboxStore.instance.items
          .firstWhere((InboxMessage m) => m.id == 'msg-002')
          .isArchived,
      isTrue,
    );
  });

  test('手动创建的安排不会出现在任何消息查询里', () async {
    await DemoTaskStore.instance.add(TaskItem(id: 'task-b1-2', title: '没有来源的私事'));

    final Arrangement manual = store.byId('task-b1-2')!;
    expect(manual.messageId, isNull);
    expect(manual.hasMessage, isFalse);

    // 三个消息查询都不能被它污染
    expect(store.messages.any((Arrangement a) => a.id == 'task-b1-2'), isFalse);
    expect(store.pendingMessages.any((Arrangement a) => a.id == 'task-b1-2'), isFalse);
    expect(store.processedMessages.any((Arrangement a) => a.id == 'task-b1-2'), isFalse);
    expect(
      DemoInboxStore.instance.items.any((InboxMessage m) => m.id == 'task-b1-2'),
      isFalse,
    );
    expect(
      DemoInboxStore.instance.total,
      10,
      reason: '消息总数必须还是种子里的 10 条，不能被手动安排顶上来',
    );
  });

  test('回收站里的记录不会出现在已处理列表', () async {
    await store.moveToRecycle('msg-004');

    expect(store.processedMessages.any((Arrangement a) => a.id == 'msg-004'), isFalse);
    expect(store.pendingMessages.any((Arrangement a) => a.id == 'msg-004'), isFalse);
    expect(store.recycled.any((Arrangement a) => a.id == 'msg-004'), isTrue);
    final Arrangement a = store.byId('msg-004')!;
    expect(a.messageState, MessageState.recycle);
    expect(a.deletedAt, isNotNull);
  });

  test('删掉安排之后：原消息仍在已处理，并标记关联安排已删除', () async {
    await store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '会被删掉的安排',
      dueAt: DateTime(2026, 11, 15, 17),
    );

    expect(await store.removeArrangement('msg-007'), isTrue);

    final Arrangement a = store.byMessageId('msg-007')!;
    expect(a.messageState, MessageState.processed,
        reason: '消息不能被退回待处理');
    expect(a.arrangementState, ArrangementState.deleted);
    expect(a.isArrangementDeleted, isTrue);
    expect(store.processedMessages.any((Arrangement x) => x.id == 'msg-007'), isTrue);
    expect(store.arrangements.any((Arrangement x) => x.id == 'msg-007'), isFalse,
        reason: '删掉的安排不能再出现在清单/日历里');
  });

  test('删除消息本身不会连带删掉有效安排', () async {
    await store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '用户建的计划',
      dueAt: DateTime(2026, 11, 15, 17),
    );
    await store.moveToRecycle('msg-007');

    expect(await store.purgeMessage('msg-007'), isTrue);

    // 消息痕迹清除，但安排还在
    final Arrangement? left = store.byId('msg-007');
    expect(left, isNotNull, reason: '安排是用户建的计划，不能跟消息一起消失');
    expect(left!.messageId, isNull, reason: '消息已永久删除，关联要断开');
    expect(left.isActive, isTrue);
    expect(left.arrangementTitle, '用户建的计划');
    expect(store.messages.any((Arrangement a) => a.id == 'msg-007'), isFalse);
  });

  // ---------------------------------------------------------------------------
  // ③ 适配器只是投影，没有第二份数据
  // ---------------------------------------------------------------------------

  test('适配器不带自己的列表：中央一变两端立刻变，重置后回到同一批种子', () async {
    final List<TaskItem> before = DemoTaskStore.instance.items;
    // 10 条 = 消息派生的 9 条 + 原「学习计划」里的 task-011（英语听力训练，
    // 已是正式任务）。另外两条（task-010 / task-012）还是待确认的 AI 建议，
    // 不进清单——这就是适配器口径里那句 `!isAiSuggested` 的作用。
    expect(before.length, 10, reason: '种子任务 10 条，其中不含 AI 建议');
    expect(before.any((TaskItem t) => t.id == 'task-010'), isFalse,
        reason: '待确认的 AI 建议不该出现在清单投影里');
    expect(DemoCalendarStore.instance.countOf(ArrangementType.exam), 4);

    // 直接改中央，两端立刻反映（证明它们没有各自的缓存）
    await store.move('task-002', 6 * 60);
    expect(DemoTaskStore.instance.byId('task-002')?.dueAt?.hour, 6);

    // 重置中央，两端一起回种子——如果适配器有第二份列表，这里会不一致
    store.resetForTest();
    expect(DemoTaskStore.instance.items.length, 10);
    expect(DemoCalendarStore.instance.countOf(ArrangementType.exam), 4);
    expect(DemoTaskStore.instance.byId('task-002')?.dueAt?.hour, 20);
  });

  test('所有写入口都落在中央 Store：六个操作之后两端读数始终一致', () async {
    // 新增
    await DemoTaskStore.instance.add(TaskItem(id: 'task-b1-3', title: '追溯用'));
    // 编辑
    await DemoTaskStore.instance.update(
      DemoTaskStore.instance.byId('task-b1-3')!.copyWith(title: '追溯用（改过）'),
    );
    // 勾选
    await DemoTaskStore.instance.toggle('task-b1-3');
    // 挪时间
    await DemoTaskStore.instance.reschedule('task-b1-3', 10 * 60);
    // 删安排之前先取快照：手动创建的安排没有消息，删掉就是整条移除
    final Arrangement mid = store.byId('task-b1-3')!;
    expect(mid.arrangementTitle, '追溯用（改过）');
    expect(mid.isCompleted, isTrue);

    await DemoTaskStore.instance.removeById('task-b1-3');

    expect(DemoTaskStore.instance.byId('task-b1-3'), isNull,
        reason: '删掉后清单投影里不该再有它');
    expect(store.byId('task-b1-3'), isNull);
    expect(store.arrangements.any((Arrangement x) => x.id == 'task-b1-3'), isFalse);
  });

  // ---------------------------------------------------------------------------
  // ④ 两条守门用例：改时间不改完成态 / copyWith 能清空
  // ---------------------------------------------------------------------------

  test('已完成的安排照样能挪分钟，并且不会变回未完成', () async {
    // task-005：今天 10:00 截止，已完成。（就是「C 语言」那一类拖不动的块）
    final TaskItem before = DemoTaskStore.instance.byId('task-005')!;
    expect(before.isCompleted, isTrue);

    expect(await DemoTaskStore.instance.reschedule('task-005', 11 * 60), isTrue,
        reason: '已完成不是拒绝改时间的理由');

    final TaskItem after = DemoTaskStore.instance.byId('task-005')!;
    expect(after.dueAt?.hour, 11);
    expect(after.isCompleted, isTrue, reason: '改时间不等于撤销完成');

    // 三处一致：日历上的同一条也必须是 11:00 且仍为已完成
    final CalendarEvent? event =
        DemoCalendarStore.instance.eventById('task-005');
    expect(event?.startLabel, '11:00');
    expect(event?.isCompleted, isTrue);
  });

  test('task-009「整理高数错题本」（已完成）同样可以挪', () async {
    expect(await DemoTaskStore.instance.reschedule('task-009', 9 * 60), isTrue);

    final TaskItem after = DemoTaskStore.instance.byId('task-009')!;
    expect(after.dueAt?.hour, 9);
    expect(after.isCompleted, isTrue);
  });

  test('copyWith 能表达「清空」：截止时间 / 耗时 / 安排 / 回收站时间', () async {
    final Arrangement base = Arrangement(
      id: 'x',
      messageId: 'msg-x',
      originalText: '原文',
      messageState: MessageState.recycle,
      arrangementType: ArrangementType.task,
      arrangementTitle: '标题',
      dueAt: DateTime(2026, 11, 15, 10),
      durationMinutes: 45,
      arrangementState: ArrangementState.active,
      deletedAt: DateTime(2026, 11, 14),
    );

    expect(base.copyWith(clearDueAt: true).dueAt, isNull);
    expect(base.copyWith(clearDuration: true).durationMinutes, isNull);
    expect(base.copyWith(clearDeletedAt: true).deletedAt, isNull);
    expect(base.copyWith(clearDeletedAt: true).messageState, MessageState.recycle,
        reason: '只清删除时间，不该顺手改状态');

    final Arrangement cleared = base.copyWith(clearArrangement: true);
    expect(cleared.arrangementState, ArrangementState.none);
    expect(cleared.arrangementTitle, isNull);
    expect(cleared.dueAt, isNull);
    expect(cleared.durationMinutes, isNull);

    // 普通 copyWith 不会误清
    expect(base.copyWith(arrangementTitle: '新标题').durationMinutes, 45);
  });

  test('回收站超过 7 天自动永久删除，按删除时间算', () async {
    // 8 天前删的 → 过期；今天删的 → 保留
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 8)));
    await store.moveToRecycle('msg-009', now: fixedNow);

    final int removed = await store.purgeExpired(now: fixedNow);

    expect(removed, 1);
    expect(store.byMessageId('msg-001'), isNull, reason: '超过 7 天要真的删掉');
    expect(store.byMessageId('msg-009'), isNotNull, reason: '今天删的不能动');
  });

  // ---------------------------------------------------------------------------
  // ⑧ 状态门禁：B1 验收时发现的漏洞（已删除的安排被 convert 复活）
  // ---------------------------------------------------------------------------
  //
  // 这一组守的是「同一 messageId 永远只有一条正式安排」这条底线。
  // 每条用例都同时断言「返回值」和「库里一个字节都没变」——
  // 只看返回值会漏掉「返回 null 但顺手改了状态」这种半吊子实现。

  /// 某个 messageId 在中央库里出现了几次（结构上应该恒为 ≤ 1）。
  int occurrences(String messageId) =>
      store.all.where((Arrangement a) => a.messageId == messageId).length;

  /// 已转化的种子消息（种子落成 `processed · deleted`：标了已转化但任务已不存在）。
  const String deletedMsg = 'msg-003';
  /// 待处理的种子消息。
  const String pendingMsg = 'msg-001';

  Arrangement? rec(String id) => store.byMessageId(id);

  test('processed + deleted 调用 convert 不会重新激活安排', () async {
    expect(rec(deletedMsg)!.messageState, MessageState.processed);
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted);

    final Arrangement? revived = await store.convert(
      deletedMsg,
      type: ArrangementType.task,
      title: '趁虚而入',
    );

    expect(revived, isNull, reason: '安排已删除只能走回收站恢复，不能直接转');
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted,
        reason: '被拒绝时状态一个字节都不该改');
    expect(rec(deletedMsg)!.arrangementTitle, isNull);
    expect(store.arrangements.where((Arrangement a) => a.messageId == deletedMsg),
        isEmpty,
        reason: '不能凭空多出一条有效安排');
    expect(occurrences(deletedMsg), 1);
  });

  test('recycle + deleted 调用 convert 不会重新激活安排', () async {
    await store.moveToRecycle(deletedMsg, now: fixedNow);
    expect(rec(deletedMsg)!.messageState, MessageState.recycle);
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted);

    expect(
      await store.convert(deletedMsg, type: ArrangementType.task, title: '回收站里复活'),
      isNull,
    );
    expect(rec(deletedMsg)!.messageState, MessageState.recycle);
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted);
    expect(occurrences(deletedMsg), 1);
  });

  test('recycle + active 调用 convert 不会生成第二条安排', () async {
    // 先正常转一条
    final Arrangement first =
        (await store.convert(pendingMsg, type: ArrangementType.exam, title: '转过的安排'))!;
    // 再删消息（安排保持 active）
    await store.moveToRecycle(pendingMsg, now: fixedNow);
    expect(rec(pendingMsg)!.messageState, MessageState.recycle);
    expect(rec(pendingMsg)!.arrangementState, ArrangementState.active);

    final Arrangement? again = await store.convert(
      pendingMsg,
      type: ArrangementType.task,
      title: '第二条？',
    );

    expect(again, isNull, reason: '回收站消息只能先恢复到清单');
    expect(store.arrangements.where((Arrangement a) => a.messageId == pendingMsg),
        hasLength(1));
    expect(store.arrangements.first.id, first.id);
    expect(rec(pendingMsg)!.arrangementTitle, '转过的安排',
        reason: '已有安排不能被覆盖');
    expect(occurrences(pendingMsg), 1);
  });

  test('addTask(messageId:) 不能绕开 convert 的门禁', () async {
    TaskItem draft(String title) => TaskItem(
          id: 'draft-${title.hashCode}',
          title: title,
          dueAt: DateTime(2026, 11, 16, 10),
        );

    // ① processed + deleted
    expect(
      await DemoTaskStore.instance.add(draft('绕过已删除'), messageId: deletedMsg),
      isNull,
    );
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted);
    expect(rec(deletedMsg)!.arrangementTitle, isNull);

    // ② recycle + none（消息在回收站、从未生成安排）
    await store.moveToRecycle('msg-009', now: fixedNow);
    expect(
      await DemoTaskStore.instance.add(draft('绕过回收站'), messageId: 'msg-009'),
      isNull,
    );
    expect(rec('msg-009')!.arrangementState, ArrangementState.none);
    expect(rec('msg-009')!.arrangementTitle, isNull);

    // ③ processed + none（「转化为已处理」之后不许再转）
    expect(await store.markProcessed('msg-002'), isTrue);
    expect(
      await DemoTaskStore.instance.add(draft('绕过已处理'), messageId: 'msg-002'),
      isNull,
    );
    expect(rec('msg-002')!.arrangementState, ArrangementState.none);
    expect(rec('msg-002')!.arrangementTitle, isNull);

    // 一条都不许落进清单
    expect(store.arrangements.where((Arrangement a) => a.arrangementType == ArrangementType.task && a.messageId != null), isEmpty);
  });

  test('addTask(messageId:) 遇到已有 active 安排：返回原安排，不覆盖任何字段', () async {
    final Arrangement created = (await store.convert(
      pendingMsg,
      type: ArrangementType.exam,
      title: '原本的考试',
      dueAt: DateTime(2026, 11, 20, 9),
      durationMinutes: 60,
    ))!;
    final DateTime originalDue = created.dueAt!;

    final TaskItem? returned = await DemoTaskStore.instance.add(
      TaskItem(
        id: 'draft-dup',
        title: '后来的标题',
        dueAt: DateTime(2026, 12, 31, 8),
        durationMinutes: 120,
      ),
      messageId: pendingMsg,
    );

    expect(returned, isNotNull);
    expect(returned!.id, created.id, reason: '返回的必须是原安排');
    expect(returned.title, '原本的考试', reason: '标题不能被覆盖');

    final Arrangement after = rec(pendingMsg)!;
    expect(after.arrangementType, ArrangementType.exam, reason: '类型不能被覆盖');
    expect(after.dueAt, originalDue, reason: '日期不能被覆盖');
    expect(after.durationMinutes, 60, reason: '时长不能被覆盖');
    expect(occurrences(pendingMsg), 1);
  });

  test('已有 active 安排再次 convert：只返回原安排，字段原样', () async {
    final Arrangement first =
        (await store.convert(pendingMsg, type: ArrangementType.personal, title: '第一次'))!;

    final Arrangement? second = await store.convert(
      pendingMsg,
      type: ArrangementType.task,
      title: '第二次',
      durationMinutes: 90,
    );

    expect(second, isNotNull);
    expect(second!.id, first.id);
    expect(second.arrangementType, ArrangementType.personal);
    expect(second.arrangementTitle, '第一次');
    expect(second.durationMinutes, isNull);
    expect(store.arrangements.where((Arrangement a) => a.messageId == pendingMsg),
        hasLength(1));
  });

  test('markProcessed 不能改变 active 安排的消息状态语义', () async {
    await store.convert(pendingMsg, type: ArrangementType.task, title: '已转清单');
    final Arrangement before = rec(pendingMsg)!;

    expect(await store.markProcessed(pendingMsg), isFalse, reason: '已转为清单的消息不该被降级');

    final Arrangement after = rec(pendingMsg)!;
    expect(after.messageState, MessageState.processed);
    expect(after.arrangementState, ArrangementState.active);
    expect(after.arrangementTitle, before.arrangementTitle);
    expect(after.legacyConvertedToTask, isTrue, reason: '「已转化」标记不能被抹掉');
    expect(occurrences(pendingMsg), 1);
  });

  test('markProcessed 不能处理回收站消息，也不能碰已删除安排', () async {
    // 回收站 + 无安排
    await store.moveToRecycle('msg-009', now: fixedNow);
    expect(await store.markProcessed('msg-009'), isFalse);
    expect(rec('msg-009')!.messageState, MessageState.recycle);
    expect(rec('msg-009')!.deletedAt, isNotNull);

    // 已处理 + 安排已删除
    expect(await store.markProcessed(deletedMsg), isFalse);
    expect(rec(deletedMsg)!.arrangementState, ArrangementState.deleted);

    // 找不到的 id
    expect(await store.markProcessed('msg-not-exist'), isFalse);
  });

  test('markProcessed 只放行 pending + none，且幂等', () async {
    expect(await store.markProcessed(pendingMsg), isTrue);
    expect(rec(pendingMsg)!.messageState, MessageState.processed);
    expect(rec(pendingMsg)!.arrangementState, ArrangementState.none,
        reason: '转化为已处理绝不建安排');
    expect(store.arrangements.where((Arrangement a) => a.messageId == pendingMsg),
        isEmpty);

    // 幂等：再来一次成功，状态不变
    expect(await store.markProcessed(pendingMsg), isTrue);
    expect(rec(pendingMsg)!.messageState, MessageState.processed);
    expect(rec(pendingMsg)!.arrangementState, ArrangementState.none);
    expect(occurrences(pendingMsg), 1);
  });

  test('只有 restoreFromRecycle 能把回收站消息恢复成有效安排', () async {
    // 从未生成过的消息 → 进回收站（recycle + none）
    await store.moveToRecycle(pendingMsg, now: fixedNow);
    expect(rec(pendingMsg)!.arrangementState, ArrangementState.none);

    // 直接 convert 被拒
    expect(
      await store.convert(pendingMsg, type: ArrangementType.task, title: '偷跑'),
      isNull,
    );
    expect(rec(pendingMsg)!.messageState, MessageState.recycle);

    // 走恢复流程：成功，且回到 processed + active
    final Arrangement? restored = await store.restoreFromRecycle(
      pendingMsg,
      type: ArrangementType.task,
      title: '恢复出来的安排',
    );
    expect(restored, isNotNull);
    expect(rec(pendingMsg)!.messageState, MessageState.processed);
    expect(rec(pendingMsg)!.arrangementState, ArrangementState.active);
    expect(rec(pendingMsg)!.deletedAt, isNull, reason: '恢复后不该还留着删除时间');
    expect(rec(pendingMsg)!.arrangementTitle, '恢复出来的安排');
  });

  test('恢复已删除的安排：复用同一条记录，恢复后仍只有一条 active', () async {
    await store.moveToRecycle(deletedMsg, now: fixedNow);
    final int before = store.all.length;

    final Arrangement? restored = await store.restoreFromRecycle(
      deletedMsg,
      type: ArrangementType.exam,
      title: '恢复的考试',
    );

    expect(restored, isNotNull);
    expect(restored!.id, deletedMsg, reason: '软删除的安排复用原 id');
    expect(store.all.length, before, reason: '恢复不是新建，总记录数不变');
    expect(store.arrangements.where((Arrangement a) => a.messageId == deletedMsg),
        hasLength(1));
    expect(rec(deletedMsg)!.deletedAt, isNull);
  });

  test('同一个 messageId 在任何状态下都不会产生第二条记录', () async {
    // 把所有状态都走一遍，每一步都数一次
    void expectSingle(String why) {
      expect(occurrences(pendingMsg), 1, reason: why);
    }

    expectSingle('初始待处理');
    await store.convert(pendingMsg, type: ArrangementType.task, title: '转');
    expectSingle('转为清单后');
    await store.convert(pendingMsg, type: ArrangementType.exam, title: '重复转');
    expectSingle('重复转换后');
    await DemoTaskStore.instance.add(
      TaskItem(id: 'again', title: '再绕一次'),
      messageId: pendingMsg,
    );
    expectSingle('addTask 绕过之后');
    await store.markProcessed(pendingMsg);
    expectSingle('markProcessed 被拒之后');
    await store.moveToRecycle(pendingMsg, now: fixedNow);
    expectSingle('进回收站之后');
    await store.convert(pendingMsg, type: ArrangementType.task, title: '回收站里转');
    expectSingle('回收站里 convert 被拒之后');
    await store.restoreFromRecycle(
      pendingMsg,
      type: ArrangementType.task,
      title: '恢复',
    );
    expectSingle('恢复之后');
    await store.removeArrangement(pendingMsg);
    expectSingle('删除安排之后');
    await store.convert(pendingMsg, type: ArrangementType.task, title: '删后再转');
    expectSingle('删掉安排后 convert 被拒之后');
  });

  test('页面两段式转化的中间态：进库即 processed + active，不是 pending + active', () async {
    // 旧页面顺序：addTask(messageId) → 260ms 后把消息标成「已转化」。
    // 数据层这一步就必须是完整转化，否则动画被打断时会留下
    // 「有 active 安排却仍算待处理」的僵尸记录。
    final TaskItem? created = await DemoTaskStore.instance.add(
      TaskItem(id: 'draft-beat', title: '两段式', dueAt: DateTime(2026, 11, 17, 9)),
      messageId: pendingMsg,
    );
    expect(created, isNotNull);

    final Arrangement mid = rec(pendingMsg)!;
    expect(mid.messageState, MessageState.processed,
        reason: '中间态不允许停在 pending，否则动画取消就漏成僵尸');
    expect(mid.arrangementState, ArrangementState.active);

    // 中间态再被 convert / addTask 碰一次，都不能生成第二条
    expect(
      await store.convert(pendingMsg, type: ArrangementType.task, title: '撞中间态'),
      isNotNull,
    );
    expect(
      (await DemoTaskStore.instance.add(
        TaskItem(id: 'draft-beat-2', title: '再撞一次'),
        messageId: pendingMsg,
      ))?.id,
      created!.id,
    );
    expect(occurrences(pendingMsg), 1);
    expect(store.arrangements.where((Arrangement a) => a.messageId == pendingMsg),
        hasLength(1));

    // 滞后 260ms 的只有「展示层标记」：legacy 状态仍是待处理，卡片才留得住
    expect(mid.legacyConvertedToTask, isFalse,
        reason: 'B3 改成原子操作后，这条断言可以删');
  });
}
