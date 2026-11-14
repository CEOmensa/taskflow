import '../../core/utils/date_utils.dart';

/// 日历事件类型，决定事件卡片左侧色条与标签颜色。
enum EventType {
  course('课程'),
  exam('考试'),
  task('任务'),
  personal('个人');

  const EventType(this.label);

  final String label;
}

/// 日历事件（项目一仅用于 UI 演示）。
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
  });

  final String id;
  final String title;
  final DateTime date;
  final String startLabel;
  final String endLabel;
  final String location;
  final String note;
  final EventType type;

  String get timeRange =>
      endLabel.isEmpty ? startLabel : '$startLabel - $endLabel';

  String get dateLabel => AppDateUtils.dayLabel(date);
}
