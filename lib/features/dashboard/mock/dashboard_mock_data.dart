import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/course_item.dart';
import '../../../shared/models/dashboard_highlight.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/mock/calendar_mock_data.dart';
import '../../tasks/mock/tasks_mock_data.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 首页不自己硬编码一份数据：概览统计从任务 / 日历的演示数据聚合而来，
/// 保证「不在多个页面重复硬编码同一份数据」。
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.todayPending,
    required this.todayCompleted,
    required this.todayCourses,
    required this.examName,
    required this.examCountdownDays,
    required this.pendingTotal,
    required this.highlights,
    required this.courses,
  });

  final int todayPending;
  final int todayCompleted;
  final int todayCourses;
  final String examName;
  final int examCountdownDays;
  final int pendingTotal;
  final List<DashboardHighlight> highlights;
  final List<CourseItem> courses;
}

class DashboardMockData {
  const DashboardMockData._();

  static DashboardSnapshot snapshot([DateTime? now]) {
    final DateTime base = now ?? DateTime.now();
    final List<TaskItem> tasks = TasksMockData.items(base);
    final List<CalendarEvent> events = CalendarMockData.items(base);

    final Iterable<TaskItem> todayTasks =
        tasks.where((TaskItem task) => task.isToday(base));
    final int todayPending = todayTasks
        .where((TaskItem task) => task.status(base) != TaskStatus.completed)
        .length;
    final int todayCompleted = todayTasks
        .where((TaskItem task) => task.status(base) == TaskStatus.completed)
        .length;

    final List<CalendarEvent> todayEvents = events
        .where((CalendarEvent event) => AppDateUtils.isSameDay(event.date, base))
        .toList();
    final int courseCount =
        todayEvents.where((CalendarEvent e) => e.type == EventType.course).length;

    final List<CalendarEvent> exams = events
        .where((CalendarEvent e) =>
            e.type == EventType.exam &&
            !AppDateUtils.dateOnly(e.date)
                .isBefore(AppDateUtils.dateOnly(base)))
        .toList()
      ..sort((CalendarEvent a, CalendarEvent b) => a.date.compareTo(b.date));

    final CalendarEvent? nextExam = exams.isEmpty ? null : exams.first;

    final List<DashboardHighlight> highlights = <DashboardHighlight>[];
    for (final TaskItem task in tasks) {
      if (task.status(base) == TaskStatus.overdue) {
        highlights.add(DashboardHighlight(
          id: 'hl-${task.id}',
          title: task.title,
          subtitle: '${task.categoryLabel} · 已过截止时间',
          timeLabel: task.dueLabel,
          kind: HighlightKind.overdue,
        ));
      } else if (!task.isCompleted && task.isToday(base)) {
        highlights.add(DashboardHighlight(
          id: 'hl-${task.id}',
          title: task.title,
          subtitle: '${task.categoryLabel} · ${task.priorityLabel}',
          timeLabel: task.dueLabel,
          kind: HighlightKind.dueSoon,
        ));
      }
    }
    for (final CalendarEvent event in todayEvents) {
      if (event.type == EventType.exam || event.type == EventType.task) {
        highlights.add(DashboardHighlight(
          id: 'hl-${event.id}',
          title: event.title,
          subtitle: event.type == EventType.exam ? '考试提醒' : '任务截止提醒',
          timeLabel: event.startLabel,
          kind: HighlightKind.reminder,
        ));
      }
    }

    return DashboardSnapshot(
      todayPending: todayPending,
      todayCompleted: todayCompleted,
      todayCourses: courseCount,
      examName: nextExam?.title ?? '暂无考试安排',
      examCountdownDays: nextExam == null
          ? 0
          : AppDateUtils.daysUntil(nextExam.date, base),
      pendingTotal:
          tasks.where((TaskItem t) => !t.isCompleted).length,
      highlights: highlights,
      courses: const <CourseItem>[
        CourseItem(
          id: 'course-001',
          name: '高等数学',
          startLabel: '08:00',
          endLabel: '09:50',
          location: '博雅楼 A203',
          teacher: '王老师',
        ),
        CourseItem(
          id: 'course-002',
          name: '电路分析实验',
          startLabel: '14:00',
          endLabel: '16:30',
          location: '电工电子实验中心 305',
          teacher: '李老师',
        ),
      ],
    );
  }
}
