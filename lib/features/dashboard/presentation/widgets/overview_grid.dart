import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../mock/dashboard_mock_data.dart';

/// 首页「今日概览」2×2 数据卡。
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
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _StatCard(
                icon: Icons.pending_actions_outlined,
                label: '今日待办',
                value: '${snapshot.todayPending}',
                unit: '项',
                footnote: '共 ${snapshot.pendingTotal} 项未完成',
                onTap: onOpenTasks,
              ),
            ),
            const SizedBox(width: AppSpacing.cardGap),
            Expanded(
              child: _StatCard(
                icon: Icons.check_circle_outline_rounded,
                label: '今日已完成',
                value: '${snapshot.todayCompleted}',
                unit: '项',
                footnote: '保持这个节奏',
                accent: 'success',
                onTap: onOpenTasks,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.cardGap),
        Row(
          children: <Widget>[
            Expanded(
              child: _StatCard(
                icon: Icons.menu_book_outlined,
                label: '今日课程',
                value: '${snapshot.todayCourses}',
                unit: '节',
                footnote: '点击看日历',
                accent: 'info',
                onTap: onOpenCalendar,
              ),
            ),
            const SizedBox(width: AppSpacing.cardGap),
            Expanded(
              child: _StatCard(
                icon: Icons.hourglass_top_rounded,
                label: '最近考试',
                value: snapshot.examCountdownDays > 0
                    ? '${snapshot.examCountdownDays}'
                    : '—',
                unit: snapshot.examCountdownDays > 0 ? '天' : '',
                footnote: snapshot.examName,
                accent: 'exam',
                onTap: onOpenCalendar,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.footnote,
    required this.onTap,
    this.accent = 'brand',
  });

  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final String footnote;
  final VoidCallback onTap;
  final String accent;

  Color _accentColor(AppPalette palette) {
    switch (accent) {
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
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 17, color: color),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(context),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(value, style: AppTypography.number(context)),
              if (unit.isNotEmpty) ...<Widget>[
                const SizedBox(width: 3),
                Text(
                  unit,
                  style: AppTypography.caption(context)
                      .copyWith(color: color, fontWeight: FontWeight.w600),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            footnote,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption(context)
                .copyWith(fontSize: 11, color: palette.textHint),
          ),
        ],
      ),
    );
  }
}
