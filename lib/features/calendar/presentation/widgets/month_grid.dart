import 'package:flutter/material.dart';

import '../../../../../core/utils/date_utils.dart';
import '../../../../../design_system/colors.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/calendar_event.dart';

/// 月视图网格：周一为首列，固定 6 行 × 7 列。
///
/// 用 GridView + shrinkWrap 而不是固定宽高的 Wrap，保证不同屏宽都不溢出；
/// 单元格高度由网格自身按宽度推导，避免硬编码尺寸导致的 RenderFlex overflow。
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.selectedDate,
    required this.today,
    required this.events,
    required this.onSelect,
  });

  final DateTime month;
  final DateTime selectedDate;
  final DateTime today;
  final List<CalendarEvent> events;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final List<DateTime> days = AppDateUtils.monthGrid(month);
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            for (final String label
                in AppDateUtils.weekdayLabels) ...<Widget>[
              Expanded(
                child: Center(
                  child: Text(
                    label,
                    style: AppTypography.overline(context).copyWith(
                      fontSize: 11,
                      letterSpacing: 0,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.s),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
          ),
          itemCount: days.length,
          itemBuilder: (BuildContext context, int index) =>
              _dayCell(context, days[index]),
        ),
      ],
    );
  }

  Widget _dayCell(BuildContext context, DateTime date) {
    final AppPalette palette = context.palette;
    final bool inMonth =
        date.month == month.month && date.year == month.year;
    final bool selected = AppDateUtils.isSameDay(date, selectedDate);
    final bool isToday = AppDateUtils.isSameDay(date, today);
    final bool hasEvent = events.any(
      (CalendarEvent event) => AppDateUtils.isSameDay(event.date, date),
    );

    return Semantics(
      button: true,
      selected: selected,
      label: AppDateUtils.dayLabel(date),
      child: GestureDetector(
        onTap: () => onSelect(date),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? palette.brand : Colors.transparent,
            borderRadius: BorderRadius.circular(AppSpacing.s + 2),
            border: isToday && !selected
                ? Border.all(color: palette.brand, width: 1.2)
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '${date.day}',
                style: AppTypography.bodyStrong(context).copyWith(
                  fontSize: 13.5,
                  color: selected
                      ? palette.onBrand
                      : inMonth
                          ? palette.textPrimary
                          : palette.textHint,
                ),
              ),
              const SizedBox(height: 3),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: hasEvent
                      ? (selected ? palette.onBrand : palette.brandAccent)
                      : Colors.transparent,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
