import '../../core/utils/app_clock.dart';
import '../../core/utils/date_utils.dart';
import 'message_origin.dart';

// 来源相关的类型（`MessageSource` / `MessageSourceType` / `MessageOrigin`）
// 定义在 message_origin.dart，这里转出去，避免消息与任务各自维护一套来源。
export 'message_origin.dart';

/// 消息处理状态（对齐策划案 4.4）。
///
/// V2.0 只有「待处理 / 已识别 / 已转任务 / 已归档」四态，验收指出与策划案
/// 的「待识别、待确认、已生成任务、疑似重复」不一致，且缺「AI 提取中 /
/// 识别失败」这两个**过程态**。
///
/// 现在六个状态按「用户在等什么」划分：
///
/// | 状态 | 用户在等什么 |
/// |---|---|
/// | [analyzing] | 等 AI 出结果（转圈中） |
/// | [failed] | 识别没成功，要自己看原文 |
/// | [review] | 结果出来了，等他确认 |
/// | [duplicate] | 可能是重复的，等他判断要不要建 |
/// | [converted] | 已经变成任务，没事了 |
/// | [archived] | 处理完了但没建任务（例如只是通知） |
enum MessageStatus {
  analyzing('AI 提取中'),
  failed('识别失败'),
  review('待确认'),
  duplicate('疑似重复'),
  converted('已生成任务'),
  archived('已归档');

  const MessageStatus(this.label);

  final String label;
}

/// 收集箱消息（项目一仅用于 UI 演示）。
class InboxMessage {
  const InboxMessage({
    required this.id,
    this.origin = MessageOrigin.unknown,
    required this.summary,
    required this.detail,
    required this.receivedAt,
    required this.status,
    this.convertedToTask = false,
    this.convertedTaskId,
  });

  final String id;

  /// 这条消息从哪来：应用 / 类型（群聊、私聊、其他）/ 群名称 / 发送人。
  ///
  /// 默认 [MessageOrigin.unknown]：老模拟数据没有来源字段时照常显示
  /// 「来源未知」，不报错、不留空白。**任何字段都不能从 [summary] 或
  /// [detail] 的正文里猜**——正文里的「学习委员：」是文本，不是发送人。
  final MessageOrigin origin;
  final String summary;
  final String detail;

  /// 原文正文。
  ///
  /// 消息详情只显示这一份，**不再显示 [summary]**（V2.5，真机反馈第 1 条）：
  /// 摘要只是列表卡片上的短标题，详情里再出现一次等于同一句话说两遍。
  ///
  /// `detail` 这个名字是历史包袱（曾经用来区别于「摘要」），语义上它就是
  /// 原文；保留字段名是为了不动搜索、转任务面板与种子数据，对外统一用
  /// [rawText] 读。
  String get rawText => detail.trim();

  /// 是否有原文。为空时详情显示「暂无原文」，**绝不拿 [summary] 顶替**。
  bool get hasRawText => rawText.isNotEmpty;
  final DateTime receivedAt;
  final MessageStatus status;
  final bool convertedToTask;

  /// 转化出来的那条演示任务的 id（`TaskItem.id`）。
  ///
  /// 消息不再被删掉，而是留下来标成「已转化」，靠这个字段与任务建立关联：
  /// 用户点开消息能知道它变成了哪一条任务，撤销时也能精确删掉那一条。
  /// 种子数据里那条已转化的消息没有对应任务，所以允许为空。
  final String? convertedTaskId;

  /// 是否已经转化为任务。
  ///
  /// 用 `status` 与 `convertedToTask` 两个字段交叉判断：演示数据里两者可能
  /// 只对上其中一个（例如历史种子数据只标了布尔位），任何一处成立都算已转化，
  /// 避免「明明转化过、再右滑又能创建一次」。
  bool get isConverted =>
      convertedToTask || status == MessageStatus.converted;

  /// 是否已归档。
  ///
  /// **归档与转化是互斥的两种「已处理」**：归档只表示「这条消息处理完了、
  /// 不需要建任务」，所以它不计入「已转化」，也不会关联任何任务。
  /// 转过任务的消息即使状态被写成 `archived`，仍按「已转化」算——任务是真的
  /// 存在过的，不能靠改个状态把它从统计里抹掉。
  bool get isArchived =>
      !convertedToTask && status == MessageStatus.archived;

  /// 是否还没处理完。
  ///
  /// 「未处理」不是一种状态，而是**四个状态的集合**：AI 还在提取、提取失败、
  /// 等用户确认、疑似重复。它们的共同点是「这条消息还需要用户做点什么」。
  ///
  /// 这一条很关键：概览页的「待处理消息」、消息页的「未处理」筛选、
  /// 「我的 → 消息」格子三处读的都是它，口径必须只有一个。
  bool get isPending =>
      !isConverted &&
      status != MessageStatus.archived;

  /// AI 还在提取中。
  bool get isAnalyzing => status == MessageStatus.analyzing;

  /// 识别失败，需要用户看原文自己判断。
  bool get isFailed => status == MessageStatus.failed;

  /// 识别出结果、等用户确认。
  bool get isReview => status == MessageStatus.review;

  /// 疑似重复，等用户判断。
  bool get isDuplicate => status == MessageStatus.duplicate;

  /// 归档：只改状态，**不创建任务、不改写原文**。
  ///
  /// 收口成一个具名方法而不是到处写 `copyWith(status: ...)`：归档的语义是
  /// 「保留原文、只标记处理完毕」，这一点值得在类型上体现出来。
  InboxMessage archive() => copyWith(status: MessageStatus.archived);

  /// 演示阶段用：转化后把状态改掉，原始文案一字不动（用户仍能点开看原文）。
  InboxMessage copyWith({
    String? id,
    MessageOrigin? origin,
    String? summary,
    String? detail,
    DateTime? receivedAt,
    MessageStatus? status,
    bool? convertedToTask,
    String? convertedTaskId,
    // 撤销转化要把状态和关联一起退回，光靠 `?? this.x` 表达不了「置空」。
    bool clearConversion = false,
  }) {
    return InboxMessage(
      id: id ?? this.id,
      origin: origin ?? this.origin,
      summary: summary ?? this.summary,
      detail: detail ?? this.detail,
      receivedAt: receivedAt ?? this.receivedAt,
      status: status ?? this.status,
      convertedToTask:
          clearConversion ? false : (convertedToTask ?? this.convertedToTask),
      convertedTaskId:
          clearConversion ? null : (convertedTaskId ?? this.convertedTaskId),
    );
  }

  /// 来源应用名（详情页标题用）。
  ///
  /// 只给应用名，不带群名和发送人：标题栏宽度有限，长群名会把标题挤成两行。
  /// 四个字段的完整来源在正文的 `MessageOriginBlock` 里逐行列出。
  /// 连应用都不知道时写「来源未知」，不写「应用未知」——标题上「未知」就是未知。
  String get sourceLabel => origin.app?.label ?? '来源未知';

  String get statusLabel => status.label;

  String get receivedLabel =>
      AppDateUtils.relativeLabel(receivedAt, AppClock.now());
}
