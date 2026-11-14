import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/event_card.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/calendar_event.dart';
import '../mock/calendar_mock_data.dart';
import 'widgets/month_grid.dart';
import 'widgets/view_switcher.dart';

/// 日历：项目一不实现真实日程引擎，但月份切换、日期选中、
/// 月/周/日视图切换都是真实可用的交互，事件区会随选择变化。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late final DateTime _now = DateTime.now();
  late final List<CalendarEvent> _events = CalendarMockData.items(_now);
  late DateTime _focusedMonth;
  late DateTime _selectedDate;
  CalendarView _view = CalendarView.month;

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(_now.year, _now.month, 1);
    _selectedDate = AppDateUtils.dateOnly(_now);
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

  void _selectDate(DateTime date) {
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(date);
      if (date.month != _focusedMonth.month ||
          date.year != _focusedMonth.year) {
        _focusedMonth = DateTime(date.year, date.month, 1);
      }
    });
  }

  void _goToday() {
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(_now);
      _focusedMonth = DateTime(_now.year, _now.month, 1);
    });
  }

  List<CalendarEvent> get _visibleEvents {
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
            .where((CalendarEvent e) => week.any(
                  (DateTime d) => AppDateUtils.isSameDay(e.date, d),
                ))
            .toList()
          ..sort((CalendarEvent a, CalendarEvent b) {
            final int byDate = a.date.compareTo(b.date);
            return byDate != 0
                ? byDate
                : a.startLabel.compareTo(b.startLabel);
          });
    }
  }

  void _showEventDetail(CalendarEvent event) {
    final AppPalette palette = context.palette;
    AppBottomSheet.show<void>(
      context,
      title: event.title,
      subtitle: '${event.dateLabel} · ${event.type.label}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _detailRow(context, Icons.schedule_rounded, '时间', event.timeRange),
          _detailRow(
            context,
            Icons.place_outlined,
            '地点',
            event.location.isEmpty ? '未填写' : event.location,
          ),
          _detailRow(
            context,
            Icons.notes_rounded,
            '备注',
            event.note.isEmpty ? '无' : event.note,
          ),
          const SizedBox(height: AppSpacing.l),
          Text(
            AppStrings.demoOnly,
            style: AppTypography.caption(context).copyWith(
              color: palette.textHint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 17, color: palette.brand),
          const SizedBox(width: AppSpacing.m),
          SizedBox(
            width: 44,
            child: Text(label, style: AppTypography.caption(context)),
          ),
          Expanded(
            child: Text(value, style: AppTypography.body(context)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<CalendarEvent> events = _visibleEvents;

    return AppScaffold(
      title: AppStrings.calendar,
      subtitle: '课程 / 考试 / 任务 / 个人日程',
      trailing: _todayButton(context, palette),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          ViewSwitcher(
            value: _view,
            onChanged: (CalendarView view) =>
                setState(() => _view = view),
          ),
          const SizedBox(height: AppSpacing.l),
          _monthBar(context, palette),
          const SizedBox(height: AppSpacing.m),
          _buildViewBody(context, palette),
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: _view == CalendarView.week
                ? '本周安排'
                : '${AppDateUtils.dayLabel(_selectedDate)} 的安排',
            subtitle: '共 ${events.length} 项',
          ),
          const SizedBox(height: AppSpacing.m),
          if (events.isEmpty)
            AppCard(
              child: EmptyState(
                compact: true,
                icon: Icons.event_available_outlined,
                title: '这一天还没有安排',
                message: '切换日期或月份，看看别的日子',
              ),
            )
          else
            Column(
              children: <Widget>[
                for (int i = 0; i < events.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                  EventCard(
                    event: events[i],
                    showDate: _view == CalendarView.week,
                    onTap: () => _showEventDetail(events[i]),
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
    );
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
              color: palette.brand,
            ),
          ),
        ),
      ),
    );
  }

  Widget _monthBar(BuildContext context, AppPalette palette) {
    return Row(
      children: <Widget>[
        IconButton(
          onPressed: () => _changeMonth(-1),
          icon: Icon(Icons.chevron_left_rounded,
              color: palette.textSecondary),
          tooltip: '上个月',
        ),
        Expanded(
          child: Center(
            child: Text(
              AppDateUtils.monthLabel(_focusedMonth),
              style: AppTypography.sectionTitle(context),
            ),
          ),
        ),
        IconButton(
          onPressed: () => _changeMonth(1),
          icon: Icon(Icons.chevron_right_rounded,
              color: palette.textSecondary),
          tooltip: '下个月',
        ),
      ],
    );
  }

  Widget _buildViewBody(BuildContext context, AppPalette palette) {
    switch (_view) {
      case CalendarView.month:
        return MonthGrid(
          month: _focusedMonth,
          selectedDate: _selectedDate,
          today: _now,
          events: _events,
          onSelect: _selectDate,
        );

      case CalendarView.week:
        return _weekStrip(context, palette);

      case CalendarView.day:
        return AppCard(
          child: Row(
            children: <Widget>[
              Text(
                '${_selectedDate.day}',
                style: AppTypography.number(context).copyWith(fontSize: 42),
              ),
              const SizedBox(width: AppSpacing.l),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      AppDateUtils.monthLabel(_selectedDate),
                      style: AppTypography.bodyStrong(context),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      AppDateUtils.dayLabel(_selectedDate),
                      style: AppTypography.caption(context),
                    ),
                  ],
                ),
              ),
              StatusTag(
                label: AppDateUtils.isSameDay(_selectedDate, _now)
                    ? '今天'
                    : '已选中',
                tone: StatusTone.brand,
              ),
            ],
          ),
        );
    }
  }

  Widget _weekStrip(BuildContext context, AppPalette palette) {
    final List<DateTime> week = AppDateUtils.weekDays(_selectedDate);
    return Row(
      children: <Widget>[
        for (final DateTime day in week) ...<Widget>[
          Expanded(
            child: Semantics(
              button: true,
              selected: AppDateUtils.isSameDay(day, _selectedDate),
              label: AppDateUtils.dayLabel(day),
              child: GestureDetector(
                onTap: () => _selectDate(day),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.m),
                  decoration: BoxDecoration(
                    color: AppDateUtils.isSameDay(day, _selectedDate)
                        ? palette.brand
                        : palette.surface,
                    borderRadius: BorderRadius.circular(AppSpacing.m),
                    border: Border.all(color: palette.divider),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text(
                        '周${AppDateUtils.weekdayLabels[day.weekday - 1]}',
                        style: AppTypography.overline(context).copyWith(
                          fontSize: 10,
                          letterSpacing: 0,
                          color: AppDateUtils.isSameDay(day, _selectedDate)
                              ? palette.onBrand
                              : palette.textHint,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s),
                      Text(
                        '${day.day}',
                        style: AppTypography.numberSmall(context).copyWith(
                          color: AppDateUtils.isSameDay(day, _selectedDate)
                              ? palette.onBrand
                              : palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.s),
                      Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: _events.any((CalendarEvent e) =>
                                  AppDateUtils.isSameDay(e.date, day))
                              ? (AppDateUtils.isSameDay(day, _selectedDate)
                                  ? palette.onBrand
                                  : palette.brandAccent)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
