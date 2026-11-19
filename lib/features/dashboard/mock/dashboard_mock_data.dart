import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/focus_entry.dart';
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
///
/// V2.5 把「重要事项」「今日学习安排」「今日待办」三块合并成一份
/// [focusEntries]：三块各有一套筛选逻辑时，同一条任务会同时出现在两处，
/// 任务与它派生出的日历事件也会各出现一次。合并后按「逾期的先处理、
/// 再看今天、最后看接下来几天」排序，一条内容只出现一次。
class DashboardSnapshot {
  const DashboardSnapshot({
    required this.todayPending,
    required this.todayCompleted,
    required this.todayEventCount,
    required this.examName,
    required this.examCountdownDays,
    required this.pendingTotal,
    required this.focusEntries,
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

  /// 「重点与今日安排」的全部行，已按「逾期 → 今日 → 即将到来」排好序。
  ///
  /// 顺序在这里定死，页面不再排序：排序规则散到组件里，两处显示就会不一致。
  final List<FocusEntry> focusEntries;

  final List<TaskItem> todayTasks;
  final List<CalendarEvent> todayEvents;
}

class DashboardMockData {
  const DashboardMockData._();

  /// 「即将到来」往前看几天。
  ///
  /// 3 天：大学里的作业、实验报告、小测多数在这个尺度内，看完这三天基本
  /// 就能安排出本周节奏；再往后放，一屏就塞不下，「重点」也就不重点了。
  static const int soonHorizonDays = 3;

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
      focusEntries: focusEntriesFor(base, taskList, events),
      todayTasks: taskList
          .where((TaskItem task) => task.isToday(base))
          .toList(),
      todayEvents: todayEvents,
    );
  }

  /// 生成「重点与今日安排」的行。
  ///
  /// 抽成 public 是为了让单元测试能只测这一层（不用 pump 整页）：
  /// 分组、去重、排序是这一块的**全部规则**，把它们埋在 `build()` 里
  /// 就只能靠截图肉眼校验。
  static List<FocusEntry> focusEntriesFor(
    DateTime now,
    List<TaskItem> tasks,
    List<CalendarEvent> events,
  ) {
    final List<_Candidate> candidates = <_Candidate>[
      ..._taskCandidates(now, tasks),
      ..._eventCandidates(now, events),
    ];

    candidates.sort((_Candidate a, _Candidate b) {
      final int byGroup = a.entry.group.index.compareTo(b.entry.group.index);
      if (byGroup != 0) {
        return byGroup;
      }
      final int byTime = a.minuteKey.compareTo(b.minuteKey);
      return byTime != 0 ? byTime : a.entry.title.compareTo(b.entry.title);
    });

    return candidates
        .map((_Candidate c) => c.entry)
        .toList(growable: false);
  }

  static List<_Candidate> _taskCandidates(
    DateTime now,
    List<TaskItem> tasks,
  ) {
    final List<_Candidate> result = <_Candidate>[];
    for (final TaskItem task in tasks) {
      // 已完成的任务不进这一块（2026-11-18 用户定）。
      //
      // 这一块回答的是「还有什么要处理」，做完的事不再是待处理项：勾掉之后
      // 那一行立刻走人，是「确实办完了」的最直接反馈；留在列表里反而会让人
      // 以为还有活没干。勾选动作本身有底部提示条 + 4 秒撤销兜底，
      // 不会出现「点没了、也不知道点中了什么」。
      if (task.isCompleted) {
        continue;
      }

      final DateTime? due = task.dueAt;
      final FocusGroup group;
      final FocusStatus status;

      if (task.isOverdue(now)) {
        group = FocusGroup.overdue;
        status = FocusStatus.overdue;
      } else if (due == null) {
        // 没有截止时间的任务不进这一块：这里回答的是「什么时候要做完」，
        // 没有时间的任务放进来只能占位。
        continue;
      } else if (AppDateUtils.isSameDay(due, now)) {
        group = FocusGroup.today;
        status = FocusStatus.dueToday;
      } else {
        final int offset = AppDateUtils.daysUntil(due, now);
        if (offset > soonHorizonDays) {
          continue;
        }
        group = FocusGroup.soon;
        status = FocusStatus.pending;
      }

      result.add(_Candidate(
        entry: FocusEntry(
          id: 'focus-task-${task.id}',
          title: task.title,
          timeLabel: task.dueLabelAt(now),
          status: status,
          group: group,
          taskId: task.id,
        ),
        minuteKey: _minuteKeyOf(due, now),
      ));
    }
    return result;
  }

  static List<_Candidate> _eventCandidates(
    DateTime now,
    List<CalendarEvent> events,
  ) {
    final List<_Candidate> result = <_Candidate>[];
    for (final CalendarEvent event in events) {
      // 任务派生事件（`sourceTaskId` 非空 / 类型为任务）就是任务在日历上的
      // 投影，一律跳过、由任务那条代表它——这就是「同一任务只出现一次」。
      //
      // 去重**只认 sourceTaskId 这条真实关联，绝不按标题合并**：
      // 「高数第 4 章复习」（学习计划）和「线性代数期中考复习」（任务）
      // 名字很像，却是两件不同的事；按名字合并会把用户真正要做的准备吞掉。
      if (event.type == EventType.task || event.sourceTaskId != null) {
        continue;
      }

      final int offset = AppDateUtils.daysUntil(event.date, now);
      final FocusGroup group;
      if (offset < 0) {
        continue;
      } else if (offset == 0) {
        // 今天已经结束的安排不再占位（晚上打开首页不该还顶着上午的考试）。
        if (!event.hasNotEndedAt(now)) {
          continue;
        }
        group = FocusGroup.today;
      } else if (offset <= soonHorizonDays) {
        group = FocusGroup.soon;
      } else {
        continue;
      }

      result.add(_Candidate(
        entry: FocusEntry(
          id: 'focus-event-${event.id}',
          title: event.title,
          timeLabel: _eventTimeLabel(event, now),
          status: _eventStatus(event),
          group: group,
          eventId: event.id,
        ),
        minuteKey: _minuteKeyOf(event.date, now) + (event.startMinutes ?? 0),
      ));
    }
    return result;
  }

  /// 事件的日期时间文案：`今天 08:00 - 09:50`。
  ///
  /// 全天事件只给日期，不补一个它没有的 `00:00`。
  static String _eventTimeLabel(CalendarEvent event, DateTime now) {
    final String day = AppDateUtils.dayOnlyLabel(event.date, now);
    if (event.isAllDay) {
      return day;
    }
    return '$day ${event.timeRange}';
  }

  static FocusStatus _eventStatus(CalendarEvent event) {
    switch (event.type) {
      case EventType.exam:
        return FocusStatus.exam;
      case EventType.personal:
        return FocusStatus.personal;
      case EventType.study:
        return event.isAiSuggested
            ? FocusStatus.studyPending
            : FocusStatus.study;
      case EventType.task:
        // 到不了：任务派生事件在上面的循环里已经跳过。
        return FocusStatus.pending;
    }
  }

  /// 排序用的分钟键：「相对今天第几天 × 1440 + 当天第几分钟」。
  ///
  /// 不用 `DateTime.compareTo` 直接比：事件只有「日期 + 字符串时刻」，
  /// 任务有完整 `DateTime`，两者要放进同一个序里比，得先换成同一个单位。
  static int _minuteKeyOf(DateTime? when, DateTime now) {
    if (when == null) {
      return 1 << 30; // 没时间的排最后
    }
    return AppDateUtils.daysUntil(when, now) * 1440 + when.hour * 60 + when.minute;
  }
}

/// 排序用的中间结构：行 + 时间键。
///
/// 只剩两个字段：已完成的任务在进列表前就被排除了，排序不再需要「完成标记」
/// 做次级键（V2.5 定稿口径，见 `docs/v2.5_change_plan.md` 第八节）。
class _Candidate {
  const _Candidate({
    required this.entry,
    required this.minuteKey,
  });

  final FocusEntry entry;
  final int minuteKey;
}
