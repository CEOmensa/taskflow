import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/radius.dart';
import '../../../../../design_system/typography.dart';

/// 日历三种视图。项目一三种都是真实可切换的展示，不是空入口。
enum CalendarView {
  month('月视图'),
  week('周视图'),
  day('日视图');

  const CalendarView(this.label);

  final String label;
}

/// 分段切换控件：月 / 周 / 日。
class ViewSwitcher extends StatelessWidget {
  const ViewSwitcher({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final CalendarView value;
  final ValueChanged<CalendarView> onChanged;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: AppRadius.buttonBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final CalendarView view in CalendarView.values) ...<Widget>[
            SizedBox(
              width: 52,
              child: Semantics(
                button: true,
                selected: view == value,
                label: view.label,
                child: GestureDetector(
                  onTap: () => onChanged(view),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    height: 34,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: view == value
                          ? palette.surface
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(AppRadius.chip),
                    ),
                    child: Text(
                      view.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyStrong(context).copyWith(
                        fontSize: 12,
                        color: view == value
                            ? palette.brand
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
