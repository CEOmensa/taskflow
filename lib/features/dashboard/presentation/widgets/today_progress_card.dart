import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/progress_ring.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';

/// 概览页第二部分：**今日任务进度环**（策划案 2.1 / 三）。
///
/// 为什么单独做一张卡而不是塞进统计条：
/// 「已完成 3/8」放在四宫格里时只是一个数字，用户得自己去算比例；
/// 画成环之后，剩多少一眼就有体感。统计条保留原始计数，环负责「感觉」。
///
/// 数据口径与「今日概览」统计条完全一致（都来自同一次 DashboardSnapshot 聚合），
/// 不存在两套算法。
class TodayProgressCard extends StatelessWidget {
  const TodayProgressCard({
    super.key,
    required this.completed,
    required this.pending,
    required this.overdue,
    required this.onTap,
  });

  /// 今天已完成的任务数。
  final int completed;

  /// 今天还没完成的任务数。
  final int pending;

  /// 其中已经过了截止时间的条数（是 [pending] 的子集，不是额外相加）。
  final int overdue;

  final VoidCallback onTap;

  int get _total => completed + pending;

  double get _ratio => _total == 0 ? 0 : completed / _total;

  String get _hint {
    if (_total == 0) {
      return '今天还没有安排任务';
    }
    if (pending == 0) {
      return '今天的任务都完成了';
    }
    if (overdue > 0) {
      return '其中 $overdue 项已过截止时间';
    }
    return '还有 $pending 项待完成';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 全部完成时给成功色，正反馈比「永远蓝汪汪」更能激励人。
    final Color ringColor =
        _total > 0 && pending == 0 ? palette.success : palette.brand;

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          ProgressRing(
            value: _ratio,
            size: 92,
            strokeWidth: 9,
            color: ringColor,
            semanticLabel: '今日任务进度',
            center: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${(_ratio * 100).round()}%',
                  style: AppTypography.number(context)
                      .copyWith(fontSize: 22, height: 1.1),
                ),
                const SizedBox(height: 1),
                Text('完成', style: AppTypography.caption(context)),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text('今日任务', style: AppTypography.cardTitle(context)),
                const SizedBox(height: 6),
                // 「已完成 / 总数」用富文本，数字放大、单位收小，
                // 长标题换行时也不会把整行挤成两行数字。
                RichText(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  text: TextSpan(
                    style: AppTypography.body(context),
                    children: <InlineSpan>[
                      TextSpan(
                        text: '$completed',
                        style: AppTypography.number(context)
                            .copyWith(fontSize: 20, color: ringColor),
                      ),
                      TextSpan(
                        text: ' / $_total 项',
                        style: AppTypography.caption(context),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _hint,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(context).copyWith(
                    color: overdue > 0 && pending > 0
                        ? palette.dangerInk
                        : palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: palette.textHint,
          ),
        ],
      ),
    );
  }
}
