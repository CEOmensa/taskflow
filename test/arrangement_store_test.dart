import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/dashboard/mock/dashboard_mock_data.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/focus_entry.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';

/// V2.7 B1：唯一数据源的**行为契约**。
///
/// 这一组不看界面，只看数据：如果这里错了，上面四个页面怎么改都是错的。
/// 覆盖的是用户 B1 指令第 9 条列的十一条，外加两条守门用例
/// （已完成可挪不改完成态、copyWith 能清空）。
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

  /// 概览页读的那份快照（与 `DashboardPage` 用的是同一个入口）。
  List<FocusEntry> focusEntries() =>
      DashboardMockData.snapshot(fixedNow, DemoTaskStore.instance.items)
          .focusEntries;

  // ---------------------------------------------------------------------------
  // ① 唯一数据源：写一次，四端同时看得到
  // ---------------------------------------------------------------------------

  test('清单新增一条安排：中央 Store、概览、日历立即是同一个 id', () {
    final TaskItem created = DemoTaskStore.instance.add(
      TaskItem(
        id: 'task-b1-1',
        title: 'B1 联调用例',
        dueAt: DateTime(2026, 11, 15, 15),
        durationMinutes: 60,
      ),
    );

    // 中央 Store
    final Arrangement? inStore = store.byId(created.id);
    expect(inStore, isNotNull, reason: '新增的安排必须落进中央 Store');
    expect(inStore!.arrangementTitle, 'B1 联调用例');
    expect(inStore.messageId, isNull, reason: '手动创建的安排没有消息');

    // 清单投影
    final TaskItem? inTasks = DemoTaskStore.instance.byId(created.id);
    expect(inTasks?.title, 'B1 联调用例');

    // 日历投影（任务派生事件 id 形如 task-<安排id>）
    final Iterable<CalendarEvent> calendarMatches = DemoCalendarStore.instance
        .events
        .where((CalendarEvent e) => e.sourceTaskId == created.id);
    expect(calendarMatches, isNotEmpty, reason: '同一条安排必须出现在日历上');
    expect(calendarMatches.first.startLabel, '14:00',
        reason: '15:00 截止、耗时 60 分钟 → 块的起点是 14:00');

    // 概览投影
    final Iterable<FocusEntry> overviewMatches = focusEntries()
        .where((FocusEntry e) => e.taskId == created.id);
    expect(overviewMatches, isNotEmpty, reason: '同一条安排必须出现在概览「近期安排」里');
    expect(overviewMatches.first.title, 'B1 联调用例');
  });

  test('日历挪了时间：清单与详情读到的就是新时间', () {
    // task-002：明天 20:00 截止，没有耗时（单点事件）
    expect(DemoCalendarStore.instance.moveEvent('task-task-002', 9 * 60), isTrue);

    final TaskItem? task = DemoTaskStore.instance.byId('task-002');
    expect(task?.dueAt?.hour, 9);
    expect(task?.dueAt?.minute, 0, reason: '拖到 09:00 就得是 09:00');

    final CalendarEvent? event = DemoCalendarStore.instance.eventById('task-task-002');
    expect(event?.startLabel, '09:00');
  });

  test('概览勾选完成：日历与清单同时变成已完成', () {
    // 概览那一行的勾选最终调的就是这个方法
    DemoTaskStore.instance.toggle('task-003');

    expect(DemoTaskStore.instance.byId('task-003')?.isCompleted, isTrue);
    final CalendarEvent? event =
        DemoCalendarStore.instance.eventById('task-task-003');
    expect(event?.isCompleted, isTrue,
        reason: '日历上的同一条也必须显示为已完成');
  });

  // ---------------------------------------------------------------------------
  // ② 消息 ↔ 安排：同一个 messageId，一条 active
  // ---------------------------------------------------------------------------

  test('转为清单后：消息与安排共用同一个 messageId', () {
    final Arrangement? created = store.convert(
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

  test('同一条消息重复转换：不建第二条，返回原安排', () {
    final Arrangement? first = store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '第一次',
      dueAt: DateTime(2026, 11, 15, 17),
    );
    final int activeBefore = store.activeCount;
    final int recordCountBefore = store.all.length;

    final Arrangement? second = store.convert(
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

  test('「转化为已处理」不创建任何安排', () {
    final int activeBefore = store.activeCount;

    expect(store.markProcessed('msg-002'), isTrue);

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

  test('手动创建的安排不会出现在任何消息查询里', () {
    DemoTaskStore.instance.add(TaskItem(id: 'task-b1-2', title: '没有来源的私事'));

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

  test('回收站里的记录不会出现在已处理列表', () {
    store.moveToRecycle('msg-004');

    expect(store.processedMessages.any((Arrangement a) => a.id == 'msg-004'), isFalse);
    expect(store.pendingMessages.any((Arrangement a) => a.id == 'msg-004'), isFalse);
    expect(store.recycled.any((Arrangement a) => a.id == 'msg-004'), isTrue);
    final Arrangement a = store.byId('msg-004')!;
    expect(a.messageState, MessageState.recycle);
    expect(a.deletedAt, isNotNull);
  });

  test('删掉安排之后：原消息仍在已处理，并标记关联安排已删除', () {
    store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '会被删掉的安排',
      dueAt: DateTime(2026, 11, 15, 17),
    );

    expect(store.removeArrangement('msg-007'), isTrue);

    final Arrangement a = store.byMessageId('msg-007')!;
    expect(a.messageState, MessageState.processed,
        reason: '消息不能被退回待处理');
    expect(a.arrangementState, ArrangementState.deleted);
    expect(a.isArrangementDeleted, isTrue);
    expect(store.processedMessages.any((Arrangement x) => x.id == 'msg-007'), isTrue);
    expect(store.arrangements.any((Arrangement x) => x.id == 'msg-007'), isFalse,
        reason: '删掉的安排不能再出现在清单/日历里');
  });

  test('删除消息本身不会连带删掉有效安排', () {
    store.convert(
      'msg-007',
      type: ArrangementType.task,
      title: '用户建的计划',
      dueAt: DateTime(2026, 11, 15, 17),
    );
    store.moveToRecycle('msg-007');

    expect(store.purgeMessage('msg-007'), isTrue);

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

  test('适配器不带自己的列表：中央一变两端立刻变，重置后回到同一批种子', () {
    final List<TaskItem> before = DemoTaskStore.instance.items;
    expect(before.length, 9, reason: '种子任务 9 条');
    expect(DemoCalendarStore.instance.countOf(EventType.exam), 4);

    // 直接改中央，两端立刻反映（证明它们没有各自的缓存）
    store.move('task-002', 6 * 60);
    expect(DemoTaskStore.instance.byId('task-002')?.dueAt?.hour, 6);

    // 重置中央，两端一起回种子——如果适配器有第二份列表，这里会不一致
    store.resetForTest();
    expect(DemoTaskStore.instance.items.length, 9);
    expect(DemoCalendarStore.instance.countOf(EventType.exam), 4);
    expect(DemoTaskStore.instance.byId('task-002')?.dueAt?.hour, 20);
  });

  test('所有写入口都落在中央 Store：六个操作之后两端读数始终一致', () {
    // 新增
    DemoTaskStore.instance.add(TaskItem(id: 'task-b1-3', title: '追溯用'));
    // 编辑
    DemoTaskStore.instance.update(
      DemoTaskStore.instance.byId('task-b1-3')!.copyWith(title: '追溯用（改过）'),
    );
    // 勾选
    DemoTaskStore.instance.toggle('task-b1-3');
    // 挪时间
    DemoTaskStore.instance.reschedule('task-b1-3', 10 * 60);
    // 删安排之前先取快照：手动创建的安排没有消息，删掉就是整条移除
    final Arrangement mid = store.byId('task-b1-3')!;
    expect(mid.arrangementTitle, '追溯用（改过）');
    expect(mid.isCompleted, isTrue);

    DemoTaskStore.instance.removeById('task-b1-3');

    expect(DemoTaskStore.instance.byId('task-b1-3'), isNull,
        reason: '删掉后清单投影里不该再有它');
    expect(store.byId('task-b1-3'), isNull);
    expect(store.arrangements.any((Arrangement x) => x.id == 'task-b1-3'), isFalse);
  });

  // ---------------------------------------------------------------------------
  // ④ 两条守门用例：改时间不改完成态 / copyWith 能清空
  // ---------------------------------------------------------------------------

  test('已完成的安排照样能挪分钟，并且不会变回未完成', () {
    // task-005：今天 10:00 截止，已完成。（就是「C 语言」那一类拖不动的块）
    final TaskItem before = DemoTaskStore.instance.byId('task-005')!;
    expect(before.isCompleted, isTrue);

    expect(DemoTaskStore.instance.reschedule('task-005', 11 * 60), isTrue,
        reason: '已完成不是拒绝改时间的理由');

    final TaskItem after = DemoTaskStore.instance.byId('task-005')!;
    expect(after.dueAt?.hour, 11);
    expect(after.isCompleted, isTrue, reason: '改时间不等于撤销完成');

    // 三处一致：日历上的同一条也必须是 11:00 且仍为已完成
    final CalendarEvent? event =
        DemoCalendarStore.instance.eventById('task-task-005');
    expect(event?.startLabel, '11:00');
    expect(event?.isCompleted, isTrue);
  });

  test('task-009「整理高数错题本」（已完成）同样可以挪', () {
    expect(DemoTaskStore.instance.reschedule('task-009', 9 * 60), isTrue);

    final TaskItem after = DemoTaskStore.instance.byId('task-009')!;
    expect(after.dueAt?.hour, 9);
    expect(after.isCompleted, isTrue);
  });

  test('copyWith 能表达「清空」：截止时间 / 耗时 / 安排 / 回收站时间', () {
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

  test('回收站超过 7 天自动永久删除，按删除时间算', () {
    // 8 天前删的 → 过期；今天删的 → 保留
    store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 8)));
    store.moveToRecycle('msg-009', now: fixedNow);

    final int removed = store.purgeExpired(now: fixedNow);

    expect(removed, 1);
    expect(store.byMessageId('msg-001'), isNull, reason: '超过 7 天要真的删掉');
    expect(store.byMessageId('msg-009'), isNotNull, reason: '今天删的不能动');
  });
}
