import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/progress_ring.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';

/// 清单页顶部的**今日进度**（V2.10 从概览页搬来，压缩成一行卡）。
///
/// ## 为什么还在、为什么长得不一样
///
/// 概览页取消后，它唯一的独占能力就是这块进度——而且用户确实需要
/// 「今天还剩几件」这个整体判断，光看清单列表看不出来（列表是按时间分组，
/// 且会被搜索和筛选切小）。所以保留，但改成紧凑样式：一个 52dp 的环 +
/// 两行字，不占掉半屏。
///
/// ## 它**不是**筛选器
///
/// 卡片没有点击回调、没有箭头：概览时代的「点它进入清单」在合并后指向自己，
/// 没有意义。点击也不该偷偷切到「今日」筛选——那会让用户以为统计数字
/// 只统计眼前这几条。这里只展示，不接收手势，也不改变任何列表状态。
///
/// ## 数据口径
///
/// 三个数字由 [todayProgress] 从**全部正式安排**算出，不看清单当前的搜索词
/// 和筛选条件；[overdue] 是 [pending] 的子集，不额外相加。
class TodayProgressSummary extends StatelessWidget {
  const TodayProgressSummary({
    super.key,
    required this.completed,
    required this.pending,
    required this.overdue,
  });

  /// 今天已完成的安排数。
  final int completed;

  /// 今天还没完成的安排数。
  final int pending;

  /// 其中已经过了时刻的条数（是 [pending] 的子集）。
  final int overdue;

  int get _total => completed + pending;

  double get _ratio => _total == 0 ? 0 : completed / _total;

  String get _hint {
    if (_total == 0) {
      return '今天还没有安排';
    }
    if (pending == 0) {
      return '今天的安排都完成了';
    }
    if (overdue > 0) {
      return '还有 $pending 项待完成，其中 $overdue 项已过时间';
    }
    return '还有 $pending 项待完成';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 全部完成时给成功色：正反馈比「永远蓝汪汪」更能激励人。
    final Color ringColor =
        _total > 0 && pending == 0 ? palette.success : palette.brand;

    return AppCard(
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? palette.surface
          : const Color(0xFFFFF3D6),
      // 紧凑：上下 12，左右 16；比普通卡片矮一截，把首屏让给列表。
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.l,
        vertical: AppSpacing.m,
      ),
      child: Row(
        children: <Widget>[
          ProgressRing(
            value: _ratio,
            size: 52,
            strokeWidth: 6,
            color: ringColor,
            semanticLabel: '今日进度',
            center: Text(
              '${(_ratio * 100).round()}%',
              style: AppTypography.numberSmall(context)
                  .copyWith(fontSize: 13, height: 1.0),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text('今日进度', style: AppTypography.bodyStrong(context)),
                    const SizedBox(width: AppSpacing.s),
                    Expanded(
                      child: Text(
                        '已完成 $completed / $_total 项',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(context),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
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
        ],
      ),
    );
  }
}
