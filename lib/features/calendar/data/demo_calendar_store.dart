import 'package:flutter/foundation.dart';

import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/task_item.dart';
import '../../tasks/data/demo_task_store.dart';
import 'demo_calendar_seed.dart';

/// 日历的**唯一演示数据源**（考试 / 任务 / 个人安排 / 学习计划）。
///
/// ## 为什么要有这一层
///
/// V2.0 初版里日历自己调 `CalendarMockData.items()` 造了 8 条事件，任务页用的是
/// `DemoTaskStore` 的 15 条任务。两套数据毫无关系，于是出现这些现象：
///
/// - 用户在任务页加了一条「明天交实验报告」，日历上什么也没有；
/// - 在任务页删掉一条任务，日历上的「提交高数习题」还在；
/// - 概览页的今日统计、日历的今日事件、AI 的数据分析各算各的。
///
/// 现在收口成一处：**任务事件从 [DemoTaskStore] 实时派生**，其余三类（考试 /
/// 个人安排 / 学习计划）存在这里。对外只暴露一个合并后的 [events]。
///
/// ## 派生而不是复制
///
/// 任务变化时不重建事件列表，而是每次读 `events` 现算。理由：
/// 派生保证「只有一份真相」，复制就必然有同步失败的那一天。
/// 代价是每次读取都要遍历一遍任务（项目一的演示数据量在几十条，可以接受；
/// 接真库时换成 SQL 视图或索引查询即可）。
class DemoCalendarStore extends ChangeNotifier {
  DemoCalendarStore._() {
    DemoTaskStore.instance.addListener(_onTasksChanged);
  }

  static final DemoCalendarStore instance = DemoCalendarStore._();

  /// 非任务派生的三类事件（考试 / 个人安排 / 学习计划）。
  List<CalendarEvent>? _own;

  void _ensureSeeded() {
    _own ??= CalendarSeedData.items(AppClock.now());
  }

  /// 任务发生变化：把通知转发出去，日历与概览跟着重绘。
  void _onTasksChanged() {
    notifyListeners();
  }

  /// 全部事件（任务派生 + 独立事件），按「日期 → 开始时刻」排序。
  ///
  /// 「全天」排在同一天的最前面：它没有具体时刻，排在 08:00 后面会让人
  /// 以为是下午的事。
  List<CalendarEvent> get events {
    _ensureSeeded();
    final List<CalendarEvent> merged = <CalendarEvent>[
      ..._taskEvents(),
      ..._own!,
    ];
    merged.sort(_compare);
    return List<CalendarEvent>.unmodifiable(merged);
  }

  /// 按 id 查一条事件，找不到返回 null。
  ///
  /// 首页「重要事项」拿到的是一份展示用的快照，点进去要按 id 回源头取
  /// 最新值——快照里的 `isCompleted`、时间都可能已经变了。
  /// 任务派生事件的 id 形如 `task-<任务id>`，与独立事件共用这个查询。
  CalendarEvent? eventById(String id) {
    for (final CalendarEvent event in events) {
      if (event.id == id) {
        return event;
      }
    }
    return null;
  }

  /// 把任务列表里**有截止时间**的任务派生成日历事件。
  ///
  /// 没有截止时间的任务不进日历：日历是「按时间排的视图」，
  /// 一条没有时间信息的待办放进来只能占位，反而让人以为它今天要做。
  List<CalendarEvent> _taskEvents() {
    final List<CalendarEvent> result = <CalendarEvent>[];
    for (final TaskItem task in DemoTaskStore.instance.items) {
      final DateTime? due = task.dueAt;
      if (due == null) {
        continue;
      }
      result.add(_eventOfTask(task, due));
    }
    return result;
  }

  CalendarEvent _eventOfTask(TaskItem task, DateTime due) {
    final int dueMinutes = due.hour * 60 + due.minute;
    String startLabel;
    String endLabel = '';

    if (task.startAt != null) {
      // 有明确的计划开始时间：就是一块「14:00-16:00」的安排。
      final DateTime start = task.startAt!;
      final int startMinutes = start.hour * 60 + start.minute;
      startLabel = ClockLabel.of(startMinutes);
      final int? duration = task.durationMinutes;
      if (duration != null && duration > 0) {
        endLabel = ClockLabel.of(startMinutes + duration);
      }
    } else if (task.dueHasTime) {
      // 只有截止时刻：按「预计耗时」反推块的起点，画出一个截止前的时段。
      final int? duration = task.durationMinutes;
      if (duration != null && duration > 0) {
        // 耗时比「截止时刻到零点」还长时（例如 00:30 截止、预计 2 小时），
        // `due - duration` 会变成负数，`ClockLabel.of` 一回绕就把块画到
        // 23:00 去了——轴外。夹到 0 点，块的起点就是当天最早。
        startLabel = ClockLabel.of((dueMinutes - duration).clamp(0, 1439));
        endLabel = ClockLabel.of(dueMinutes);
      } else {
        startLabel = ClockLabel.of(dueMinutes);
      }
    } else {
      // 只到日：整天的事，不伪造 00:00。
      startLabel = '全天';
    }

    return CalendarEvent(
      id: 'task-${task.id}',
      title: task.title,
      date: AppDateUtils.dateOnly(due),
      startLabel: startLabel,
      endLabel: endLabel,
      type: EventType.task,
      sourceTaskId: task.id,
      isCompleted: task.isCompleted,
      note: task.note,
    );
  }

  static int _compare(CalendarEvent a, CalendarEvent b) {
    final int byDate = a.date.compareTo(b.date);
    if (byDate != 0) {
      return byDate;
    }
    // 全天永远在最前。
    if (a.isAllDay != b.isAllDay) {
      return a.isAllDay ? -1 : 1;
    }
    final int am = a.startMinutes ?? 0;
    final int bm = b.startMinutes ?? 0;
    if (am != bm) {
      return am.compareTo(bm);
    }
    return a.title.compareTo(b.title);
  }

  /// 某一天的全部事件。
  List<CalendarEvent> onDay(DateTime day) {
    final DateTime target = AppDateUtils.dateOnly(day);
    return events
        .where((CalendarEvent e) => AppDateUtils.isSameDay(e.date, target))
        .toList();
  }

  /// 区间内的事件（含首尾两天），周视图用。
  List<CalendarEvent> between(DateTime from, DateTime to) {
    final DateTime start = AppDateUtils.dateOnly(from);
    final DateTime end = AppDateUtils.dateOnly(to);
    return events
        .where((CalendarEvent e) =>
            !e.date.isBefore(start) && !e.date.isAfter(end))
        .toList();
  }

  /// 某类型的事件条数（「我的 → 数据管理」与图例统计用）。
  int countOf(EventType type) =>
      events.where((CalendarEvent e) => e.type == type).length;

  /// 新增一条独立事件（考试 / 个人安排 / 学习计划）。
  ///
  /// 快速添加面板与 AI 的「确认加入学习计划」都走这里，不再各自操作私有列表。
  void addEvent(CalendarEvent event) {
    _ensureSeeded();
    _own!.add(event);
    notifyListeners();
  }

  /// 确认一条 AI 建议的学习计划：虚线边框变实线。
  void confirmStudyPlan(String id) {
    _ensureSeeded();
    final int index = _own!.indexWhere((CalendarEvent e) => e.id == id);
    if (index < 0) {
      return;
    }
    _own![index] = _own![index].copyWith(isAiSuggested: false);
    notifyListeners();
  }

  /// 按 id 删除独立事件。任务派生的事件删不掉——它们是任务的投影，
  /// 要去任务页删任务本身。返回是否真的删掉了。
  bool removeOwnById(String id) {
    _ensureSeeded();
    final int before = _own!.length;
    _own!.removeWhere((CalendarEvent e) => e.id == id);
    final bool removed = _own!.length != before;
    if (removed) {
      notifyListeners();
    }
    return removed;
  }

  /// 把一条事件挪到当天第 [newStartMinutes] 分钟，返回是否真的改了。
  ///
  /// 为什么写回数据源而不是在页面里存一份覆盖值（V2.6）：
  /// 旧版把拖动结果存成 `_moved` 覆盖表，于是「日历上挪到 9:00、任务页还写着
  /// 10:00」——用户分不清哪一个是真时间。现在两边读同一份数据：
  ///
  /// - **独立事件**（考试 / 个人安排 / 学习计划）：直接改 [CalendarEvent]
  ///   的起止时刻，时长按原样保留；
  /// - **任务派生事件**：改任务本身（[DemoTaskStore.reschedule]），
  ///   日历只是它的投影，改投影不改源等于撒谎。
  ///
  /// 单点事件（只有开始时刻、没有结束时刻）**不补结束时间**：
  /// 「23:59 交作业」本来就没有时长，补一个 30 分钟的尾巴，用户会以为
  /// 这块被拉长了。
  ///
  /// 找不到 / 不能改（例如只到日的任务）返回 false，调用方据此提示，
  /// 并且界面上的块会自己弹回原位——数据没变，位置自然没变。
  bool moveEvent(String id, int newStartMinutes) {
    _ensureSeeded();

    final int ownIndex = _own!.indexWhere((CalendarEvent e) => e.id == id);
    if (ownIndex >= 0) {
      final CalendarEvent event = _own![ownIndex];
      final int start = newStartMinutes.clamp(0, 1439);
      _own![ownIndex] = event.copyWith(
        startLabel: ClockLabel.of(start),
        endLabel: event.endLabel.isEmpty
            ? ''
            : ClockLabel.of((start + event.durationMinutes).clamp(0, 1439)),
      );
      notifyListeners();
      return true;
    }

    for (final CalendarEvent event in _taskEvents()) {
      if (event.id != id) {
        continue;
      }
      final String? taskId = event.sourceTaskId;
      return taskId != null &&
          DemoTaskStore.instance.reschedule(taskId, newStartMinutes);
    }
    return false;
  }

  /// 「我的 → 数据管理 → 清理演示数据」用：恢复初始种子。
  void resetToSeed() {
    _own = null;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _own = null;
  }
}
