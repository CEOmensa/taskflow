import 'package:flutter/foundation.dart';

import '../../core/utils/app_clock.dart';
import '../../data/models/persistence_models.dart';
import '../../data/repositories/repositories.dart';
import '../../features/calendar/data/demo_calendar_seed.dart';
import '../../features/inbox/mock/inbox_mock_data.dart';
import '../../features/tasks/mock/tasks_mock_data.dart';
import '../models/arrangement.dart';
import '../models/inbox_message.dart';
import '../models/task_item.dart';

/// **全应用唯一的可写数据源**（V2.7，决策 56 / 用户 B1 指令第 2 条）。
///
/// ## 为什么要有它
///
/// V2.1–V2.6 有四个地方各存一份"安排"：`DemoTaskStore`（清单）、
/// `DemoCalendarStore`（日历独立事件 + 任务投影）、`DemoInboxStore`（消息）、
/// 以及页面里的临时覆盖表。于是每一版都在修同一类 bug：
/// 「日历上挪到 9:00，清单里还写着 10:00」。
///
/// 现在只有一份 `List<Arrangement>`。清单、概览、日历、消息
/// **全都从它读、全都写回它**，没有第二份列表，也没有第二套通知。
///
/// ## 三条约定
///
/// 1. 消息派生的记录 `messageId != null`；手动安排 `messageId == null`。
///    消息域查询一律以 `messageId != null` 为准，**不能只看 `messageState`**。
/// 2. 同一 `messageId` 同时最多一条 `active` 安排（[convert] 是幂等的）。
/// 3. 所有写入都会 `notifyListeners()`；页面与适配器只能读，不能改字段。
class ArrangementStore extends ChangeNotifier {
  ArrangementStore._();

  static final ArrangementStore instance = ArrangementStore._();

  List<Arrangement>? _items;

  // ---------------------------------------------------------------------------
  // 持久化（项目二，P1）
  // ---------------------------------------------------------------------------

  /// 持久化仓储。为 `null` 时是**纯内存模式**：行为与 V2.7 完全一致。
  ///
  /// 保留纯内存模式不是为了偷懒，而是为了两件事：
  /// 1. 335 条既有单元测试继续跑，不必每条都起一个数据库；
  /// 2. 数据库打不开时，应用仍能进入"只读演示"状态而不是白屏。
  ArrangementRepository? _repository;

  /// 写队列。所有落库动作串行执行，保证"内存怎么改、库里就怎么改"的顺序一致。
  ///
  /// 为什么不在每个写方法里 `await`：页面 API 是同步的（`toggle` 返回 bool、
  /// `convert` 返回 Arrangement），一改异步就要重写 20 个页面和测试。
  /// 所以采用 **write-behind**：内存立刻生效并通知界面，落库排进队列。
  ///
  /// 代价要说清楚：进程被系统杀掉的那一瞬间，队列里最后几条写可能没落盘。
  /// 缓解手段是每次写都是独立事务（不是攒批），正常操作下队列长度基本为 0；
  /// 应用进后台/退出时调用 [flush] 等它清空。
  Future<void> _writeQueue = Future<void>.value();

  Object? _lastWriteError;

  /// 最近一次落库失败（内存状态仍然是新的）。
  ///
  /// 页面可以据此显示「本地存储异常」——但**不要**拿它当业务错误弹窗：
  /// 用户刚点的操作在内存里是成功的，弹一个红色错误只会让他以为没生效。
  Object? get lastWriteError => _lastWriteError;

  /// 是否已接入数据库。
  bool get isPersistent => _repository != null;

  /// 接入数据库并从库中加载。
  ///
  /// [seedIfEmpty] 非空且库为空时，把它作为首次安装的演示数据写入。
  /// **只在库为空时写**：用户把数据删光了，下次启动不该又冒出一堆演示任务。
  Future<void> loadFromRepository(
    ArrangementRepository repository, {
    List<Arrangement>? seedIfEmpty,
  }) async {
    _repository = repository;
    final List<Arrangement> loaded = await repository.loadAll();
    if (loaded.isEmpty && seedIfEmpty != null) {
      _items = List<Arrangement>.of(seedIfEmpty);
      await repository.replaceAll(_items!);
    } else {
      _items = List<Arrangement>.of(loaded);
    }
    notifyListeners();
  }

  /// 等待写队列清空。应用进入后台、退出前、测试断言前调用。
  Future<void> flush() => _writeQueue;

  /// 把一次落库动作排进队列。失败不抛给调用方，只记录 [lastWriteError]。
  void _enqueue(Future<void> Function() action) {
    if (_repository == null) {
      return;
    }
    _writeQueue = _writeQueue.then((_) async {
      try {
        await action();
        _lastWriteError = null;
      } catch (error) {
        // 只打印类型，不打印任何字段值：错误信息里可能有 SQL 片段。
        _lastWriteError = error;
        debugPrint('TaskFlow 持久化失败（内存状态已保留）：${error.runtimeType}');
      }
    });
  }

  /// 保存一条记录，并写一条操作日志——两件事在**同一个事务**里。
  ///
  /// [detail] 只写状态迁移（`pending+none -> processed+active`），
  /// 不写标题、原文、群名。
  void _persist(
    Arrangement arrangement,
    String action, {
    String detail = '',
  }) {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      return;
    }
    final OperationLogEntry log = OperationLogEntry(
      entityType: 'arrangement',
      entityId: arrangement.id,
      action: action,
      detail: detail,
      createdAt: AppClock.now(),
    );
    _enqueue(() => repository.runInTransaction((DataTransaction txn) async {
          await txn.saveArrangement(arrangement);
          await txn.appendLog(log);
        }));
  }

  /// 物理删除一条记录（附日志）。
  void _persistDelete(String id, String action) {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      return;
    }
    final OperationLogEntry log = OperationLogEntry(
      entityType: 'arrangement',
      entityId: id,
      action: action,
      createdAt: AppClock.now(),
    );
    _enqueue(() => repository.runInTransaction((DataTransaction txn) async {
          await txn.deleteArrangement(id);
          await txn.appendLog(log);
        }));
  }

  /// 结构性变更后重写整份顺序（插入到最前、删除、撤销删除）。
  void _persistOrder() {
    final ArrangementRepository? repository = _repository;
    if (repository == null || _items == null) {
      return;
    }
    final List<String> ids =
        _items!.map((Arrangement a) => a.id).toList(growable: false);
    _enqueue(() => repository.reorder(ids));
  }

  void _ensureSeeded() {
    _items ??= _seed(AppClock.now());
  }

  // ---------------------------------------------------------------------------
  // 读
  // ---------------------------------------------------------------------------

  /// 全量记录（只读快照）。
  List<Arrangement> get all {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(_items!);
  }

  /// 全部 active 记录（含未确认的 AI 建议），**不做任何语义过滤**。
  ///
  /// B6 起日历也不再读它：正式区读 [confirmedArrangements]、建议区读
  /// [aiSuggestions]。留着它是为了诊断（「库里到底有几条 active」）与
  /// 计数，页面不该拿它当展示数据源——那样 AI 建议会混进正式区。
  List<Arrangement> get arrangements {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.isActive),
    );
  }

  /// **正式安排**：清单、概览、日历要显示的安排。
  ///
  /// = `arrangementState == active` 且**不是未确认的 AI 建议**。
  /// 就这两条，**不包含任何 `messageState` 条件**。
  ///
  /// ## 为什么单独开一个口径（B4 验收第 1 条拍板）
  ///
  /// AI 生成的「学习计划」在用户点确认之前只是**建议**，不是他认下的安排。
  /// 直接摊进清单，等于模型替他决定了「今天要自习两小时」——这是越权，
  /// 而不是帮忙。
  ///
  /// 三类正式安排（考试 / 任务 / 个人安排）都可能来自 AI，但**只有在被
  /// 转成三类之一并确认之后**才算正式：B7 的接管流程要把确认动作落成
  /// 「转成考试 / 任务 / 个人安排」，然后清单、概览、日历同步显示。
  ///
  /// ## 为什么**不能**按 `messageState` 过滤（B5 复核推翻，重要）
  ///
  /// B5 一度在这里加过 `a.messageState != MessageState.recycle`，理由是
  /// 「用户把消息扔进回收站就是不要这条了」。**那个推断是错的**，它把两条
  /// 独立的轴混成了一条，造出一组自相矛盾的状态：
  ///
  /// | 消息 | 安排 | 清单 | 日历 | 概览（错误版） |
  /// |---|---|---|---|---|
  /// | recycle | active | 显示 | 显示 | **不显示** |
  ///
  /// 同一条安排三个页面两种答案。而且它违反了 B2 立下的规则：
  /// **删消息不连带删安排**——用户删的是「那条聊天通知」，不是「我为它
  /// 排好的事」。他可能已经在这件事上花了两个小时，凭什么因为清理了一个
  /// 消息盒子就把计划抹掉。
  ///
  /// 所以口径回到最朴素的 `isActive && !isAiSuggested`：回收站只归档消息，
  /// 不归档安排；要让安排消失，唯一的路是删安排本身。
  /// 证据见 `test/recycle_keeps_arrangement_test.dart`。
  ///
  /// 这个判断只在这里写一次：页面各写一份 `.where(...)` 迟早会漏掉一处，
  /// 于是同一件事在两个页面上「在 / 不在」。
  List<Arrangement> get confirmedArrangements {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) => a.isActive && !a.isAiSuggested,
      ),
    );
  }

  /// 未确认的 AI 建议（日历上那些虚线块）。
  ///
  /// 只出现在日历的建议区，不进清单、不进概览；B7 决定怎么确认它们。
  List<Arrangement> get aiSuggestions {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.isActive && a.isAiSuggested),
    );
  }

  /// 消息域的全部记录。
  ///
  /// 过滤条件是 `messageId != null`，**不是** `messageState`——
  /// 手动创建的安排 `messageState` 也是 `processed`，按状态过滤会让它们
  /// 混进已处理列表。
  List<Arrangement> get messages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where((Arrangement a) => a.hasMessage),
    );
  }

  /// 待处理消息（B3 一级列表的数据源）。
  ///
  /// 三个条件缺一不可：是消息、还没处理、也还没有安排。
  /// 第三个条件是防御性的——`pending + active` 在门禁下不可能出现，
  /// 但真出现了也绝不能把它当成「待处理」摆在一级页面上：那等于给用户
  /// 一条「已经进了清单却还在等你处理」的僵尸卡片。
  List<Arrangement> get pendingMessages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) =>
            a.hasMessage &&
            a.messageState == MessageState.pending &&
            a.arrangementState == ArrangementState.none,
      ),
    );
  }

  /// 已处理消息（B3 二级列表的数据源）。
  ///
  /// 三种形态都算已处理：`processed · active`（转为清单）、
  /// `processed · none`（转化为已处理）、`processed · deleted`（安排已删除）。
  /// 回收站里的记录不在此列——它们的 `messageState` 是 `recycle`。
  List<Arrangement> get processedMessages {
    _ensureSeeded();
    return List<Arrangement>.unmodifiable(
      _items!.where(
        (Arrangement a) =>
            a.hasMessage && a.messageState == MessageState.processed,
      ),
    );
  }

  /// 回收站：按删除时间**从晚到早**（最新的在最上面）。
  List<Arrangement> get recycled {
    _ensureSeeded();
    final List<Arrangement> list = _items!
        .where((Arrangement a) => a.isRecycled)
        .toList();
    list.sort((Arrangement a, Arrangement b) {
      final DateTime ad = a.deletedAt ?? DateTime(1970);
      final DateTime bd = b.deletedAt ?? DateTime(1970);
      return bd.compareTo(ad);
    });
    return List<Arrangement>.unmodifiable(list);
  }

  Arrangement? byId(String id) {
    _ensureSeeded();
    for (final Arrangement a in _items!) {
      if (a.id == id) {
        return a;
      }
    }
    return null;
  }

  Arrangement? byMessageId(String messageId) {
    _ensureSeeded();
    for (final Arrangement a in _items!) {
      if (a.messageId == messageId) {
        return a;
      }
    }
    return null;
  }

  /// 某个消息当前挂着的有效安排（没有则 null）。
  Arrangement? activeOfMessage(String messageId) {
    final Arrangement? a = byMessageId(messageId);
    return (a != null && a.isActive) ? a : null;
  }

  int get activeCount => arrangements.length;

  int get pendingMessageCount => pendingMessages.length;

  int get processedMessageCount => processedMessages.length;

  int get recycledCount => recycled.length;

  // ---------------------------------------------------------------------------
  // 写：通用
  // ---------------------------------------------------------------------------

  /// 插入一条记录（手动安排插到最前，用户刚加的应该第一眼看到）。
  void add(Arrangement arrangement) {
    _ensureSeeded();
    if (_indexOf(arrangement.id) >= 0) {
      // 主键冲突：不制造第二条，改为覆盖——同一 id 只能是同一条记录。
      _items![_indexOf(arrangement.id)] = arrangement;
    } else {
      _items!.insert(0, arrangement);
    }
    _persist(arrangement, 'created');
    _persistOrder();
    notifyListeners();
  }

  /// 就地替换整条记录（适配器用）。
  bool replace(Arrangement arrangement) {
    _ensureSeeded();
    final int index = _indexOf(arrangement.id);
    if (index < 0) {
      return false;
    }
    _items![index] = arrangement;
    _persist(arrangement, 'updated');
    notifyListeners();
    return true;
  }

  /// 切换完成状态。**改时间与改完成态是两件事**，互不影响。
  bool toggle(String id) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0 || !_items![index].isActive) {
      return false;
    }
    final Arrangement updated = _items![index].copyWith(
      isCompleted: !_items![index].isCompleted,
    );
    _items![index] = updated;
    _persist(updated, updated.isCompleted ? 'completed' : 'reopened');
    notifyListeners();
    return true;
  }

  /// 按 id 移除整条记录（取消撤销转化的场景）。
  ///
  /// 如果这条记录挂着有效安排，不物理删除——那是用户建的安排，
  /// 删消息不该连带删计划。此时只剥离消息字段（见 [purgeMessage]）。
  bool removeRecord(String id) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (a.isActive) {
      final Arrangement updated = a.copyWith(
        clearMessage: true,
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
      _items![index] = updated;
      _persist(updated, 'message_unlinked');
    } else {
      _items!.removeAt(index);
      _persistDelete(a.id, 'deleted');
    }
    _persistOrder();
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // 写：安排（B4 清单页直连，三类通用）
  // ---------------------------------------------------------------------------

  /// 新建一条**手动安排**：清单页快速添加、详细添加、三类都走这里。
  ///
  /// 与 [addTask] 的分工：
  /// - [addTask] 是 B1 留下的兼容入口，吃 `TaskItem`、带 `messageId` 门禁、
  ///   只能产出任务型安排，给旧页面用；
  /// - 这个入口直接吃 [ArrangementType]，考试与个人安排不必再绕一圈
  ///   「先变成任务、再投影成日历事件」——那条弯路正是 B4 要拆掉的东西。
  ///
  /// 仍然守同一条底线：`messageId == null`，手动安排绝不冒充消息记录。
  Arrangement createArrangement({
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
    String? location,
    String? id,
  }) {
    _ensureSeeded();
    final Arrangement arrangement = Arrangement(
      id: id ?? _nextManualId(),
      messageId: null,
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      // 没有时刻就没有「精确到分钟」可言，统一置 true，避免投影成「全天 00:00」。
      dueHasTime: dueAt == null ? true : dueHasTime,
      durationMinutes: durationMinutes,
      arrangementState: ArrangementState.active,
      note: note ?? '',
      location: location ?? '',
    );
    add(arrangement);
    return arrangement;
  }

  /// 编辑一条安排的可改字段：三类通用，**允许改类型**。
  ///
  /// 为什么另开一个方法而不是复用 [updateTask]：
  /// [updateTask] 吃 `TaskItem`，那个模型里没有「类型」这个维度——
  /// 用它改类型，只能先猜「这条是不是任务」再决定走哪条路。
  ///
  /// B6 之前这里还要顺带清第四类「学习计划」的残留字段；类型体系收口后
  /// 那个字段已经删除，这里就是纯粹的改字段。
  bool updateArrangement(
    String id, {
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (!a.isActive) {
      return false;
    }
    final Arrangement updated = a.copyWith(
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      clearDueAt: dueAt == null,
      dueHasTime: dueAt == null ? true : dueHasTime,
      durationMinutes: durationMinutes,
      clearDuration: durationMinutes == null,
      note: note ?? '',
    );
    _items![index] = updated;
    _persist(updated, 'updated');
    notifyListeners();
    return true;
  }

  /// 删除一条安排，并把「删除前的快照 + 它在清单里的下标」交给调用方。
  ///
  /// 撤销删除必须能原样回来：考试与个人安排没有 `TaskItem` 这个中间形态，
  /// 走 [restoreArrangement] 会被重建为任务型。这里直接留整条快照，
  /// 类型、来源、原文、完成态一个都不丢。
  ///
  /// 返回 null 表示找不到，或它本来就不是 active（没有可删的东西）。
  ({Arrangement snapshot, int index})? removeArrangementSnapshot(String id) {
    _ensureSeeded();
    final int found = _indexOf(id);
    if (found < 0) {
      return null;
    }
    final Arrangement before = _items![found];
    if (!before.isActive) {
      return null;
    }
    final int listIndex =
        arrangements.indexWhere((Arrangement a) => a.id == id);
    if (!removeArrangement(id)) {
      return null;
    }
    return (snapshot: before, index: listIndex < 0 ? 0 : listIndex);
  }

  /// 撤销删除：按快照原样放回。
  ///
  /// 有消息来源的安排在 [removeArrangement] 里只是软删除（`deleted`），
  /// 这里原地复活；手动安排是真删掉了，按 [index] 插回清单原位。
  bool restoreRemoved(Arrangement snapshot, {int? index}) {
    _ensureSeeded();
    final Arrangement restored = snapshot.copyWith(
      arrangementState: ArrangementState.active,
      clearDeletedAt: true,
    );
    final int existing = _indexOf(snapshot.id);
    if (existing >= 0) {
      _items![existing] = restored;
      _persist(restored, 'restored');
      notifyListeners();
      return true;
    }
    final int at = (index ?? 0).clamp(0, arrangements.length);
    _items!.insert(_centralIndexOfActiveSlot(at), restored);
    _persist(restored, 'restored');
    _persistOrder();
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // 写：清单 / 日历（适配器入口）
  // ---------------------------------------------------------------------------

  /// 新增一条任务型安排（快速添加、清单页输入框）。
  ///
  /// [messageId] 非空表示这条安排来自某条消息：此时**复用消息记录的 id**
  /// （安排与消息同一个主键），只把安排侧字段激活，不新建第二条记录。
  ///
  /// 这条兼容入口与 [convert] 受同一套门禁约束（B1 验收要求），
  /// 否则旧页面能绕过 `convert` 直接把已删除/回收站的消息重新激活：
  ///
  /// - `pending · none` → 激活，返回落库结果；
  /// - `* · active` → **原样返回已有安排**，不覆盖标题、类型、日期、时长；
  /// - `recycle` / `* · deleted` / `processed · none` → 返回 `null`，一个字不改；
  /// - `messageId` 找不到对应消息 → 返回 `null`（不伪造一条带 messageId 的记录）。
  ///
  /// 返回 `null` 时调用方必须提示失败并保持原状态，不能自己再补一条。
  /// 手动新增（`messageId == null`）不受影响。
  TaskItem? addTask(TaskItem task, {String? messageId}) {
    _ensureSeeded();

    if (messageId != null) {
      final int index = _indexOfMessage(messageId);
      if (index < 0) {
        return null;
      }
      final Arrangement base = _items![index];
      // 已有有效安排：直接返回它，绝不拿新草稿覆盖用户已经确认过的字段。
      if (base.arrangementState == ArrangementState.active) {
        return base.toTask();
      }
      // 只有「待处理、且从未生成过安排」才允许激活。
      final bool convertible = base.messageState == MessageState.pending &&
          base.arrangementState == ArrangementState.none;
      if (!convertible) {
        return null;
      }
      final Arrangement updated = base.copyWith(
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: task.title,
        dueAt: task.dueAt,
        clearDueAt: task.dueAt == null,
        dueHasTime: task.dueHasTime,
        startAt: task.startAt,
        clearStartAt: task.startAt == null,
        durationMinutes: task.durationMinutes,
        clearDuration: task.durationMinutes == null,
        isCompleted: task.isCompleted,
        arrangementState: ArrangementState.active,
        note: task.note,
        origin: task.origin ?? base.origin,
        legacyPriority: task.priority,
        legacyCategory: task.category,
        clearDeletedAt: true,
      );
      _items![index] = updated;
      _persist(updated, 'converted', detail: 'message -> task（来自消息）');
      notifyListeners();
      return updated.toTask()!;
    }

    final Arrangement arrangement = Arrangement(
      id: task.id,
      messageId: null,
      // 手动安排：没有消息，所以 messageState 只能是「已处理」，
      // 但它不会出现在任何消息查询里（那些查询以 messageId != null 为准）。
      messageState: MessageState.processed,
      arrangementType: ArrangementType.task,
      arrangementTitle: task.title,
      dueAt: task.dueAt,
      dueHasTime: task.dueHasTime,
      startAt: task.startAt,
      durationMinutes: task.durationMinutes,
      isCompleted: task.isCompleted,
      arrangementState: ArrangementState.active,
      note: task.note,
      origin: task.origin,
      legacyPriority: task.priority,
      legacyCategory: task.category,
    );
    add(arrangement);
    return arrangement.toTask()!;
  }

  /// 编辑一条安排（清单详情页保存）。
  bool updateTask(TaskItem task) {
    _ensureSeeded();
    final int index = _indexOf(task.id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    final Arrangement updated = a.copyWith(
      arrangementTitle: task.title,
      dueAt: task.dueAt,
      clearDueAt: task.dueAt == null,
      dueHasTime: task.dueHasTime,
      startAt: task.startAt,
      clearStartAt: task.startAt == null,
      durationMinutes: task.durationMinutes,
      clearDuration: task.durationMinutes == null,
      isCompleted: task.isCompleted,
      note: task.note,
      origin: task.origin,
      legacyPriority: task.priority,
      legacyCategory: task.category,
    );
    _items![index] = updated;
    _persist(updated, 'updated');
    notifyListeners();
    return true;
  }

  /// 删除安排。
  ///
  /// 有消息来源的安排**不物理删除**，改成 `arrangementState = deleted`：
  /// 原消息要留在已处理列表里，并显示「关联安排已删除」——
  /// 这是用户指令第二节第 5 条的硬要求。
  bool removeArrangement(String id) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (a.hasMessage) {
      final Arrangement updated = a.copyWith(
        arrangementState: ArrangementState.deleted,
        messageState: MessageState.processed,
      );
      _items![index] = updated;
      _persist(updated, 'deleted', detail: 'arrangement: active -> deleted');
    } else {
      _items!.removeAt(index);
      _persistDelete(a.id, 'deleted');
    }
    _persistOrder();
    notifyListeners();
    return true;
  }

  /// 撤销删除：按原下标插回（手动安排）或把软删除的重新激活（有消息的）。
  void restoreArrangement(TaskItem task, int taskIndex) {
    _ensureSeeded();
    final int existing = _indexOf(task.id);
    if (existing >= 0) {
      final Arrangement revived = _items![existing].copyWith(
        arrangementState: ArrangementState.active,
        isCompleted: task.isCompleted,
      );
      _items![existing] = revived;
      _persist(revived, 'restored');
      notifyListeners();
      return;
    }
    final Arrangement restored = Arrangement(
      id: task.id,
      messageId: null,
      messageState: MessageState.processed,
      arrangementType: ArrangementType.task,
      arrangementTitle: task.title,
      dueAt: task.dueAt,
      dueHasTime: task.dueHasTime,
      startAt: task.startAt,
      durationMinutes: task.durationMinutes,
      isCompleted: task.isCompleted,
      arrangementState: ArrangementState.active,
      note: task.note,
      origin: task.origin,
      legacyPriority: task.priority,
      legacyCategory: task.category,
    );
    final int central = _centralIndexOfTaskSlot(taskIndex);
    _items!.insert(central, restored);
    _persist(restored, 'restored');
    _persistOrder();
    notifyListeners();
  }

  /// 把一条安排挪到当天第 [newStartMinutes] 分钟。
  ///
  /// **已完成的安排照样能挪，且不会因此变回未完成**（V2.7 用户定）：
  /// 「改时间」和「完成没完成」是两条轴，挪一下不撤销已经做完的结果。
  bool move(String id, int newStartMinutes) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (!a.isActive) {
      return false;
    }

    final int start = newStartMinutes.clamp(0, 1439);

    if (a.arrangementType == ArrangementType.task) {
      final DateTime? anchor = a.startAt ?? a.dueAt;
      if (anchor == null) {
        return false;
      }
      if (a.startAt == null && !a.dueHasTime) {
        // 只到日的任务在日历上是一条「全天」条，没有可拖的时刻。
        return false;
      }
      DateTime at(int minutes) => DateTime(
            anchor.year,
            anchor.month,
            anchor.day,
            minutes ~/ 60,
            minutes % 60,
          );
      final int? duration = a.durationMinutes;
      final Arrangement moved;
      if (a.startAt != null) {
        moved = a.copyWith(startAt: at(start));
      } else if (duration == null || duration <= 0) {
        moved = a.copyWith(dueAt: at(start));
      } else {
        moved = a.copyWith(dueAt: at((start + duration).clamp(0, 1439)));
      }
      _items![index] = moved;
      _persist(moved, 'rescheduled');
      notifyListeners();
      return true;
    }

    // 考试 / 个人安排：dueAt 就是块的起点，整体平移，时长不变。
    final DateTime due = a.dueAt!;
    final Arrangement moved = a.copyWith(
      dueAt: DateTime(due.year, due.month, due.day, start ~/ 60, start % 60),
    );
    _items![index] = moved;
    _persist(moved, 'rescheduled');
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // 写：消息域
  // ---------------------------------------------------------------------------

  /// 转为清单安排（幂等 + 严格门禁）。
  ///
  /// **只有 `pending + none` 允许创建正式安排。**判断顺序是硬约束，
  /// 每条都对应用户定下的一条规则，不要为了少写一行而合并：
  ///
  /// | 当前状态 | 返回 | 理由 |
  /// |---|---|---|
  /// | 找不到该 messageId | `null` | 不是消息记录 |
  /// | `recycle · *` | `null` | 回收站只能走 [restoreFromRecycle] |
  /// | `* · active` | 原安排 | 幂等，绝不建第二条、绝不覆盖字段 |
  /// | `* · deleted` | `null` | 安排已删除，只能先进回收站再恢复 |
  /// | `processed · none` | `null` | 已「转化为已处理」，不允许再转 |
  /// | `pending · none` | 新安排 | 唯一合法入口 |
  ///
  /// 早先这里只判断了 `if (a.isActive) return a;`，等于把「安排已删除」
  /// 与「从未生成过」混为一谈——删掉安排后再点一次转化就能复活，
  /// 直接击穿「同一消息不重复生成」这条底线。B1 验收时补上。
  Arrangement? convert(
    String messageId, {
    required ArrangementType type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return null;
    }
    final Arrangement a = _items![index];
    // ① 回收站里的消息不能直接转：必须先「恢复到清单」。
    if (a.messageState == MessageState.recycle) {
      return null;
    }
    // ② 已有有效安排：幂等返回原记录，一个字段都不改。
    if (a.arrangementState == ArrangementState.active) {
      return a;
    }
    // ③ 安排已删除：不允许直接重新转换（原消息只能显示「关联安排已删除」）。
    if (a.arrangementState == ArrangementState.deleted) {
      return null;
    }
    // ④ 已经「转化为已处理」但没有安排：这条路径不可逆，避免语义反复。
    if (a.messageState == MessageState.processed) {
      return null;
    }
    // ⑤ 走到这里只剩 `pending + none`。
    final Arrangement updated = a.copyWith(
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      clearDueAt: dueAt == null,
      dueHasTime: dueHasTime,
      durationMinutes: durationMinutes,
      clearDuration: durationMinutes == null,
      arrangementState: ArrangementState.active,
      clearDeletedAt: true,
      note: note ?? a.note,
      // 消息侧的「已转化」标记要同步打上：这条 API 是一次完整操作
      // （建安排 + 消息进已处理），不像页面那条「先建、延迟改状态」的流程。
      legacyMessageStatus: MessageStatus.converted,
      legacyConvertedToTask: true,
      legacyCategory: type == ArrangementType.task
          ? a.legacyCategory
          : TaskCategory.personal,
    );
    _items![index] = updated;
    _persist(updated, 'converted', detail: 'pending+none -> processed+active');
    notifyListeners();
    return updated;
  }

  /// 转化为已处理：**不创建安排**，只把消息挪进已处理。
  ///
  /// 合法输入只有两种（B1 验收要求）：
  /// - `pending · none` → `processed · none`，返回 `true`；
  /// - `processed · none` → 幂等，不改任何字段，返回 `true`。
  ///
  /// 其余状态一律 `false` 且不落任何修改：
  /// `processed · active`（已转为清单）、`processed · deleted`（安排已删除）、
  /// `recycle · *`（在回收站，只能先恢复）。放行它们会把「已转成清单的消息」
  /// 悄悄降级成「普通已处理」，消息状态与安排状态就对不上了。
  bool markProcessed(String messageId) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    final bool bareProcessed = a.messageState == MessageState.processed &&
        a.arrangementState == ArrangementState.none;
    if (bareProcessed) {
      return true;
    }
    if (a.messageState != MessageState.pending ||
        a.arrangementState != ArrangementState.none) {
      return false;
    }
    final Arrangement archived = a.copyWith(
      messageState: MessageState.processed,
      legacyMessageStatus: MessageStatus.archived,
      legacyConvertedToTask: false,
    );
    _items![index] = archived;
    _persist(archived, 'archived', detail: 'pending+none -> processed+none');
    notifyListeners();
    return true;
  }

  /// 删除消息 → 进回收站。**不动已有安排**（安排仍然 active）。
  ///
  /// 两条门禁（V2.7 B2）：
  /// - **只收消息**。手动创建的安排没有原文、没有来源，进回收站既没有可恢复的
  ///   内容也没有「恢复到清单」的意义，直接返回 `false`。
  /// - 已经在回收站里的再删一次是幂等无操作，不刷新 [deletedAt]——
  ///   否则重复点删除会偷偷把 7 天倒计时续上。
  bool moveToRecycle(String messageId, {DateTime? now}) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (!a.hasMessage) {
      return false;
    }
    if (a.messageState == MessageState.recycle) {
      return true;
    }
    final Arrangement recycled = a.copyWith(
      messageState: MessageState.recycle,
      deletedAt: now ?? AppClock.now(),
    );
    _items![index] = recycled;
    _persist(recycled, 'recycled', detail: 'messageState -> recycle');
    notifyListeners();
    return true;
  }

  /// 撤销「删除」：把消息从回收站拿回来，回到删除前的样子。
  ///
  /// 用于删除后那条 3 秒提示条上的「撤销」。恢复的秘密在于
  /// [arrangementState] 从来没被回收站改动过：
  /// - 原来没安排 → 回到 `pending · none`（继续待处理）；
  /// - 原来有安排 → 回到 `processed · active`（已处理 + 安排还在）。
  ///
  /// 这条路径**不建任何安排**，与 [restoreFromRecycle] 是两件事：
  /// 一个是「我刚才误删了，退回去」，一个是「把这条消息重新做成清单安排」。
  bool undoRecycle(String messageId) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (a.messageState != MessageState.recycle) {
      return false;
    }
    final Arrangement restored = a.copyWith(
      messageState: a.arrangementState == ArrangementState.none
          ? MessageState.pending
          : MessageState.processed,
      clearDeletedAt: true,
    );
    _items![index] = restored;
    _persist(restored, 'recycle_undone');
    notifyListeners();
    return true;
  }

  /// 从回收站恢复到清单。
  ///
  /// - 原安排只是软删除 → 复用原 id 重新激活；
  /// - 原安排从未生成或已被永久删除 → 用同一条记录（id 不变）新建安排；
  /// - 已有 `active` 安排 → 不重复创建，直接返回它。
  Arrangement? restoreFromRecycle(
    String messageId, {
    ArrangementType? type,
    String? title,
    DateTime? dueAt,
    bool dueHasTime = true,
    int? durationMinutes,
    String? note,
  }) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return null;
    }
    final Arrangement a = _items![index];
    if (a.isActive) {
      // 已有有效安排：只把它撤回清单，**一个字段都不覆盖**。
      // 所以这里不读 [type] / [title]——调用方不必为「已有安排」这条路径
      // 编造一个类型出来（B2 验收就是在这一点上抓到「虚构个人安排」）。
      final Arrangement revived = a.copyWith(
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
      _items![index] = revived;
      _persist(revived, 'restored_from_recycle');
      notifyListeners();
      return _items![index];
    }
    // 走到这里表示要**新建**一条安排：类型和名称是必需的。
    // 缺了就返回 null，不去猜一个默认类型——猜出来的类型会直接写进数据库。
    final ArrangementType? resolvedType = type;
    if (resolvedType == null || title == null) {
      return null;
    }
    final Arrangement updated = a.copyWith(
      messageState: MessageState.processed,
      arrangementType: resolvedType,
      arrangementTitle: title,
      dueAt: dueAt,
      clearDueAt: dueAt == null,
      dueHasTime: dueHasTime,
      durationMinutes: durationMinutes,
      clearDuration: durationMinutes == null,
      arrangementState: ArrangementState.active,
      clearDeletedAt: true,
      note: note ?? a.note,
      // 恢复出来的安排同样算「已转化」：消息回到了已处理列表，
      // 并且重新挂上了有效安排。
      legacyMessageStatus: MessageStatus.converted,
      legacyConvertedToTask: true,
    );
    _items![index] = updated;
    _persist(updated, 'restored_from_recycle', detail: 'recycle -> active');
    notifyListeners();
    return updated;
  }

  /// 永久删除回收站里的记录。
  ///
  /// 如果它还挂着有效安排，只剥离消息字段——**删消息不该连带删计划**。
  bool purgeMessage(String messageId) {
    _ensureSeeded();
    final int index = _indexOfMessage(messageId);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (a.isActive) {
      // 消息永久删除，但安排还活着：只把消息字段清掉，这条记录变成手动安排。
      final Arrangement unlinked = a.copyWith(
        clearMessage: true,
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
      _items![index] = unlinked;
      _persist(unlinked, 'message_purged', detail: 'message 已删除，安排保留');
    } else {
      _items!.removeAt(index);
      _persistDelete(a.id, 'purged');
    }
    _persistOrder();
    notifyListeners();
    return true;
  }

  /// 清理回收站里超过 [retentionDays] 天的记录，返回清理条数。
  ///
  /// 应用启动时和进入回收站时各调一次（V2.7 用户指令第三节第 3 条）。
  int purgeExpired({DateTime? now, int retentionDays = 7}) {
    _ensureSeeded();
    final DateTime at = now ?? AppClock.now();
    final List<String> expired = _items!
        .where((Arrangement a) => a.isRecycled && a.isExpired(at, retentionDays: retentionDays))
        .map((Arrangement a) => a.messageId ?? a.id)
        .toList();
    for (final String id in expired) {
      purgeMessage(id);
    }
    return expired.length;
  }

  /// 适配器用：按消息对象整体覆写消息侧字段。
  ///
  /// 这是兼容层的唯一入口——旧 API 是 `setAt(index, message)`，
  /// 语义是"把这条消息换成新版本"，安排侧不能被顺手抹掉。
  bool applyMessage(InboxMessage message) {
    _ensureSeeded();
    final int index = _indexOfMessage(message.id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    Arrangement updated = a.copyWith(
      originalText: message.detail,
      messageSummary: message.summary,
      origin: message.origin,
      receivedAt: message.receivedAt,
      legacyMessageStatus: message.status,
      legacyConvertedToTask: message.convertedToTask,
    );

    if (message.isConverted || message.isArchived) {
      updated = updated.copyWith(messageState: MessageState.processed);
    } else {
      // 退回「待处理」：撤销转化 / 撤销删除走这条。
      //
      // 但这不能是无条件的——否则页面只要塞一个「待处理」的旧快照，
      // 就能把已删除的安排复活、把回收站里的消息拽回待处理。
      // 两条硬约束：
      //   1. 回收站记录只能经 [restoreFromRecycle] 或 [purgeMessage] 离开；
      //   2. 还有 `active` 安排时不能退回「没有安排」，那会凭空丢一条清单记录。
      if (a.messageState == MessageState.recycle) {
        return false;
      }
      if (a.arrangementState == ArrangementState.active) {
        return false;
      }
      updated = updated.copyWith(
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
        clearDeletedAt: true,
      );
    }
    _items![index] = updated;
    _persist(updated, 'message_updated');
    notifyListeners();
    return true;
  }

  /// 适配器用：按原下标插回一条消息（撤销删除）。
  void insertMessage(int index, InboxMessage message) {
    _ensureSeeded();
    final Arrangement arrangement = _fromMessage(message);
    final int central = _centralIndexOfMessageSlot(index);
    _items!.insert(central, arrangement);
    _persist(arrangement, 'message_inserted');
    _persistOrder();
    notifyListeners();
  }

  /// 适配器用：删除一条消息记录。
  bool removeMessage(String messageId) => purgeMessage(messageId);

  // ---------------------------------------------------------------------------
  // 写：AI 建议
  // ---------------------------------------------------------------------------

  /// 确认一条 AI 建议：虚线变实线，正式进入清单 / 概览 / 日历。
  ///
  /// B6 起**不再叫 `confirmStudyPlan`**：建议不是第四种类型，它就是一条
  /// 「还没被认下」的考试 / 任务 / 个人安排。确认动作只发生两件事：
  ///
  /// 1. `isAiSuggested = false`（建议 → 正式）；
  /// 2. 允许顺便改类型（[asType]）——AI 猜成「任务」，用户觉得其实是考试，
  ///    确认的那一刻就该能改，而不是先确认再编辑两步走。
  ///
  /// 确认之后它自动出现在三处，因为三处读的是同一份
  /// [confirmedArrangements]。
  bool confirmSuggestion(String id, {ArrangementType? asType}) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    final Arrangement a = _items![index];
    if (!a.isActive || !a.isAiSuggested) {
      return false;
    }
    // 没有类型就没法落进三类里的哪一类——不猜，原样不动。
    if (asType == null && a.arrangementType == null) {
      return false;
    }
    final Arrangement confirmed = a.copyWith(
      isAiSuggested: false,
      arrangementType: asType ?? a.arrangementType,
    );
    _items![index] = confirmed;
    _persist(confirmed, 'suggestion_confirmed', detail: 'isAiSuggested -> false');
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // 重置
  // ---------------------------------------------------------------------------

  /// 恢复初始种子（「我的 → 数据管理 → 清理演示数据」）。
  void resetToSeed() {
    final ArrangementRepository? repository = _repository;
    if (repository == null) {
      _items = null;
      notifyListeners();
      return;
    }
    // 接库时立刻重新播种并整表覆写：先置 null 再等下次读取，
    // 会让"清理"和"落库"之间出现一段库还是旧数据的窗口。
    final List<Arrangement> seed = _seed(AppClock.now());
    _items = seed;
    _enqueue(() => repository.replaceAll(seed));
    notifyListeners();
  }

  /// 丢弃状态，下次读取重新播种。
  ///
  /// 调用方有两个：三个兼容适配器的 `resetForTest()`，以及单元测试。
  /// 不加 `@visibleForTesting`：适配器在 lib 里调用它，加了反而会报
  /// 「只能在测试里用」的警告，而这条警告会掩盖真正的问题。
  void resetForTest() {
    _items = null;
  }

  /// 断开持久化并回到纯内存模式。只给测试用。
  ///
  /// 生产代码里没有"退出数据库"这个动作：库一开就是到进程结束。
  @visibleForTesting
  void detachRepositoryForTest() {
    _repository = null;
    _items = null;
    _lastWriteError = null;
  }

  // ---------------------------------------------------------------------------
  // 内部：索引与播种
  // ---------------------------------------------------------------------------

  int _indexOf(String id) {
    _ensureSeeded();
    for (int i = 0; i < _items!.length; i++) {
      if (_items![i].id == id) {
        return i;
      }
    }
    return -1;
  }

  int _indexOfMessage(String messageId) {
    _ensureSeeded();
    for (int i = 0; i < _items!.length; i++) {
      if (_items![i].messageId == messageId) {
        return i;
      }
    }
    return -1;
  }

  /// 消息投影里的第 [messageIndex] 个位置，对应中央列表的哪个下标。
  int _centralIndexOfMessageSlot(int messageIndex) {
    final List<int> indices = <int>[];
    for (int i = 0; i < _items!.length; i++) {
      if (_items![i].hasMessage) {
        indices.add(i);
      }
    }
    if (messageIndex < indices.length) {
      return indices[messageIndex];
    }
    return indices.isEmpty ? 0 : indices.last + 1;
  }

  /// 生成一个不冲突的手动安排 id。
  ///
  /// 只用微秒时间戳不够：同一微秒里连建两条（批量导入、测试里的固定时钟）
  /// 会撞主键，而 [add] 在撞主键时是**覆盖**——第二条会悄悄吃掉第一条。
  String _nextManualId() {
    final String base = 'manual-${AppClock.now().microsecondsSinceEpoch}';
    if (_indexOf(base) < 0) {
      return base;
    }
    int suffix = 2;
    while (_indexOf('$base-$suffix') >= 0) {
      suffix++;
    }
    return '$base-$suffix';
  }

  /// 清单视图里的第 [activeIndex] 个位置，对应中央列表的哪个下标。
  ///
  /// 手动删除的安排是物理移除，撤销时要把 id 与顺序都还原；
  /// 只记下标不够——中间只要少了一条就偏，所以这里每次按当时的
  /// active 序列重算。
  int _centralIndexOfActiveSlot(int activeIndex) {
    final List<int> indices = <int>[];
    for (int i = 0; i < _items!.length; i++) {
      if (_items![i].isActive) {
        indices.add(i);
      }
    }
    if (activeIndex < indices.length) {
      return indices[activeIndex];
    }
    return indices.isEmpty ? _items!.length : indices.last + 1;
  }

  /// 任务投影里的第 [taskIndex] 个位置，对应中央列表的哪个下标。
  int _centralIndexOfTaskSlot(int taskIndex) {
    final List<int> indices = <int>[];
    for (int i = 0; i < _items!.length; i++) {
      final Arrangement a = _items![i];
      if (a.isActive && a.arrangementType == ArrangementType.task) {
        indices.add(i);
      }
    }
    if (taskIndex < indices.length) {
      return indices[taskIndex];
    }
    return indices.isEmpty ? 0 : indices.last + 1;
  }

  Arrangement _fromMessage(InboxMessage message) {
    return Arrangement(
      id: message.id,
      messageId: message.id,
      originalText: message.detail,
      messageSummary: message.summary,
      origin: message.origin,
      receivedAt: message.receivedAt,
      messageState: message.isPending
          ? MessageState.pending
          : MessageState.processed,
      // 种子数据里那条「标了已转化但任务不存在」的消息（msg-003），
      // 只能落成「安排已删除」——这正是要求里「关联安排已删除」的那一档。
      arrangementState:
          message.isConverted ? ArrangementState.deleted : ArrangementState.none,
      legacyMessageStatus: message.status,
      legacyConvertedToTask: message.convertedToTask,
    );
  }

  /// 首次安装写入数据库的演示数据。
  ///
  /// 与纯内存模式用的是**同一个** [_seed]，所以"新装后的第一屏"和
  /// "项目一时的样子"完全一致——验收时看到的不是另一套数据。
  static List<Arrangement> buildInitialSeed({DateTime? now}) =>
      _seed(now ?? AppClock.now());

  /// 三份旧演示数据 → 一份中央列表。
  ///
  /// 顺序：消息 → 任务 → 日历独立事件。顺序不是随手定的：
  /// - 消息在前，`DemoInboxStore.items` 投影出来的顺序与旧种子一致；
  /// - 任务按种子顺序，清单页分组前的外观不变；
  /// - 日历独立事件最后，反正日历视图会重新排序。
  ///
  /// **不做的事**：不按 `origin` 反查消息去建立关联（消息 002 和任务 001
  /// 来源相同，但那只是"同一件事被两边演示到"，不是真的转化过——
  /// 硬连起来等于伪造用户操作）。
  static List<Arrangement> _seed(DateTime now) {
    final List<Arrangement> items = <Arrangement>[];

    for (final InboxMessage message in InboxMockData.items(now)) {
      items.add(ArrangementStore.instance._fromMessage(message));
    }

    for (final TaskItem task in TasksMockData.items(now)) {
      items.add(
        Arrangement(
          id: task.id,
          messageId: null,
          messageState: MessageState.processed,
          arrangementType: ArrangementType.task,
          arrangementTitle: task.title,
          dueAt: task.dueAt,
          dueHasTime: task.dueHasTime,
          startAt: task.startAt,
          durationMinutes: task.durationMinutes,
          isCompleted: task.isCompleted,
          arrangementState: ArrangementState.active,
          note: task.note,
          origin: task.origin,
          legacyPriority: task.priority,
          legacyCategory: task.category,
        ),
      );
    }

    for (final Arrangement seeded in CalendarSeedData.items(now)) {
      items.add(seeded);
    }

    return items;
  }
}
