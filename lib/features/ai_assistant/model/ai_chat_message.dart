/// AI 会话里一条消息的角色。
enum AiRole { user, assistant }

/// 查询消息里「模型补充建议」的独立状态。
///
/// 事实由程序算好后先上屏，这一位只描述那句**可选建议**的进度。它属于
/// 单条消息，**不占用全局生成锁**：建议还在生成时用户照样能发下一条，
/// 四张卡片连点也各记各的状态，互不覆盖。
enum SuggestionStatus {
  /// 这条消息没有请求过建议（普通对话、追问）。
  none,

  /// 建议正在后台生成，气泡里显示「正在生成建议…」。
  generating,

  /// 建议已生成并追加到事实后面。
  generated,

  /// 30 秒内没生成，已请求停止；事实不受影响。
  timeout,

  /// 生成失败：推理异常、引擎失败、空输出或输出不可用。
  failed,

  /// 模型未加载，这次从未请求建议，只给出程序查询的事实。
  modelNotLoaded,
}

/// AI 结构化卡片的类型。
///
/// 只保留三种，每种都对应一条**真实存在**的代码路径：
///
/// - [list]：查询结果（今天的安排、近期考试、未完成任务的整理）。
///   只读，不写库；
/// - [analysis]：当前任务状态（完成 / 未完成 / 逾期）。只读，不写库；
/// - [createdTask]：用户明确要求、且**已经真的写进库**的一条任务。
///
/// v3.1.2 删掉了 `studyPlan` 与 `actionConfirm`：前者靠固定规则编出
/// 「晚上 19:00–20:30」这种用户没说过的时间段，后者是「点确认但什么都不做」
/// 的假流程。四张快捷卡片现在都是查询，不应该有任何写入入口。
enum AiCardKind { list, analysis, createdTask }

/// 列表卡片的行色调。业务层给语义，组件负责映射成具体颜色。
enum AiListTone { neutral, info, warning, danger, success }

/// 列表卡片的一行。
///
/// [meta] 是**已经格式化好的**说明文字（时间、地点、分组依据），
/// 由数据层拼装——卡片不自己推断时间，也不自己编状态。
class AiListRow {
  const AiListRow({
    required this.title,
    this.meta = '',
    this.badge,
    this.tone = AiListTone.neutral,
    this.arrangementId,
  });

  final String title;
  final String meta;
  final String? badge;
  final AiListTone tone;

  /// 非空表示这一行对应一条真实安排，可以点「查看」进详情。
  final String? arrangementId;
}

/// 列表卡片的一个分组（「已逾期」「今天」「即将到期（3 天内）」…）。
class AiListSection {
  const AiListSection({
    required this.heading,
    required this.rows,
    this.note,
  });

  final String heading;
  final String? note;
  final List<AiListRow> rows;

  bool get isEmpty => rows.isEmpty;
}

/// 只读列表卡片的载荷。
class AiListPayload {
  const AiListPayload({
    required this.title,
    required this.subtitle,
    required this.sections,
    this.emptyText = '',
    this.footer,
  });

  final String title;
  final String subtitle;
  final List<AiListSection> sections;

  /// 没有任何行时显示的说明（不显示空卡片）。
  final String emptyText;

  /// 底部补充说明，例如「只列出前 8 项」。
  final String? footer;

  bool get isEmpty => sections.every((AiListSection s) => s.isEmpty);
}

/// 「已创建」卡片的载荷。
class AiCreatedTaskPayload {
  const AiCreatedTaskPayload({
    required this.arrangementId,
    required this.title,
    this.note,
  });

  final String arrangementId;
  final String title;

  /// 附注，例如「这条之前加过」「时间没有设置」。
  final String? note;
}

/// 当前任务状态卡片的载荷。数字由调用方从真实数据算好后传进来。
///
/// [rangeLabel] 必须写清统计口径。v3.1.2 起它固定说明「这是当前状态，
/// 不是本周效率」——应用没有记录完成时间，算不出本周完成了多少。
class AiAnalysisPayload {
  const AiAnalysisPayload({
    required this.completed,
    required this.total,
    required this.overdue,
    required this.pending,
    required this.conclusion,
    this.rangeLabel = '当前状态 · 全部任务',
  });

  final int completed;
  final int total;
  final int overdue;
  final int pending;
  final String conclusion;
  final String rangeLabel;
}

/// 一条 AI 会话消息。
///
/// [text] 在模拟流式输出期间会被逐段替换成「已显示的部分」，
/// 因此这里用不可变对象 + copyWith，而不是可变字符串。
class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.cardKind,
    this.card,
    this.streaming = false,
    this.pending = false,
    this.suggestionStatus = SuggestionStatus.none,
  });

  final String id;
  final AiRole role;
  final String text;

  /// 结构化卡片的类型；null 表示这条消息只有文字。
  final AiCardKind? cardKind;

  /// 卡片载荷。[AiCardKind] 决定它的实际类型。
  final Object? card;

  /// 是否正在逐段显示文字。
  final bool streaming;

  /// 是否处于「思考中」（还没开始吐字）。
  final bool pending;

  /// 这条查询消息的**模型建议状态**（与事实、与全局生成锁都解耦）。
  ///
  /// 事实是程序算出来并先上屏的，不该陪着模型一起等；这一位只描述那句
  /// 可选建议的进度，供气泡显示「正在生成建议…」或最终的超时 / 失败说明。
  final SuggestionStatus suggestionStatus;

  /// 是否正在生成建议。仅为现有 UI 提供便捷判断，不再是全局锁。
  bool get suggesting => suggestionStatus == SuggestionStatus.generating;

  bool get isUser => role == AiRole.user;

  AiChatMessage copyWith({
    String? text,
    bool? streaming,
    bool? pending,
    SuggestionStatus? suggestionStatus,
    bool clearCard = false,
    AiCardKind? cardKind,
    Object? card,
  }) {
    return AiChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      cardKind: clearCard ? null : (cardKind ?? this.cardKind),
      card: clearCard ? null : (card ?? this.card),
      streaming: streaming ?? this.streaming,
      pending: pending ?? this.pending,
      suggestionStatus: suggestionStatus ?? this.suggestionStatus,
    );
  }
}
