import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/event_card.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/calendar_event.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../data/demo_calendar_store.dart';
import 'widgets/day_detail_sheet.dart';
import 'widgets/event_detail_sheet.dart';
import 'widgets/month_grid.dart';
import 'widgets/timeline_board.dart';
import 'widgets/view_switcher.dart';

/// 日历：四类事件（考试 / 任务 / 个人安排 / 学习计划）× 三种视图。
///
/// 与 V2.0 初版的差别：
/// - 事件不再是日历自己造的数据，而是 [DemoCalendarStore]（任务从
///   `DemoTaskStore` 实时派生）——任务页改了，这里立刻变；
/// - 月视图点日期会**打开当日详情半屏面板**，不只是把下方列表换个日期；
/// - 周视图有真正的时间网格与时间块，可拖动、有冲突提示；
/// - 日视图是从早到晚的纵向时间轴，不再是「一张显示几月几号的卡片」；
/// - 顶部可按类型筛选，图例与筛选合并成一排可点的胶囊。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage>
    with TodayAwareMixin<CalendarPage> {
  late DateTime _focusedMonth;
  late DateTime _selectedDate;
  CalendarView _view = CalendarView.month;

  /// 类型筛选：默认全开。
  final Set<EventType> _visibleTypes = <EventType>{...EventType.values};

  /// 拖动产生的「临时改期」（事件 id → 新的开始分钟数）。
  ///
  /// 只存在内存里，不写回数据源：任务事件的时刻来自任务本身，
  /// 日历单方面改会和任务页对不上。演示阶段明确标注「仅本次会话生效」。
  final Map<String, int> _moved = <String, int>{};

  DemoCalendarStore get _store => DemoCalendarStore.instance;

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(now.year, now.month, 1);
    _selectedDate = AppDateUtils.dateOnly(now);
    _store.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) {
      return;
    }
    // 任务在别处被改动（新增 / 完成 / 删除），日历跟着重绘。
    setState(() {});
  }

  /// 应用筛选与拖动覆盖后的事件列表。
  List<CalendarEvent> get _events {
    return _store.events
        .where((CalendarEvent e) => _visibleTypes.contains(e.type))
        .map(_applyMove)
        .toList();
  }

  /// 把拖动后的时刻套到事件上（不修改数据源）。
  CalendarEvent _applyMove(CalendarEvent event) {
    final int? minutes = _moved[event.id];
    if (minutes == null) {
      return event;
    }
    final int duration = event.durationMinutes;
    return event.copyWith(
      startLabel: ClockLabel.of(minutes),
      endLabel: ClockLabel.of(minutes + duration),
    );
  }

  void _changeMonth(int delta) {
    setState(() {
      _focusedMonth = AppDateUtils.addMonths(_focusedMonth, delta);
      final int lastDay =
          DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
      _selectedDate = DateTime(
        _focusedMonth.year,
        _focusedMonth.month,
        _selectedDate.day > lastDay ? lastDay : _selectedDate.day,
      );
    });
  }

  /// 月视图点某天：选中它，并**打开当日详情面板**。
  void _selectDate(DateTime date) {
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(date);
      if (date.month != _focusedMonth.month ||
          date.year != _focusedMonth.year) {
        _focusedMonth = DateTime(date.year, date.month, 1);
      }
    });
    _openDayDetail(_selectedDate);
  }

  void _openDayDetail(DateTime day) {
    DayDetailSheet.show(
      context,
      day: day,
      events: _store.onDay(day).where(
            (CalendarEvent e) => _visibleTypes.contains(e.type),
          ).map(_applyMove).toList(),
      today: now,
      onTapEvent: _showEventDetail,
      onAdd: () => _showNoQuickAddHint(day),
    );
  }

  void _showNoQuickAddHint(DateTime day) {
    // 面板里点「加一条」时，先关掉面板再给提示：否则提示被面板挡住。
    Navigator.of(context).maybePop();
    AppFeedback.message(
      context,
      '用右下角的「+」添加：可以先说一句话，也可以直接填表单',
    );
  }

  void _goToday() {
    refreshNow();
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(now);
      _focusedMonth = DateTime(now.year, now.month, 1);
    });
  }

  void _toggleType(EventType type) {
    setState(() {
      if (_visibleTypes.contains(type)) {
        // 不允许把四类全关掉：全关之后页面一片空白，用户会以为数据没了。
        if (_visibleTypes.length == 1) {
          return;
        }
        _visibleTypes.remove(type);
      } else {
        _visibleTypes.add(type);
      }
    });
  }

  /// 拖动时间块后的处理：应用调整并做冲突检查。
  void _moveEvent(CalendarEvent event, int newStartMinutes) {
    setState(() => _moved[event.id] = newStartMinutes);

    final int newEnd = newStartMinutes + event.durationMinutes;
    final List<CalendarEvent> sameDay = _store
        .onDay(event.date)
        .where((CalendarEvent e) =>
            e.id != event.id && !e.isAllDay && e.startMinutes != null)
        .toList();

    final CalendarEvent? conflict = sameDay.cast<CalendarEvent?>().firstWhere(
      (CalendarEvent? other) {
        if (other == null) {
          return false;
        }
        final int otherStart = other.startMinutes!;
        final int otherEnd = otherStart + other.durationMinutes;
        return newStartMinutes < otherEnd && otherStart < newEnd;
      },
      orElse: () => null,
    );

    final String time = ClockLabel.of(newStartMinutes);
    if (conflict != null) {
      AppFeedback.message(
        context,
        '已移到 $time，但与「${conflict.title}」时间重叠——演示阶段允许重叠，'
        '真实版本会提示你改期',
      );
    } else {
      AppFeedback.message(context, '已移到 $time（演示调整，不写回数据）');
    }
  }

  /// 事件详情：与概览页共用同一个面板（`showEventDetailSheet`）。
  void _showEventDetail(CalendarEvent event) {
    showEventDetailSheet(context, event);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<CalendarEvent> visible = _visibleEventsForList();

    return AppScaffold(
      title: AppStrings.calendar,
      subtitle: '考试、任务、个人安排、学习计划都在这里',
      trailing: _todayButton(context, palette),
      // 与工作台共用同一个 [QuickAddFab]：同一个动作在两页长得不一样，
      // 用户会以为是两件不同的事（验收清单「组件与复用」那条）。
      body: Stack(
        children: <Widget>[
          ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: <Widget>[
              _monthBar(context, palette),
              const SizedBox(height: AppSpacing.m),
              _typeFilter(context),
              const SizedBox(height: AppSpacing.l),
              _buildViewBody(context, palette),
              const SizedBox(height: AppSpacing.sectionGap),
              SectionHeader(
                title: _view == CalendarView.week
                    ? _weekRangeLabel()
                    : '${AppDateUtils.dayLabel(_selectedDate)} 的安排',
                subtitle: '共 ${visible.length} 项',
                // 月视图里，下方列表与「点日期弹出的面板」是同一份数据，
                // 但面板更适合快速浏览；这里给一个显式入口，不用先点格子。
                actionLabel: _view == CalendarView.month ? '当日详情' : null,
                onAction: _view == CalendarView.month
                    ? () => _openDayDetail(_selectedDate)
                    : null,
              ),
              const SizedBox(height: AppSpacing.m),
              if (visible.isEmpty)
                _emptyState(context, palette)
              else
                Column(
                  children: <Widget>[
                    for (int i = 0; i < visible.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                      EventCard(
                        event: visible[i],
                        showDate: _view != CalendarView.day,
                        onTap: () => _showEventDetail(visible[i]),
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: AppSpacing.xl),
              Center(
                child: StatusTag(
                  label: AppStrings.demoBadge,
                  tone: StatusTone.neutral,
                  compact: true,
                ),
              ),
            ],
          ),
          const Positioned(
            right: 0,
            bottom: AppSpacing.xl,
            child: QuickAddFab(),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context, AppPalette palette) {
    final bool filtered = _visibleTypes.length < EventType.values.length;
    return AppCard(
      child: EmptyState(
        compact: true,
        icon: Icons.event_available_outlined,
        title: '这一天还没有安排',
        message: filtered
            ? '当前隐藏了部分事件类型，点上面的类型胶囊可以重新显示。'
            : '切换日期或月份，看看别的日子',
      ),
    );
  }

  List<CalendarEvent> _visibleEventsForList() {
    switch (_view) {
      case CalendarView.month:
      case CalendarView.day:
        return _events
            .where((CalendarEvent e) =>
                AppDateUtils.isSameDay(e.date, _selectedDate))
            .toList();
      case CalendarView.week:
        final List<DateTime> week = AppDateUtils.weekDays(_selectedDate);
        return _events
            .where((CalendarEvent e) =>
                week.any((DateTime d) => AppDateUtils.isSameDay(e.date, d)))
            .toList();
    }
  }

  Widget _todayButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '回到今天',
      child: InkWell(
        onTap: _goToday,
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Text(
            '今天',
            style: AppTypography.bodyStrong(context).copyWith(
              fontSize: 12.5,
              color: palette.brandInk,
            ),
          ),
        ),
      ),
    );
  }

  Widget _monthBar(BuildContext context, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              onPressed: () => _changeMonth(-1),
              icon: Icon(Icons.chevron_left_rounded,
                  color: palette.textSecondary),
              tooltip: '上个月',
            ),
            Text(
              AppDateUtils.monthLabel(_focusedMonth),
              style: AppTypography.pageTitle(context),
            ),
            IconButton(
              onPressed: () => _changeMonth(1),
              icon: Icon(Icons.chevron_right_rounded,
                  color: palette.textSecondary),
              tooltip: '下个月',
            ),
            const Spacer(),
          ],
        ),
        const SizedBox(height: AppSpacing.s),
        Align(
          alignment: Alignment.centerRight,
          child: ViewSwitcher(
            value: _view,
            onChanged: (CalendarView view) => setState(() => _view = view),
          ),
        ),
      ],
    );
  }

  /// 类型筛选：图例 + 筛选合并成一排可点的胶囊。
  ///
  /// 原来的图例只是「几个彩色点 + 文字」，用户看完知道颜色含义但没法只看考试。
  /// 合并之后既保留图例的解释力，又多了筛选能力，还省了一行垂直空间。
  Widget _typeFilter(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.s,
      children: <Widget>[
        for (final EventType type in EventType.values)
          AppFilterChip(
            label: type.label,
            selected: _visibleTypes.contains(type),
            count: _store.countOf(type),
            onTap: () => _toggleType(type),
          ),
      ],
    );
  }

  /// 周视图标题应反映**当前选中的那一周**，而不是笼统写「本周安排」。
  String _weekRangeLabel() {
    final List<DateTime> week = AppDateUtils.weekDays(_selectedDate);
    final DateTime first = week.first;
    final DateTime last = week.last;
    final String end = first.month == last.month
        ? '${last.day}日'
        : '${last.month}月${last.day}日';
    return '${first.month}月${first.day}日 - $end 安排';
  }

  Widget _buildViewBody(BuildContext context, AppPalette palette) {
    switch (_view) {
      case CalendarView.month:
        return MonthGrid(
          month: _focusedMonth,
          selectedDate: _selectedDate,
          today: now,
          events: _events,
          onSelect: _selectDate,
        );

      case CalendarView.week:
        return TimelineBoard(
          days: AppDateUtils.weekDays(_selectedDate),
          events: _events,
          selectedDay: _selectedDate,
          onSelectDay: (DateTime day) => setState(() => _selectedDate = day),
          onTapEvent: _showEventDetail,
          onMoveEvent: _moveEvent,
        );

      case CalendarView.day:
        return TimelineBoard(
          days: <DateTime>[_selectedDate],
          events: _events,
          onTapEvent: _showEventDetail,
          onMoveEvent: _moveEvent,
        );
    }
  }
}
