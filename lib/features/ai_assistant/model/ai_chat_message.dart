import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/task_item.dart';

/// AI 会话里一条消息的角色。
enum AiRole { user, assistant }

/// AI 结构化卡片的类型（策划案 6.3-C 的四种卡片）。
enum AiCardKind { taskQuery, examQuery, studyPlan, analysis, actionConfirm }

/// 任务查询卡片的载荷。
class AiTaskQueryPayload {
  const AiTaskQueryPayload({
    required this.tasks,
    required this.title,
    required this.subtitle,
  });

  final List<TaskItem> tasks;
  final String title;
  final String subtitle;
}

/// 考试查询卡片的载荷。
///
/// 考试在本项目里不是 [TaskItem]，而是日历事件（[CalendarEvent]），
/// 所以单独一个载荷。卡片外观仍复用 [AiResponseCard] 外壳。
class AiExamQueryPayload {
  const AiExamQueryPayload({required this.exams, required this.now});

  final List<CalendarEvent> exams;
  final DateTime now;
}

/// 学习计划卡片的载荷。
class AiStudyPlanPayload {
  const AiStudyPlanPayload({
    required this.dateLabel,
    required this.timeRange,
    required this.content,
    required this.durationLabel,
    this.conflictLabel,
  });

  final String dateLabel;
  final String timeRange;
  final String content;
  final String durationLabel;
  final String? conflictLabel;
}

/// 数据分析卡片的载荷。数字由调用方从共享演示数据算好后传进来。
class AiAnalysisPayload {
  const AiAnalysisPayload({
    required this.completed,
    required this.total,
    required this.overdue,
    required this.pending,
    required this.conclusion,
    this.rangeLabel = '全部演示任务',
  });

  final int completed;
  final int total;
  final int overdue;
  final int pending;
  final String conclusion;
  final String rangeLabel;
}

/// 操作确认卡片的载荷（三级操作）。
class AiConfirmPayload {
  const AiConfirmPayload({
    required this.operation,
    required this.impact,
    required this.description,
  });

  final String operation;
  final String impact;
  final String description;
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

  bool get isUser => role == AiRole.user;

  AiChatMessage copyWith({
    String? text,
    bool? streaming,
    bool? pending,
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
    );
  }
}
