import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/dashboard_highlight.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/data/demo_calendar_store.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 首页不自己硬编码一份数据：概览统计从**传入的任务列表**与日历演示数据聚合。
///
/// 任务列表由调用方传入（首页传 [DemoTaskStore.instance].items），
/// 保证首页和任务页看的是同一份数据——评审曾指出「两页数据互相矛盾」。
/// 这里刻意**不**在内部默认读全局单例：那样 `snapshot(fixedNow)` 会取到
/// 按真实时间播种的数据，日期对不上，测试也没法控制。
///
/// 第十一轮删掉了课程口径：`todayCourses` / `courses` 两个字段连同
/// `CourseItem` 模型一起移除。首页概览因此从「今日课程」改为「今日日程」，
/// 统计的是**今天日历上的安排条数**（考试 + 任务），与日历页同一个数据源。
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.todayPending,
    required this.todayCompleted,
    required this.todayEventCount,
    required this.examName,
    required this.examCountdownDays,
    required this.pendingTotal,
    required this.highlights,
    required this.todayTasks,
    required this.todayEvents,
  });

  final int todayPending;
  final int todayCompleted;

  /// 今天日历上的安排条数（考试 + 任务）。
  ///
  /// 原来这个位置是 `todayCourses`（今天有几节课）。课程不再是一个分类，
  /// 换成「今天有几项安排」——它同时覆盖考试和任务，口径比原来更宽也更准。
  final int todayEventCount;

  final String examName;
  final int examCountdownDays;
  final int pendingTotal;
  final List<DashboardHighlight> highlights;
  final List<TaskItem> todayTasks;
  final List<CalendarEvent> todayEvents;
}

class DashboardMockData {
  const DashboardMockData._();

  static DashboardSnapshot snapshot(
    DateTime now,
    List<TaskItem> tasks,
  ) {
    final DateTime base = now;
    final List<TaskItem> taskList = tasks;
    // 与日历页读同一份数据：任务改动、日历改动都会立刻反映到概览。
    final List<CalendarEvent> events = DemoCalendarStore.instance.events;

    final Iterable<TaskItem> todayTasks =
        taskList.where((TaskItem task) => task.isToday(base));
    final int todayPending = todayTasks
        .where((TaskItem task) => task.status(base) != TaskStatus.completed)
        .length;
    final int todayCompleted = todayTasks
        .where((TaskItem task) => task.status(base) == TaskStatus.completed)
        .length;

    final List<CalendarEvent> todayEvents = events
        .where((CalendarEvent event) => AppDateUtils.isSameDay(event.date, base))
        .toList();

    final List<CalendarEvent> exams = events
        .where((CalendarEvent e) =>
            e.type == EventType.exam &&
            !AppDateUtils.dateOnly(e.date)
                .isBefore(AppDateUtils.dateOnly(base)))
        .toList()
      ..sort((CalendarEvent a, CalendarEvent b) => a.date.compareTo(b.date));

    final CalendarEvent? nextExam = exams.isEmpty ? null : exams.first;

    final List<DashboardHighlight> highlights = <DashboardHighlight>[];
    for (final TaskItem task in taskList) {
      if (task.status(base) == TaskStatus.overdue) {
        highlights.add(DashboardHighlight(
          id: 'hl-${task.id}',
          title: task.title,
          subtitle: '${task.categoryLabel} · 已过截止时间',
          timeLabel: task.dueLabel,
          kind: HighlightKind.overdue,
          taskId: task.id,
        ));
      } else if (!task.isCompleted && task.isToday(base)) {
        highlights.add(DashboardHighlight(
          id: 'hl-${task.id}',
          title: task.title,
          subtitle: '${task.categoryLabel} · ${task.priorityLabel}',
          timeLabel: task.dueLabel,
          kind: HighlightKind.dueSoon,
          taskId: task.id,
        ));
      }
    }
    // V2.1 起事件恢复四类，提醒文案按类型给，而不是笼统的「有件事」。
    for (final CalendarEvent event in todayEvents) {
      // 任务事件已经在上面按任务状态生成过一条，这里跳过，避免同一件事
      // 在「重要事项」里出现两次。
      if (event.type == EventType.task) {
        continue;
      }
      highlights.add(DashboardHighlight(
        id: 'hl-${event.id}',
        title: event.title,
        subtitle: switch (event.type) {
          EventType.exam => '考试提醒',
          EventType.personal => '个人安排',
          EventType.study => event.isAiSuggested ? '学习计划 · 待确认' : '学习计划',
          EventType.task => '任务截止提醒',
        },
        timeLabel: event.startLabel,
        kind: HighlightKind.reminder,
        eventId: event.id,
      ));
    }

    return DashboardSnapshot(
      todayPending: todayPending,
      todayCompleted: todayCompleted,
      todayEventCount: todayEvents.length,
      examName: nextExam?.title ?? '暂无考试安排',
      examCountdownDays: nextExam == null
          ? 0
          : AppDateUtils.daysUntil(nextExam.date, base),
      pendingTotal:
          taskList.where((TaskItem t) => !t.isCompleted).length,
      highlights: highlights,
      todayTasks: taskList
          .where((TaskItem task) => task.isToday(base))
          .toList(),
      todayEvents: todayEvents,
    );
  }
}
