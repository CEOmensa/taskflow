import 'package:flutter/foundation.dart';

import '../../../core/utils/date_utils.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/calendar_event.dart';

/// 日历的**兼容适配器**（V2.7 起不再持有数据）。
///
/// 以前它存两样东西：自己的独立事件列表 + 从 `DemoTaskStore` 现算的任务事件。
/// 现在两样都归中央 [ArrangementStore]，这里只做投影与排序：
///
/// - 只投影 `arrangementState == active` 的安排；
/// - `dueAt == null` 的不进日历（没时间的待办放进来只能占位，反而误导）；
/// - 排序规则与 V2.6 完全一致（日期 → 全天优先 → 开始时刻 → 标题）。
///
/// [addListener] 转发给中央 Store，没有第二套通知。
class DemoCalendarStore implements Listenable {
  DemoCalendarStore._();

  static final DemoCalendarStore instance = DemoCalendarStore._();

  ArrangementStore get _store => ArrangementStore.instance;

  /// 全部事件（三类安排 + 过渡期的学习计划），按「日期 → 开始时刻」排序。
  List<CalendarEvent> get events {
    final List<CalendarEvent> merged = _store.all
        .where((Arrangement a) => a.isActive && a.dueAt != null)
        .map((Arrangement a) => a.toEvent())
        .whereType<CalendarEvent>()
        .toList();
    merged.sort(_compare);
    return List<CalendarEvent>.unmodifiable(merged);
  }

  CalendarEvent? eventById(String id) {
    for (final CalendarEvent event in events) {
      if (event.id == id) {
        return event;
      }
    }
    return null;
  }

  List<CalendarEvent> onDay(DateTime day) {
    final DateTime target = AppDateUtils.dateOnly(day);
    return events
        .where((CalendarEvent e) => AppDateUtils.isSameDay(e.date, target))
        .toList();
  }

  List<CalendarEvent> between(DateTime from, DateTime to) {
    final DateTime start = AppDateUtils.dateOnly(from);
    final DateTime end = AppDateUtils.dateOnly(to);
    return events
        .where((CalendarEvent e) =>
            !e.date.isBefore(start) && !e.date.isAfter(end))
        .toList();
  }

  int countOf(EventType type) =>
      events.where((CalendarEvent e) => e.type == type).length;

  /// 新增一条独立事件（考试 / 个人安排；AI 建议的学习计划过渡期也走这里）。
  void addEvent(CalendarEvent event) => _store.addEvent(event);

  /// 确认 AI 建议：虚线边框变实线。
  void confirmStudyPlan(String id) => _store.confirmStudyPlan(id);

  /// 删除独立事件。任务派生的事件删不掉——它们是安排的投影，
  /// 要去清单里删那一条。返回是否真的删掉了。
  bool removeOwnById(String id) {
    if (id.startsWith('task-')) {
      return false;
    }
    return _store.removeArrangement(id);
  }

  /// 把一条事件挪到当天第 [newStartMinutes] 分钟。
  ///
  /// 任务派生事件的 id 形如 `task-<安排id>`，去掉前缀再回中央 Store 写。
  bool moveEvent(String id, int newStartMinutes) {
    final String recordId = id.startsWith('task-') ? id.substring(5) : id;
    return _store.move(recordId, newStartMinutes);
  }

  void resetToSeed() => _store.resetToSeed();

  @visibleForTesting
  void resetForTest() => _store.resetForTest();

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

  @override
  void addListener(VoidCallback listener) => _store.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _store.removeListener(listener);
}
