import '../../core/utils/date_utils.dart';

/// 日历事件类型，决定时间块、圆点、色条与标签的颜色。
///
/// ## 为什么从两类回到四类（V2.1）
///
/// V2.0 初版把类型收敛成「考试 / 任务」两类，理由是「课程不是 TaskFlow 管的事」
/// 与「个人事务当普通任务记」。验收时这条被判定为**与策划案不符**：策划案要求
/// 日历同时呈现「考试、任务、个人安排、学习计划」，并且四类各有颜色语义。
///
/// 现在的处理：
/// - **考试**（橙）：有固定考期、要到场；
/// - **任务**（蓝）：自己安排时间做完的待办，与任务页同源；
/// - **个人安排**（绿）：私事，不产生任务，但需要占住时间；
/// - **学习计划**（紫）：AI 生成、需要用户确认的时间块，未确认时用虚线边框。
///
/// 「课程」仍然不单独成类——上课不产生待办，这一条 V2.0 的判断保留。
enum EventType {
  exam('考试'),
  task('任务'),
  personal('个人安排'),
  study('学习计划');

  const EventType(this.label);

  final String label;

  /// 该类型是否由任务派生（可跳转到任务详情）。
  bool get isFromTask => this == EventType.task;
}

/// 日历事件（项目一仅用于 UI 演示）。
///
/// 数据来源有两条，但**对外是一个列表**（见 `DemoCalendarStore`）：
/// 1. 任务派生：[sourceTaskId] 非空，内容随 `DemoTaskStore` 实时变化；
/// 2. 独立事件（考试 / 个人安排 / 学习计划）：存于日历自己的演示源。
class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.date,
    required this.startLabel,
    required this.type,
    this.endLabel = '',
    this.location = '',
    this.note = '',
    this.sourceTaskId,
    this.isCompleted = false,
    this.isAiSuggested = false,
  });

  final String id;
  final String title;
  final DateTime date;
  final String startLabel;
  final String endLabel;
  final String location;
  final String note;
  final EventType type;

  /// 由任务派生时，对应 `TaskItem.id`；用户点事件可以跳过去。
  final String? sourceTaskId;

  /// 关联任务是否已完成（只在 [EventType.task] 上有意义）。
  final bool isCompleted;

  /// 是否是**尚未确认**的 AI 学习计划建议。
  ///
  /// 周视图对它用虚线边框 + 「待确认」标签：AI 给的时间是建议，
  /// 没点「确认加入」之前不能画得跟已排定的计划一样实。
  final bool isAiSuggested;

  /// 从任务派生的事件。
  factory CalendarEvent.fromTask({
    required String taskId,
    required String title,
    required DateTime dueAt,
    required bool hasTime,
    required bool isCompleted,
    String note = '',
  }) {
    return CalendarEvent(
      id: 'task-$taskId',
      title: title,
      date: AppDateUtils.dateOnly(dueAt),
      // 只到日的任务没有具体时刻，显示为「全天」而不是伪造 00:00。
      startLabel: hasTime ? _hhmm(dueAt) : '全天',
      type: EventType.task,
      sourceTaskId: taskId,
      isCompleted: isCompleted,
      note: note,
    );
  }

  static String _hhmm(DateTime time) {
    final String h = time.hour.toString().padLeft(2, '0');
    final String m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get timeRange =>
      endLabel.isEmpty ? startLabel : '$startLabel - $endLabel';

  /// 紧凑时间范围：「8:00-9:50」。
  ///
  /// 周视图一天只占 1/7 屏宽，`timeRange`（「08:00 - 09:50」，13 个字符）
  /// 在 30dp 的文字宽度里必然被截成一个省略号。去掉小时的前导零、
  /// 去掉空格，9 个字符刚好放得下。
  String get compactTimeRange =>
      endLabel.isEmpty ? compactStartLabel : '$compactStartLabel-$endLabel';

  /// 去掉前导零的开始时刻：「08:00」→「8:00」。
  String get compactStartLabel =>
      startLabel.length == 5 && startLabel.startsWith('0')
          ? startLabel.substring(1)
          : startLabel;

  String get dateLabel => AppDateUtils.dayLabel(date);

  /// 只有日期没有时刻（全天事件 / 只到日的截止任务）。
  bool get isAllDay => startLabel == '全天';

  /// 把 "HH:mm" 解析为「当天第几分钟」，解析失败时返回 null。
  static int? _minutesOf(String label) {
    final List<String> parts = label.split(':');
    if (parts.length != 2) {
      return null;
    }
    final int? hour = int.tryParse(parts[0]);
    final int? minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) {
      return null;
    }
    return hour * 60 + minute;
  }

  /// 事件结束时刻（当天第几分钟）。没有结束时间时按开始时间算，
  /// 例如「23:59 提交作业」这类只有截止点的条目。
  int? get endMinutes =>
      _minutesOf(endLabel.isEmpty ? startLabel : endLabel);

  /// 开始时刻。
  int? get startMinutes => _minutesOf(startLabel);

  /// 时间块跨度（分钟）。用于周/日视图按真实比例计算块高。
  ///
  /// 没有结束时间时给 30 分钟的最小可视高度，否则「09:00 交作业」这种
  /// 单点事件会算出 0 高度、在时间轴上看不见。
  int get durationMinutes {
    final int? start = startMinutes;
    final int? end = endMinutes;
    if (start == null) {
      return 30;
    }
    if (end == null || end <= start) {
      return 30;
    }
    return end - start;
  }

  /// 是否「还没结束」：用于首页时间轴只展示“接下来”的安排，
  /// 避免晚上打开首页还看到上午已经上完的课。
  bool hasNotEndedAt(DateTime now) {
    final int? end = endMinutes;
    if (end == null) {
      return true; // 解析不了就保守显示，不隐瞒信息
    }
    return end >= now.hour * 60 + now.minute;
  }

  CalendarEvent copyWith({
    String? title,
    String? startLabel,
    String? endLabel,
    bool? isCompleted,
    bool? isAiSuggested,
  }) {
    return CalendarEvent(
      id: id,
      title: title ?? this.title,
      date: date,
      startLabel: startLabel ?? this.startLabel,
      endLabel: endLabel ?? this.endLabel,
      location: location,
      note: note,
      type: type,
      sourceTaskId: sourceTaskId,
      isCompleted: isCompleted ?? this.isCompleted,
      isAiSuggested: isAiSuggested ?? this.isAiSuggested,
    );
  }
}

/// 把 "HH:mm" 与分钟数互转的小工具（周视图拖动时间块要用）。
class ClockLabel {
  const ClockLabel._();

  /// 分钟数 → "HH:mm"。允许跨过 24:00（拖动到次日），此时回绕。
  static String of(int minutes) {
    final int normalized = ((minutes % 1440) + 1440) % 1440;
    final String h = (normalized ~/ 60).toString().padLeft(2, '0');
    final String m = (normalized % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }
}
