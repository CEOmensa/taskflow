import 'package:flutter/material.dart';

import '../../../../../core/utils/date_utils.dart';
import '../../../../../design_system/colors.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/arrangement_type.dart';
import '../../../../../shared/models/calendar_event.dart';

/// 月视图网格：周一为首列，固定 6 行 × 7 列。
///
/// 依据 TF-01 UI/UX V2.0：
/// - 不在格子内写满文字，用**小圆点**表示安排类型，一天最多 3 个
///   （橙=考试、蓝=任务、绿=个人安排）。
///   同一类型的多个安排只画一个点，否则一天三场考试会画出一排橙点。
/// - 除颜色外，事件列表里每个条目都带**文字类型标签**，不靠颜色单独区分。
/// - 选中态：当前日期以 Primary 实心**圆形**包裹白色数字。
///
/// B6 类型收口后只剩三类，`take` 的上限跟着从 4 收到 3。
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

  /// 类型圆点取色（全应用唯一一处类型取色）。
  ///
  /// 三类各有确定色值，**必须**与图例（类型筛选胶囊）、时间块
  /// （`TimeBlock`）、安排卡片标签（`arrangementTypeTone`）保持一致——
  /// 同一个类型在不同控件上给出不同颜色，用户会怀疑哪个才是真的。
  ///
  /// B6 之前这里还有第四支（紫，旧「学习计划」），随类型收口一起删除。
  static Color dotColorOf(ArrangementType type, AppPalette palette) {
    switch (type) {
      case ArrangementType.exam:
        return palette.examInk; // 橙（考试）
      case ArrangementType.task:
        return palette.brandInk; // 蓝（任务）
      case ArrangementType.personal:
        return palette.personalInk; // 绿（个人安排）
    }
  }

  Color _dotColor(ArrangementType type, AppPalette palette) =>
      dotColorOf(type, palette);

  Widget _dayCell(BuildContext context, DateTime date) {
    final AppPalette palette = context.palette;
    final bool inMonth =
        date.month == month.month && date.year == month.year;
    final bool selected = AppDateUtils.isSameDay(date, selectedDate);
    final bool isToday = AppDateUtils.isSameDay(date, today);

    // 该日的类型点（按类型去重，最多 3 个）
    final List<CalendarEvent> dayEvents = events
        .where((CalendarEvent e) => AppDateUtils.isSameDay(e.date, date))
        .toList();
    final List<Color> dots = dayEvents
        .map((CalendarEvent e) => _dotColor(e.type, palette))
        .toSet()
        .take(3)
        .toList();

    return Semantics(
      button: true,
      selected: selected,
      label: AppDateUtils.dayLabel(date),
      child: InkResponse(
        onTap: () => onSelect(date),
        radius: 24,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            // 选中态：纯色圆形包白数字
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? palette.brandFill : Colors.transparent,
                shape: BoxShape.circle,
                border: isToday && !selected
                    ? Border.all(color: palette.brandFill, width: 1.2)
                    : null,
              ),
              child: Text(
                '${date.day}',
                style: AppTypography.bodyStrong(context).copyWith(
                  fontSize: 13,
                  color: selected
                      ? palette.onBrand
                      : inMonth
                          ? palette.textPrimary
                          : palette.textHint,
                ),
              ),
            ),
            const SizedBox(height: 4),
            // 类型圆点（橙=考试、蓝=任务、绿=个人，最多 3 个）
            SizedBox(
              height: 6,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  for (int i = 0; i < dots.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: 3),
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: selected ? palette.onBrand : dots[i],
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
