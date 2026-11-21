import 'package:flutter/foundation.dart';

import '../../core/utils/app_clock.dart';
import '../../features/calendar/data/demo_calendar_seed.dart';
import '../../features/inbox/mock/inbox_mock_data.dart';
import '../../features/tasks/mock/tasks_mock_data.dart';
import '../models/arrangement.dart';
import '../models/calendar_event.dart';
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

  /// 全部 active 记录（含未确认的 AI 建议）。
  ///
  /// 这个口径给**日历**用：模型提的学习计划必须继续出现在日历的建议区
  /// （虚线 + 「待确认」），所以不能在这里过滤掉。清单与概览要用
  /// [confirmedArrangements]。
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
    _items![index] = _items![index].copyWith(
      isCompleted: !_items![index].isCompleted,
    );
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
      _items![index] = a.copyWith(
        clearMessage: true,
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
    } else {
      _items!.removeAt(index);
    }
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
  /// - [updateTask] 吃 `TaskItem`，那个模型里没有「类型」这个维度；
  /// - 改类型必须顺带清掉 [Arrangement.legacyCalendarType]。
  ///   一条老「学习计划」（历史第四类）改成任务后若不清，日历仍会按
  ///   紫色虚线画它，而清单里写的是任务——两边又对不上。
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
    _items![index] = a.copyWith(
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      clearDueAt: dueAt == null,
      dueHasTime: dueAt == null ? true : dueHasTime,
      durationMinutes: durationMinutes,
      clearDuration: durationMinutes == null,
      note: note ?? '',
      clearLegacyCalendarType: true,
    );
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
      notifyListeners();
      return true;
    }
    final int at = (index ?? 0).clamp(0, arrangements.length);
    _items!.insert(_centralIndexOfActiveSlot(at), restored);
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
    _items![index] = a.copyWith(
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
      _items![index] = a.copyWith(
        arrangementState: ArrangementState.deleted,
        messageState: MessageState.processed,
      );
    } else {
      _items!.removeAt(index);
    }
    notifyListeners();
    return true;
  }

  /// 撤销删除：按原下标插回（手动安排）或把软删除的重新激活（有消息的）。
  void restoreArrangement(TaskItem task, int taskIndex) {
    _ensureSeeded();
    final int existing = _indexOf(task.id);
    if (existing >= 0) {
      _items![existing] = _items![existing].copyWith(
        arrangementState: ArrangementState.active,
        isCompleted: task.isCompleted,
      );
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
      if (a.startAt != null) {
        _items![index] = a.copyWith(startAt: at(start));
      } else if (duration == null || duration <= 0) {
        _items![index] = a.copyWith(dueAt: at(start));
      } else {
        _items![index] = a.copyWith(dueAt: at((start + duration).clamp(0, 1439)));
      }
      notifyListeners();
      return true;
    }

    // 考试 / 个人安排：dueAt 就是块的起点，整体平移，时长不变。
    final DateTime due = a.dueAt!;
    _items![index] = a.copyWith(
      dueAt: DateTime(due.year, due.month, due.day, start ~/ 60, start % 60),
    );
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
      legacyCalendarType: null,
      // 消息侧的「已转化」标记要同步打上：这条 API 是一次完整操作
      // （建安排 + 消息进已处理），不像页面那条「先建、延迟改状态」的流程。
      legacyMessageStatus: MessageStatus.converted,
      legacyConvertedToTask: true,
      legacyCategory: type == ArrangementType.task
          ? a.legacyCategory
          : TaskCategory.personal,
    );
    _items![index] = updated;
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
    _items![index] = a.copyWith(
      messageState: MessageState.processed,
      legacyMessageStatus: MessageStatus.archived,
      legacyConvertedToTask: false,
    );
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
    _items![index] = a.copyWith(
      messageState: MessageState.recycle,
      deletedAt: now ?? AppClock.now(),
    );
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
    _items![index] = a.copyWith(
      messageState: a.arrangementState == ArrangementState.none
          ? MessageState.pending
          : MessageState.processed,
      clearDeletedAt: true,
    );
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
      _items![index] = a.copyWith(
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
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
      legacyCalendarType: null,
      // 恢复出来的安排同样算「已转化」：消息回到了已处理列表，
      // 并且重新挂上了有效安排。
      legacyMessageStatus: MessageStatus.converted,
      legacyConvertedToTask: true,
    );
    _items![index] = updated;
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
      _items![index] = a.copyWith(
        clearMessage: true,
        messageState: MessageState.processed,
        clearDeletedAt: true,
      );
    } else {
      _items!.removeAt(index);
    }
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
    notifyListeners();
    return true;
  }

  /// 适配器用：按原下标插回一条消息（撤销删除）。
  void insertMessage(int index, InboxMessage message) {
    _ensureSeeded();
    final Arrangement arrangement = _fromMessage(message);
    final int central = _centralIndexOfMessageSlot(index);
    _items!.insert(central, arrangement);
    notifyListeners();
  }

  /// 适配器用：删除一条消息记录。
  bool removeMessage(String messageId) => purgeMessage(messageId);

  // ---------------------------------------------------------------------------
  // 写：日历独立事件
  // ---------------------------------------------------------------------------

  /// 新增一条日历独立事件（考试 / 个人安排；AI 建议的学习计划也走这里）。
  void addEvent(CalendarEvent event) {
    _ensureSeeded();
    final int? start = event.startMinutes;
    final int? end = event.endLabel.isEmpty ? null : event.endMinutes;
    final DateTime base = event.date;
    final int startMinutes = start ?? 0;
    add(
      Arrangement(
        id: event.id,
        messageId: null,
        messageState: MessageState.processed,
        arrangementType: ArrangementType.fromEventType(event.type),
        legacyCalendarType:
            event.type == EventType.study ? EventType.study : null,
        arrangementTitle: event.title,
        dueAt: DateTime(
          base.year,
          base.month,
          base.day,
          startMinutes ~/ 60,
          startMinutes % 60,
        ),
        dueHasTime: !event.isAllDay,
        durationMinutes:
            (end != null && start != null && end > start) ? end - start : null,
        arrangementState: ArrangementState.active,
        note: event.note,
        location: event.location,
        isAiSuggested: event.isAiSuggested,
      ),
    );
  }

  /// 确认 AI 建议的学习计划（虚线变实线）。
  bool confirmStudyPlan(String id) {
    _ensureSeeded();
    final int index = _indexOf(id);
    if (index < 0) {
      return false;
    }
    _items![index] = _items![index].copyWith(isAiSuggested: false);
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // 重置
  // ---------------------------------------------------------------------------

  /// 恢复初始种子（「我的 → 数据管理 → 清理演示数据」）。
  void resetToSeed() {
    _items = null;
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

    for (final CalendarEvent event in CalendarSeedData.items(now)) {
      final int? start = event.startMinutes;
      final int? end = event.endLabel.isEmpty ? null : event.endMinutes;
      final DateTime base = event.date;
      final int startMinutes = start ?? 0;
      items.add(
        Arrangement(
          id: event.id,
          messageId: null,
          messageState: MessageState.processed,
          arrangementType: ArrangementType.fromEventType(event.type),
          legacyCalendarType:
              event.type == EventType.study ? EventType.study : null,
          arrangementTitle: event.title,
          dueAt: DateTime(
            base.year,
            base.month,
            base.day,
            startMinutes ~/ 60,
            startMinutes % 60,
          ),
          dueHasTime: !event.isAllDay,
          durationMinutes:
              (end != null && start != null && end > start) ? end - start : null,
          arrangementState: ArrangementState.active,
          note: event.note,
          location: event.location,
          isAiSuggested: event.isAiSuggested,
        ),
      );
    }

    return items;
  }
}
