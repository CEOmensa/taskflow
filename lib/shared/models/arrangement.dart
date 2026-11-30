import '../../core/utils/date_utils.dart';
import 'arrangement_type.dart';
import 'calendar_event.dart';
import 'inbox_message.dart';
import 'message_line.dart';
import 'task_item.dart';

/// 类型枚举住在 `arrangement_type.dart`（避免与日历事件互相 import）。
/// 这里 re-export，调用方照旧 `import 'arrangement.dart'` 就能拿到它。
export 'arrangement_type.dart';

/// 一条消息是**怎么进来的**（项目五）。
///
/// 这一维回答的是「这条消息的来源可信度」：同一条微信消息，可能是用户
/// 手动照着抄进来的，也可能是 Android 系统通知里抓到的。前者用户自己
/// 负责，后者受系统通知内容限制（可能没有群名、没有发送人）。
///
/// 界面必须在详情里写出这一项，因为它是「我们到底读到了什么」的诚实交代：
/// 系统通知 = 只能拿到通知栏那几行，**不是**应用内部的完整聊天记录。
///
/// - [manual]：手动录入 / 导入 / 历史演示数据 / 非消息类安排（默认值）；
/// - [notification]：由 Android `NotificationListenerService` 收到的系统通知。
enum CaptureChannel {
  manual('手动录入'),
  notification('系统通知');

  const CaptureChannel(this.label);

  final String label;
}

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

/// 回收站里这条记录**是从哪一侧删掉的**（V2.11）。
///
/// 记录来源，所以必须记下来，不能靠 `messageId` 或 `arrangementState`
/// 反推——那会把「消息页删了一条已有安排的消息」误判成「从清单删的安排」。
/// 项目三 D1 起新删除两侧保留期**统一 7 天**，但来源仍要区分：[checklist]
/// 删除时安排与原消息成对进站并一起清理，[message] 删除只归档消息、安排继续有效。
/// 旧版已进回收站的数据由 [RecycleRetentionPolicy] 单独承载，不在这里改语义。
///
/// - [checklist]：清单 / 详情 / 日历主动删除安排，安排与关联消息成对进站，7 天；
/// - [message]：消息页单独删消息，安排继续有效，7 天；
/// - [legacy]：v2 库里已有的回收记录，来源无从判断。
///   **不参与自动清理**，只允许用户手动恢复 / 永久删除。
enum RecycleSource {
  checklist('清单删除'),
  message('消息删除'),
  legacy('历史记录');

  const RecycleSource(this.label);

  final String label;
}

/// 一条回收项**按什么期限清理**（项目三补验，v4 起落库）。
///
/// [recycleSource] 决定删除时是"成对处理"还是"只归档消息"；
/// 本枚举决定"什么时候自动清"，两者不能混成一个字段。
///
/// - [current7]：v4 起的新删除，以及 v3 已明确标来源的项，统一 7 天；
/// - [legacyChecklist30]：旧版清单侧回收项，沿用原来的 30 天（按原 `deletedAt`）；
/// - [legacyMessage7]：旧版消息侧回收项，原本就是 7 天；
/// - [unknown]：来源不明的历史项，**不参与自动清理**；
/// - [active]：不在回收站。
enum RecycleRetentionPolicy {
  active('未删除', null),
  current7('新版 7 天', 7),
  legacyChecklist30('旧版清单 30 天', 30),
  legacyMessage7('旧版消息 7 天', 7),
  unknown('历史记录', null);

  const RecycleRetentionPolicy(this.label, this.retentionDays);

  final String label;

  /// 自动清理期限；`null` 表示不自动清理。
  final int? retentionDays;

  bool get autoPurgeEligible => retentionDays != null;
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
/// [legacyCategory]、[messageSummary]。
/// 它们记录在 `docs/b1_migration_notes.md` 的「兼容限制」里。
///
/// B6 删掉了 `legacyCalendarType`：那个字段只为第四类「学习计划」而存在，
/// 类型体系收口后已经没有可表达的东西。
class Arrangement {
  const Arrangement({
    required this.id,
    this.messageId,
    this.originalText = '',
    this.messageSummary = '',
    this.notificationTitle = '',
    this.messageLines = const <MessageLine>[],
    this.notificationExtraText = '',
    this.notificationRevision = 0,
    this.notificationKey = '',
    this.originPackage = '',
    this.bodyMerged = false,
    this.messageLinesUnknown = false,
    this.origin,
    this.captureChannel = CaptureChannel.manual,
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
    this.recycleSource,
    this.recycleRetentionPolicy = RecycleRetentionPolicy.unknown,
    this.note = '',
    this.location = '',
    this.isAiSuggested = false,
    this.legacyMessageStatus,
    this.legacyConvertedToTask = false,
    this.legacyPriority = TaskPriority.medium,
    this.legacyCategory = TaskCategory.personal,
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
  ///
  /// 项目五补充：从系统通知收来的消息里，它是**本地生成**的（系统标题本身
  /// 是主题才直接用；否则从正文提主题，再不行用正文开头）。生成规则见
  /// `data/notifications/notification_title.dart`。
  final String messageSummary;

  /// 系统通知的原始标题，原样保留（只有通知收来的消息才有）。
  ///
  /// 它可能是发送人、群名或应用自拟的标题，**绝不参与** [suggestedTitle]
  /// 的拼装，只用于详情页的「系统通知标题」一行——这样「标题是发送人」
  /// 时，这个事实不会因为重启或换了一种展示方式就丢掉。
  final String notificationTitle;

  /// 系统通知里携带的结构化消息（V2.18）。
  ///
  /// 每条各自带正文 / 发送人 / 时间，详情页按顺序逐条展示——这样
  /// 「张三说的」和「李四说的」不会被拼成一段、再统一署名给最后一个人。
  ///
  /// 为空有两种含义，用 [messageLinesUnknown] 区分：
  /// - 本版收的普通通知：系统本来就没有结构化消息；
  /// - V2.17 及以前收的消息：当时**没有逐条记录**，无从判断系统给过什么。
  final List<MessageLine> messageLines;

  /// 结构化消息之外、系统另外给的有效文本（V2.18）。
  ///
  /// 通知里 `text` / `bigText` / `textLines` 有时包含结构化消息里没有的行
  /// （例如更早的历史行）。这些行**不丢**，但也不塞进任何一条消息里——
  /// 单独存，界面上标成「系统通知里另外提供的文本」。
  final String notificationExtraText;

  /// 这是同一通知的第几次内容变化（V2.18）。0 = 第一次收到。
  ///
  /// 通知被更新、且旧内容无法就地扩展时（例如「派送中」变成「已送达」），
  /// 新内容另存为一条消息，旧记录原样保留——这个序号让详情页能说清
  /// 「它是同一通知的后续更新，之前那条还在」。
  final int notificationRevision;

  /// `StatusBarNotification.key`（V2.18）。同一通知的多次投递共用它。
  ///
  /// **只用来把「同一条通知的更新」串起来**，不用来认定两条消息是同一句话。
  final String notificationKey;

  /// 系统通知的来源应用包名（V2.18.2）。
  ///
  /// 只用于**判断身份**（这条新通知是不是那条旧消息），不用于展示：
  /// 界面上显示的是 [MessageOrigin.appName]。空串 = 不知道来源包名，
  /// 此时任何"同一条消息"的推断都必须保守，不能凭正文相近就合并。
  final String originPackage;

  /// 正文是否由系统通知里的多个字段合并而成（V2.18）。
  ///
  /// 合并只去掉重复行，不改写任何一行；界面据此说明「这段正文是合并来的，
  /// 不是应用内部的聊天原文」。
  final bool bodyMerged;

  /// 这条通知消息是否**没有**逐条记录（V2.17 及以前的历史数据）。
  ///
  /// 历史行的 `notification_messages` 是 NULL。界面写「历史数据未记录
  /// 逐条发送人」，绝不拿已有的发送人反向填充。
  final bool messageLinesUnknown;

  /// 来源（应用 / 类型 / 群名 / 发送人四件套，缺字段就留空，**不猜**）。
  final MessageOrigin? origin;

  /// 这条消息是怎么进来的（项目五）。
  ///
  /// 只对消息有意义；手动创建的安排恒为 [CaptureChannel.manual]。
  /// 详情页据此写出「接收方式」，让用户知道正文来自系统通知栏，
  /// 而不是应用内部的聊天记录。
  final CaptureChannel captureChannel;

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

  /// 回收来源。不在回收站时为 null；历史数据可能非空但值为 [RecycleSource.legacy]。
  final RecycleSource? recycleSource;

  /// 自动清理期限策略。与 [recycleSource] 分开存，避免"来源"字段背两套语义。
  ///
  /// 默认 `unknown` 是保守值：手工构造、未明确标策略的历史项不会被自动清理。
  final RecycleRetentionPolicy recycleRetentionPolicy;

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

  /// 新删除项与旧消息项的默认保留天数；旧清单项由策略字段覆盖为 30 天。
  static const int recycleRetentionDaysValue = 7;

  /// 实际生效的保留天数。
  ///
  /// v4 起优先读 [recycleRetentionPolicy]；未标策略但有明确来源的旧内存对象
  /// 仍按 7 天兼容，来源不明的项不会进入自动清理（见 [autoPurgeEligible]）。
  int get recycleRetentionDays =>
      recycleRetentionPolicy.retentionDays ?? recycleRetentionDaysValue;

  /// 是否允许自动过期清理。
  ///
  /// [unknown] / [active] 一律 false：不猜期限，也不凭旧 `legacy` 标签清数据。
  bool get autoPurgeEligible =>
      recycleRetentionPolicy.autoPurgeEligible ||
      (recycleRetentionPolicy == RecycleRetentionPolicy.unknown &&
          (recycleSource == RecycleSource.checklist ||
              recycleSource == RecycleSource.message));

  /// 旧清单项到期时仍按清单侧语义整行清除。
  bool get purgeAsChecklist =>
      recycleRetentionPolicy == RecycleRetentionPolicy.legacyChecklist30 ||
      (recycleSource == RecycleSource.checklist &&
          recycleRetentionPolicy != RecycleRetentionPolicy.legacyMessage7);

  /// 回收站里还剩几天自动删除（不足 1 天按 1 天算，负数按 0）。
  int remainingDays(DateTime now, {int? retentionDays}) {
    final int days = retentionDays ?? recycleRetentionDays;
    final DateTime? deleted = deletedAt;
    if (deleted == null) {
      return days;
    }
    final int left = days - now.difference(deleted).inDays;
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
  ///
  /// 默认按这条记录自己的来源取期限；显式传 [retentionDays] 时仍先过
  /// [autoPurgeEligible]——来源未知的历史项不接受任何自动清理。
  bool isExpired(DateTime now, {int? retentionDays}) {
    if (!autoPurgeEligible) {
      return false;
    }
    final DateTime? deleted = deletedAt;
    if (deleted == null) {
      return false;
    }
    return now.difference(deleted).inDays >=
        (retentionDays ?? recycleRetentionDays);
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
  ///
  /// ## 三类的时间语义（B6 收口）
  ///
  /// 同一个 [dueAt] 字段，三种读法：
  ///
  /// | 类型 | `dueAt` 是什么 | 块的起止 |
  /// |---|---|---|
  /// | 任务 | **截止时刻** | 有 `startAt` → 从 startAt 起算；否则「截止 − 耗时」到截止 |
  /// | 考试 / 个人安排 | **开始时刻** | 从 dueAt 起算，加时长 |
  ///
  /// 任务的 `dueHasTime == false`（只知道哪天交）投影成「全天」，
  /// 不伪造 00:00——伪造出来的块会在时间轴上占住凌晨，看起来像真有安排。
  CalendarEvent? toEvent() {
    if (!isActive || dueAt == null) {
      return null;
    }
    // 类型缺失属于数据异常：宁可不在日历上画，也不要随便归到「个人安排」。
    final ArrangementType? type = arrangementType;
    if (type == null) {
      return null;
    }
    final DateTime date = AppDateUtils.dateOnly(dueAt!);
    final int? duration =
        (durationMinutes != null && durationMinutes! > 0) ? durationMinutes : null;

    String startLabel;
    String endLabel = '';

    if (type == ArrangementType.task) {
      if (startAt != null) {
        // 「提前开始」是真的有起点：块从 startAt 起，到 startAt + 耗时。
        final int start = startAt!.hour * 60 + startAt!.minute;
        startLabel = ClockLabel.of(start);
        if (duration != null) {
          endLabel = ClockLabel.of(start + duration);
        }
      } else if (!dueHasTime) {
        startLabel = '全天';
      } else {
        final int dueMinutes = dueAt!.hour * 60 + dueAt!.minute;
        if (duration != null) {
          // 只有截止时刻：块的起点是「截止 − 耗时」，夹到 0 点避免回绕。
          startLabel = ClockLabel.of((dueMinutes - duration).clamp(0, 1439));
          endLabel = ClockLabel.of(dueMinutes);
        } else {
          // 连耗时都没有：画成一个点（最小高度），不凭空拉长一小时。
          startLabel = ClockLabel.of(dueMinutes);
        }
      }
    } else {
      if (!dueHasTime) {
        startLabel = '全天';
      } else {
        final int dueMinutes = dueAt!.hour * 60 + dueAt!.minute;
        startLabel = ClockLabel.of(dueMinutes);
        if (duration != null) {
          endLabel = ClockLabel.of((dueMinutes + duration).clamp(0, 1439));
        }
      }
    }

    return CalendarEvent(
      id: id,
      title: arrangementTitle ?? '',
      date: date,
      startLabel: startLabel,
      endLabel: endLabel,
      location: location,
      note: note,
      type: type,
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
      notificationTitle: notificationTitle,
      messageLines: messageLines,
      notificationExtraText: notificationExtraText,
      notificationRevision: notificationRevision,
      notificationKey: notificationKey,
      originPackage: originPackage,
      bodyMerged: bodyMerged,
      messageLinesUnknown: messageLinesUnknown,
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
    String? notificationTitle,
    List<MessageLine>? messageLines,
    String? notificationExtraText,
    int? notificationRevision,
    String? notificationKey,
    String? originPackage,
    bool? bodyMerged,
    bool? messageLinesUnknown,
    MessageOrigin? origin,
    CaptureChannel? captureChannel,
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
    RecycleSource? recycleSource,
    RecycleRetentionPolicy? recycleRetentionPolicy,
    String? note,
    String? location,
    bool? isAiSuggested,
    MessageStatus? legacyMessageStatus,
    bool? legacyConvertedToTask,
    TaskPriority? legacyPriority,
    TaskCategory? legacyCategory,
    bool clearMessage = false,
    bool clearArrangement = false,
    bool clearDueAt = false,
    bool clearStartAt = false,
    bool clearDuration = false,
    bool clearDeletedAt = false,
    bool clearRecycleSource = false,
    bool clearRecyclePolicy = false,
  }) {
    return Arrangement(
      id: id ?? this.id,
      messageId: clearMessage ? null : (messageId ?? this.messageId),
      originalText: clearMessage ? '' : (originalText ?? this.originalText),
      messageSummary: clearMessage ? '' : (messageSummary ?? this.messageSummary),
      notificationTitle:
          clearMessage ? '' : (notificationTitle ?? this.notificationTitle),
      messageLines: clearMessage
          ? const <MessageLine>[]
          : (messageLines ?? this.messageLines),
      notificationExtraText:
          clearMessage ? '' : (notificationExtraText ?? this.notificationExtraText),
      notificationRevision:
          clearMessage ? 0 : (notificationRevision ?? this.notificationRevision),
      notificationKey:
          clearMessage ? '' : (notificationKey ?? this.notificationKey),
      originPackage: clearMessage ? '' : (originPackage ?? this.originPackage),
      bodyMerged: clearMessage ? false : (bodyMerged ?? this.bodyMerged),
      messageLinesUnknown:
          clearMessage ? false : (messageLinesUnknown ?? this.messageLinesUnknown),
      origin: clearMessage ? null : (origin ?? this.origin),
      // 消息部分被清掉之后就不再是「通知来的消息」了：这条记录只剩安排。
      captureChannel: clearMessage
          ? CaptureChannel.manual
          : (captureChannel ?? this.captureChannel),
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
      recycleSource:
          (clearArrangement || clearRecycleSource) ? null : (recycleSource ?? this.recycleSource),
      recycleRetentionPolicy: (clearArrangement || clearRecycleSource || clearRecyclePolicy)
          ? RecycleRetentionPolicy.active
          : (recycleRetentionPolicy ?? this.recycleRetentionPolicy),
      note: note ?? this.note,
      location: location ?? this.location,
      isAiSuggested: isAiSuggested ?? this.isAiSuggested,
      legacyMessageStatus: legacyMessageStatus ?? this.legacyMessageStatus,
      legacyConvertedToTask: legacyConvertedToTask ?? this.legacyConvertedToTask,
      legacyPriority: legacyPriority ?? this.legacyPriority,
      legacyCategory: legacyCategory ?? this.legacyCategory,
    );
  }
}
