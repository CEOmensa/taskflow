import 'package:flutter/foundation.dart';

import '../../../core/utils/date_utils.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/calendar_event.dart';

/// 日历的**只读投影适配器**（V2.7 B6 收口）。
///
/// ## 它不持有任何东西
///
/// 没有自己的事件列表、没有日期覆盖表、没有第二套完成状态。三样都在
/// 中央 [ArrangementStore]；这里只把 `Arrangement` 投影成 [CalendarEvent]
/// 并按时间排序。所有写操作（拖时间、改完成、删除、确认建议）直接回写
/// 中央 Store——两个页面各存一份时间，是 V2.1–V2.6 所有「日历上 9:00、
/// 清单里 10:00」的根源。
///
/// ## 为什么有两个「事件列表」而不是一个
///
/// 因为正式安排和 AI 建议是**两种语义**，混在一个 `events` 里，调用方
/// 迟早会把建议当正式安排统计、拖动、勾完成。所以显式分开：
///
/// | 口径 | 来源 | 谁用 |
/// |---|---|---|
/// | [confirmedEvents] | [ArrangementStore.confirmedArrangements] | 正式统计、列表、拖动 |
/// | [aiSuggestionEvents] | [ArrangementStore.aiSuggestions] | 建议区、只读 |
/// | [boardEvents] | 上面两者的合并投影 | 只给时间轴看板画块 |
///
/// [boardEvents] 是唯一混在一起的入口，名字已经说明它只服务「看板」：
/// 看板要在一个格子里同时画出实线和虚线块，否则「AI 建议的位置」就看不见。
/// **不要**拿它做计数、完成、拖动写回。
class DemoCalendarStore implements Listenable {
  DemoCalendarStore._();

  static final DemoCalendarStore instance = DemoCalendarStore._();

  ArrangementStore get _store => ArrangementStore.instance;

  /// 正式安排投影（考试 / 任务 / 个人安排，不含未确认建议）。
  List<CalendarEvent> get confirmedEvents => _project(
        _store.confirmedArrangements,
      );

  /// 未确认的 AI 建议投影（虚线块，只读）。
  List<CalendarEvent> get aiSuggestionEvents => _project(
        _store.aiSuggestions,
      );

  /// **看板专用**：正式 + 建议的组合投影。
  ///
  /// 只用来画时间轴上的块，靠 [CalendarEvent.isAiSuggested] 区分虚实。
  /// 计数、完成、拖动写回请用 [confirmedEvents] / [aiSuggestionEvents]。
  List<CalendarEvent> get boardEvents {
    final List<CalendarEvent> merged = <CalendarEvent>[
      ...confirmedEvents,
      ...aiSuggestionEvents,
    ]..sort(_compare);
    return List<CalendarEvent>.unmodifiable(merged);
  }

  CalendarEvent? eventById(String id) {
    for (final CalendarEvent event in boardEvents) {
      if (event.id == id) {
        return event;
      }
    }
    return null;
  }

  /// 某天的**正式**安排（不含 AI 建议）。
  List<CalendarEvent> onDay(DateTime day) => _onDay(confirmedEvents, day);

  /// 某天的正式 + 建议（看板与当日面板用）。
  List<CalendarEvent> boardOnDay(DateTime day) => _onDay(boardEvents, day);

  List<CalendarEvent> between(DateTime from, DateTime to) {
    final DateTime start = AppDateUtils.dateOnly(from);
    final DateTime end = AppDateUtils.dateOnly(to);
    return confirmedEvents
        .where((CalendarEvent e) =>
            !e.date.isBefore(start) && !e.date.isAfter(end))
        .toList();
  }

  /// 某一类的**正式**条数（类型筛选胶囊上的数字）。
  int countOf(ArrangementType type) =>
      confirmedEvents.where((CalendarEvent e) => e.type == type).length;

  /// 删除一条安排。
  ///
  /// 日历事件没有自己的记录：删的就是中央 Store 里那条。
  /// V2.11 起主动删除一律进回收站（与清单、详情同一套规则）；
  /// 「撤销刚新建」这种等于「从来没加过」的路径显式传 `toRecycle: false`。
  Future<bool> removeOwnById(String id, {bool toRecycle = true}) async {
    if (toRecycle) {
      return await _store.recycleArrangementSnapshot(id) != null;
    }
    return _store.removeArrangement(id);
  }

  /// 把一条安排挪到当天第 [newStartMinutes] 分钟。
  ///
  /// 只服务正式安排：AI 建议要被拖动，必须先走确认流程变成正式安排
  /// （见 [ArrangementStore.confirmSuggestion]）。
  Future<bool> moveEvent(String id, int newStartMinutes) {
    final Arrangement? target = _store.byId(id);
    if (target == null || target.isAiSuggested) {
      return Future<bool>.value(false);
    }
    return _store.move(id, newStartMinutes);
  }

  Future<void> resetToSeed() => _store.resetToSeed();

  @visibleForTesting
  void resetForTest() => _store.resetForTest();

  List<CalendarEvent> _project(List<Arrangement> source) {
    final List<CalendarEvent> list = source
        .map((Arrangement a) => a.toEvent())
        .whereType<CalendarEvent>()
        .toList();
    list.sort(_compare);
    return List<CalendarEvent>.unmodifiable(list);
  }

  List<CalendarEvent> _onDay(List<CalendarEvent> source, DateTime day) {
    final DateTime target = AppDateUtils.dateOnly(day);
    return source
        .where((CalendarEvent e) => AppDateUtils.isSameDay(e.date, target))
        .toList();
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

  @override
  void addListener(VoidCallback listener) => _store.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _store.removeListener(listener);
}
