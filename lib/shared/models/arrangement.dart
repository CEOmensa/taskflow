import '../../core/utils/date_utils.dart';
import 'calendar_event.dart';
import 'inbox_message.dart';
import 'task_item.dart';

/// 消息状态（V2.7 三态，互斥）。
///
/// 这是**消息这条轴**的状态，与 [ArrangementState] 是两个独立的维度：
/// 一条消息可以在回收站里但仍然挂着有效的清单安排（`recycle` + `active`）。
/// 不要用一个字段同时表示「已处理」和「在回收站」——那样已处理列表里
/// 迟早会冒出回收站的内容。
enum MessageState {
  pending('待处理'),
  processed('已处理'),
  recycle('回收站');

  const MessageState(this.label);

  final String label;
}

/// 安排状态（V2.7 三态）。
///
/// - [none]：不挂安排。待处理消息、只标了「转化为已处理」的消息都是这一档。
/// - [active]：清单里能看到、日历上能画出来、概览里能勾选的那一条。
/// - [deleted]：曾经有过安排，后来被删了。消息仍留在已处理列表，
///   界面显示「关联安排已删除」，且不允许重复生成。
enum ArrangementState {
  none('未生成'),
  active('有效'),
  deleted('已删除');

  const ArrangementState(this.label);

  final String label;
}

/// 安排的三个类型。**全应用只有这三个**（V2.7 用户定稿）。
///
/// V2.1 曾有四类（多一个「学习计划」），V2.7 起删除：AI 推荐的学习内容
/// 必须落进这三类之一，不再有第四种实体。
enum ArrangementType {
  exam('考试'),
  task('任务'),
  personal('个人安排');

  const ArrangementType(this.label);

  final String label;

  /// 投影到日历时用的类型。
  ///
  /// 「任务」是唯一一类「由清单派生」的事件（[EventType.isFromTask]），
  /// 在日历上要能点回清单详情，所以它走单独的 id 前缀。
  EventType get eventType {
    switch (this) {
      case ArrangementType.exam:
        return EventType.exam;
      case ArrangementType.task:
        return EventType.task;
      case ArrangementType.personal:
        return EventType.personal;
    }
  }

  static ArrangementType? fromEventType(EventType type) {
    switch (type) {
      case EventType.exam:
        return ArrangementType.exam;
      case EventType.task:
        return ArrangementType.task;
      case EventType.personal:
        return ArrangementType.personal;
      // 「学习计划」已从类型体系删除。历史数据仍可能存在（种子里的三条），
      // 过渡期归到「个人安排」，并用 [Arrangement.legacyCalendarType]
      // 保住原来的紫色/虚线渲染，到 B6 统一改成三类后这个分支一起删。
      case EventType.study:
        return ArrangementType.personal;
    }
  }
}

/// **全应用唯一的安排实体**（V2.7，决策 56）。
///
/// ## 为什么它看起来"字段很多"
///
/// 因为它同时承担两件事：
///
/// 1. **消息视角的记录**——可能有原文、来源、接收时间，但还没有安排
///    （待处理消息、只标了「转化为已处理」的消息）。这一档
///    `messageId != null` 且 `arrangementState == none`。
/// 2. **一条安排**——有标题、时刻、耗时，能出现在清单 / 概览 / 日历。
///
/// 如果按"只装正式安排"来设计，上面第 1 类就无处存放，消息域被迫再留一份
/// 列表——那正是 V2.1–V2.6 一路修「两边数据不一样」的根源。
///
/// ## 三条必须守住的规则
///
/// - [messageState] 与 [arrangementState] **是两条独立的轴**，不许合并；
/// - 同一 [messageId] 同时最多一条 [ArrangementState.active]；
/// - 手动创建的安排（快速添加 / 清单页）`messageId == null`，
///   `messageState == processed`，**不得出现在任何消息查询结果里**。
///   消息域一律用 `messageId != null` 过滤，不能只看 [messageState]。
///
/// ## 兼容字段（B1 引入，后续批次删除）
///
/// 下面这些字段只为「投影回旧模型时与原值逐字一致」，不参与新界面：
/// [legacyMessageStatus]、[legacyConvertedToTask]、[legacyPriority]、
/// [legacyCategory]、[legacyCalendarType]、[messageSummary]。
/// 它们记录在 `docs/b1_migration_notes.md` 的「兼容限制」里。
class Arrangement {
  const Arrangement({
    required this.id,
    this.messageId,
    this.originalText = '',
    this.messageSummary = '',
    this.origin,
    this.receivedAt,
    required this.messageState,
    this.arrangementType,
    this.arrangementTitle,
    this.dueAt,
    this.dueHasTime = true,
    this.startAt,
    this.durationMinutes,
    this.isCompleted = false,
    required this.arrangementState,
    this.deletedAt,
    this.note = '',
    this.location = '',
    this.isAiSuggested = false,
    this.legacyMessageStatus,
    this.legacyConvertedToTask = false,
    this.legacyPriority = TaskPriority.medium,
    this.legacyCategory = TaskCategory.personal,
    this.legacyCalendarType,
  });

  /// 记录主键。消息派生的记录用消息 id（`msg-001`），
  /// 手动创建的安排用任务 id，日历独立事件用事件 id（`exam-001`）。
  final String id;

  /// 原消息 id。**null 表示这条记录不是消息**（手动创建 / 日历独立事件）。
  ///
  /// 消息域的所有查询都必须以它为准：
  /// `items.where((a) => a.messageId != null)`，
  /// 不能写成 `messageState != pending`——手动安排的 `messageState` 也是
  /// `processed`，按状态过滤会让它们混进已处理列表。
  final String? messageId;

  /// 原文。为空表示没有原文（界面显示「暂无原文」，绝不拿摘要顶替）。
  final String originalText;

  /// 卡片上那句短标题。
  ///
  /// 这是**展示用**字段，不是原文：详情只显示 [originalText]。
  /// 保留它是因为消息卡片一直靠它做「扫一眼」的短行，直接拿原文首行
  /// 会在窄屏上截得很难看。B3 重做卡片时可以重新考虑。
  final String messageSummary;

  /// 来源（应用 / 类型 / 群名 / 发送人四件套，缺字段就留空，**不猜**）。
  final MessageOrigin? origin;

  /// 消息接收时间。
  final DateTime? receivedAt;

  final MessageState messageState;

  /// 安排类型；[ArrangementState.none] 时为 null。
  final ArrangementType? arrangementType;

  /// 安排名称；[ArrangementState.none] 时为 null。
  final String? arrangementTitle;

  /// 截止时间。
  ///
  /// 对「任务」来说它是**截止时刻**，对考试 / 个人安排来说它是**开始的时刻**
  /// （它们是"被占住的一段"，没有截止语义）。
  final DateTime? dueAt;

  /// [dueAt] 是否精确到分钟。false 表示「只知道哪一天」，投影时显示「全天」。
  final bool dueHasTime;

  /// 计划开始时刻（可空）。
  ///
  /// 「提前开始」不等于「提前截止」：有的任务 14:00 开始做、23:59 截止。
  /// 为空时日历按 `截止 − 耗时` 反推块的起点（V2.6 决策 53）。
  final DateTime? startAt;

  /// 预计耗时（分钟）。可空 = 未设置，**不补默认值**。
  final int? durationMinutes;

  final bool isCompleted;

  final ArrangementState arrangementState;

  /// 进回收站的时间。不在回收站时为 null。
  final DateTime? deletedAt;

  final String note;
  final String location;
  final bool isAiSuggested;

  // ---------- 兼容字段（B1 过渡，B3/B4/B6 删除） ----------

  /// 旧的六态消息状态（AI 提取中 / 识别失败 / 待确认 / 疑似重复 / 已生成任务 / 已归档）。
  ///
  /// [MessageState] 只有三态，装不下这六个标签；而 B1 不许改界面，
  /// 所以先把原值留着给投影用。
  final MessageStatus? legacyMessageStatus;

  /// 旧的 `convertedToTask` 布尔位。种子数据里有「标了已转化但任务不存在」的记录
  /// （`msg-003`），这个位是它唯一的痕迹。
  final bool legacyConvertedToTask;

  final TaskPriority legacyPriority;
  final TaskCategory legacyCategory;

  /// 旧的日历类型。只可能且只为「学习计划」而存在：它是第四类，
  /// V2.7 已从 [ArrangementType] 删除，但种子数据里还有三条。
  /// 过渡期用它保住紫色 + 虚线渲染，B6 一起删。
  final EventType? legacyCalendarType;

  // ---------- 派生 ----------

  /// 这条记录是不是一条消息。
  bool get hasMessage => messageId != null;

  /// 手动创建的安排（无消息来源）。
  bool get isManual => messageId == null;

  /// 清单 / 概览 / 日历该不该显示它。
  bool get isActive => arrangementState == ArrangementState.active;

  /// 在回收站里。
  bool get isRecycled => messageState == MessageState.recycle;

  /// 曾经有安排、现在被删了。
  bool get isArrangementDeleted =>
      arrangementState == ArrangementState.deleted;

  bool get hasArrangement => arrangementState != ArrangementState.none;

  /// 回收站里还剩几天自动删除（不足 1 天按 1 天算，负数按 0）。
  int remainingDays(DateTime now, {int retentionDays = 7}) {
    final DateTime? deleted = deletedAt;
    if (deleted == null) {
      return retentionDays;
    }
    final int left = retentionDays - now.difference(deleted).inDays;
    return left < 0 ? 0 : left;
  }

  /// 标题候选（**不含占位符**）：安排名称 → 消息摘要 → 原文首个非空行。
  ///
  /// 三条来源按可信度排：已有安排就用安排名；没有安排时消息摘要本来就是
  /// 给人看的那行短句；再退到原文首行（超 20 字截断）。
  ///
  /// 全部为空返回空串——**不猜**。要不要显示「（无名称）」由界面决定，
  /// 数据层不产出给人看的占位文案（用 [displayTitle] 才带占位符）。
  String get suggestedTitle {
    final String title = (arrangementTitle ?? '').trim();
    if (title.isNotEmpty) {
      return title;
    }
    final String summary = messageSummary.trim();
    if (summary.isNotEmpty) {
      return summary;
    }
    for (final String line in originalText.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.isEmpty) {
        // 原文可能以空行开头，跳过空行继续找第一行有字的内容。
        continue;
      }
      return trimmed.length > 20 ? '${trimmed.substring(0, 20)}…' : trimmed;
    }
    return '';
  }

  /// 展示用标题：候选全空时才写「（无名称）」。
  ///
  /// 卡片、详情面板标题、二次确认文案统一读它——同一张卡片在三处
  /// 显示不同名字，用户会以为看的是两条不同的消息。
  String get displayTitle {
    final String candidate = suggestedTitle;
    return candidate.isEmpty ? '（无名称）' : candidate;
  }

  /// 是否已超过保留期（回收站自动清理用）。
  bool isExpired(DateTime now, {int retentionDays = 7}) {
    final DateTime? deleted = deletedAt;
    if (deleted == null) {
      return false;
    }
    return now.difference(deleted).inDays >= retentionDays;
  }

  // ---------- 投影（只读） ----------

  /// 投影成清单 / 概览用的 [TaskItem]。
  ///
  /// 只在 [isActive] 时返回；否则 null（删掉的安排不该出现在清单里）。
  ///
  /// **不会**把考试 / 个人安排硬塞进 `homework` / `examReview` 这些旧分类：
  /// [legacyCategory] 原样带回，那是历史数据的原值，不是根据类型重新推断的。
  TaskItem? toTask() {
    if (!isActive) {
      return null;
    }
    return TaskItem(
      id: id,
      title: arrangementTitle ?? '',
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      priority: legacyPriority,
      category: legacyCategory,
      isCompleted: isCompleted,
      note: note,
      startAt: startAt,
      durationMinutes: durationMinutes,
      origin: origin,
    );
  }

  /// 投影成日历事件。
  ///
  /// 只在 [isActive] 且有时刻信息时返回；`dueAt == null` 的安排
  /// （只写了名字、没定时间）不进日历——日历是按时间排的视图。
  CalendarEvent? toEvent() {
    if (!isActive || dueAt == null) {
      return null;
    }
    final EventType eventType = legacyCalendarType ?? arrangementType!.eventType;
    final DateTime date = AppDateUtils.dateOnly(dueAt!);
    final int? duration = durationMinutes;

    String startLabel;
    String endLabel = '';

    if (eventType == EventType.task && startAt != null) {
      final int start = startAt!.hour * 60 + startAt!.minute;
      startLabel = ClockLabel.of(start);
      if (duration != null && duration > 0) {
        endLabel = ClockLabel.of(start + duration);
      }
    } else if (!dueHasTime) {
      // 只到日：整天的事，不伪造 00:00。
      startLabel = '全天';
    } else {
      final int dueMinutes = dueAt!.hour * 60 + dueAt!.minute;
      if (eventType == EventType.task && duration != null && duration > 0) {
        // 任务只有截止时刻：块的起点是「截止 − 耗时」，夹到 0 点避免回绕。
        startLabel = ClockLabel.of((dueMinutes - duration).clamp(0, 1439));
        endLabel = ClockLabel.of(dueMinutes);
      } else {
        startLabel = ClockLabel.of(dueMinutes);
        if (duration != null && duration > 0) {
          endLabel = ClockLabel.of((dueMinutes + duration).clamp(0, 1439));
        }
      }
    }

    return CalendarEvent(
      id: eventType == EventType.task ? 'task-$id' : id,
      title: arrangementTitle ?? '',
      date: date,
      startLabel: startLabel,
      endLabel: endLabel,
      location: location,
      note: note,
      type: eventType,
      sourceTaskId: eventType == EventType.task ? id : null,
      isCompleted: isCompleted,
      isAiSuggested: isAiSuggested,
    );
  }

  /// 投影成消息列表用的 [InboxMessage]。
  ///
  /// 只在 [hasMessage] 时返回——手动安排没有原文、没有来源，
  /// 硬造一条消息只会污染消息域。
  InboxMessage? toInboxMessage() {
    final String? mid = messageId;
    if (mid == null) {
      return null;
    }
    return InboxMessage(
      id: mid,
      origin: origin ?? MessageOrigin.unknown,
      summary: messageSummary,
      detail: originalText,
      receivedAt: receivedAt ?? DateTime(1970),
      status: legacyMessageStatus ??
          (messageState == MessageState.pending
              ? MessageStatus.review
              : MessageStatus.archived),
      // 「是否已转化」以消息侧的标记为准，**不要**看安排是否 active：
      // 转化流程是先建安排、延迟 260ms 再改消息状态（给卡片留回弹节拍），
      // 若这里跟着 active 变 true，卡片会在面板关闭的一瞬间就消失——
      // 那段「先滑回原位再移出列表」的过渡就没了。
      convertedToTask: legacyConvertedToTask,
      // 安排与消息共用同一个 id（消息派生的记录以消息 id 为主键），
      // 所以「关联安排 id」就是这里；没有有效安排时为 null。
      convertedTaskId: isActive ? id : null,
    );
  }

  // ---------- 写入 ----------

  /// 拷贝，并支持**显式清空**。
  ///
  /// 光有 `x ?? this.x` 表达不了「把原值设为空：清空截止时间、清空耗时、
  /// 删掉安排、移出回收站」这四种操作，所以每种都有对应的 clear 参数。
  Arrangement copyWith({
    String? id,
    String? messageId,
    String? originalText,
    String? messageSummary,
    MessageOrigin? origin,
    DateTime? receivedAt,
    MessageState? messageState,
    ArrangementType? arrangementType,
    String? arrangementTitle,
    DateTime? dueAt,
    bool? dueHasTime,
    DateTime? startAt,
    int? durationMinutes,
    bool? isCompleted,
    ArrangementState? arrangementState,
    DateTime? deletedAt,
    String? note,
    String? location,
    bool? isAiSuggested,
    MessageStatus? legacyMessageStatus,
    bool? legacyConvertedToTask,
    TaskPriority? legacyPriority,
    TaskCategory? legacyCategory,
    EventType? legacyCalendarType,
    bool clearMessage = false,
    bool clearArrangement = false,
    bool clearDueAt = false,
    bool clearStartAt = false,
    bool clearDuration = false,
    bool clearDeletedAt = false,
    bool clearLegacyCalendarType = false,
  }) {
    return Arrangement(
      id: id ?? this.id,
      messageId: clearMessage ? null : (messageId ?? this.messageId),
      originalText: clearMessage ? '' : (originalText ?? this.originalText),
      messageSummary: clearMessage ? '' : (messageSummary ?? this.messageSummary),
      origin: clearMessage ? null : (origin ?? this.origin),
      receivedAt: clearMessage ? null : (receivedAt ?? this.receivedAt),
      messageState: clearMessage ? MessageState.processed : (messageState ?? this.messageState),
      arrangementType: clearArrangement ? null : (arrangementType ?? this.arrangementType),
      arrangementTitle: clearArrangement ? null : (arrangementTitle ?? this.arrangementTitle),
      dueAt: (clearArrangement || clearDueAt) ? null : (dueAt ?? this.dueAt),
      dueHasTime: (clearArrangement || clearDueAt) ? true : (dueHasTime ?? this.dueHasTime),
      startAt: (clearArrangement || clearStartAt) ? null : (startAt ?? this.startAt),
      durationMinutes:
          (clearArrangement || clearDuration) ? null : (durationMinutes ?? this.durationMinutes),
      isCompleted: isCompleted ?? this.isCompleted,
      arrangementState:
          clearArrangement ? ArrangementState.none : (arrangementState ?? this.arrangementState),
      deletedAt: (clearArrangement || clearDeletedAt) ? null : (deletedAt ?? this.deletedAt),
      note: note ?? this.note,
      location: location ?? this.location,
      isAiSuggested: isAiSuggested ?? this.isAiSuggested,
      legacyMessageStatus: legacyMessageStatus ?? this.legacyMessageStatus,
      legacyConvertedToTask: legacyConvertedToTask ?? this.legacyConvertedToTask,
      legacyPriority: legacyPriority ?? this.legacyPriority,
      legacyCategory: legacyCategory ?? this.legacyCategory,
      legacyCalendarType: (clearArrangement || clearLegacyCalendarType)
          ? null
          : (legacyCalendarType ?? this.legacyCalendarType),
    );
  }
}
