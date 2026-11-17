import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../mock/dashboard_mock_data.dart';

/// 首页「今日概览」横向滚动的极简数据看板。
///
/// 依据《设计规范》第 9 节：横向滚动的极简数据看板
/// （如：已完成 3/8，距离高数期中 15 天）。
class OverviewGrid extends StatelessWidget {
  const OverviewGrid({
    super.key,
    required this.snapshot,
    required this.onOpenTasks,
    required this.onOpenCalendar,
  });

  final DashboardSnapshot snapshot;
  final VoidCallback onOpenTasks;
  final VoidCallback onOpenCalendar;

  @override
  Widget build(BuildContext context) {
    final List<_Stat> stats = <_Stat>[
      _Stat(
        icon: Icons.pending_actions_outlined,
        label: '今日待办',
        value: '${snapshot.todayPending}',
        unit: '项',
        accent: 'brand',
        onTap: onOpenTasks,
      ),
      _Stat(
        icon: Icons.check_circle_outline_rounded,
        label: '已完成',
        value: '${snapshot.todayCompleted}/${snapshot.todayPending + snapshot.todayCompleted}',
        unit: '项',
        accent: 'success',
        onTap: onOpenTasks,
      ),
      _Stat(
        // 不用 event_note_outlined：那是底部「日历」栏的图标，首页同为 24dp 时
        // 会和导航栏撞成两个同字形图标，测试与用户都会认错。
        icon: Icons.today_outlined,
        label: '今日日程',
        value: '${snapshot.todayEventCount}',
        unit: '项',
        accent: 'info',
        onTap: onOpenCalendar,
      ),
      _Stat(
        icon: Icons.hourglass_top_rounded,
        label: '最近考试',
        value: snapshot.examCountdownDays > 0
            ? '${snapshot.examCountdownDays}'
            : '—',
        unit: snapshot.examCountdownDays > 0 ? '天' : '',
        accent: 'exam',
        onTap: onOpenCalendar,
      ),
    ];

    // 高度跟随系统字体缩放：写死 104 后，字体放大到 1.35 倍时
    // 数字行会把卡片撑破 3px（真机表现就是底部黑黄条）。
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final double cardHeight =
        (104 * (1 + (textScale - 1) * 0.5)).clamp(104, 150).toDouble();

    return SizedBox(
      height: cardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: stats.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.cardGap),
        itemBuilder: (BuildContext context, int index) {
          return _StatCard(stat: stats[index]);
        },
      ),
    );
  }
}

class _Stat {
  const _Stat({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final String accent;
  final VoidCallback onTap;
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.stat});

  final _Stat stat;

  Color _accentColor(AppPalette palette) {
    switch (stat.accent) {
      case 'success':
        return palette.success;
      case 'info':
        return palette.info;
      case 'exam':
        return palette.exam;
      default:
        return palette.brand;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color color = _accentColor(palette);
    return SizedBox(
      width: 150,
      child: AppCard(
        onTap: stat.onTap,
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(stat.icon, size: 16, color: color),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    stat.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption(context),
                  ),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Flexible(
                  child: Text(
                    stat.value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.number(context),
                  ),
                ),
                if (stat.unit.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 3),
                  Text(
                    stat.unit,
                    style: AppTypography.caption(context)
                        .copyWith(color: color, fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
