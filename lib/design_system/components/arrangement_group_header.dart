import 'package:flutter/material.dart';

import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';

/// 分组小标题：一个圆点 + 「组名 · 条数」。
///
/// 清单页（B4）与概览「近期安排」（B5）共用同一份实现：两页各画一个，
/// 圆点大小、间距、字号迟早会走偏，而它们本来就是同一种东西。
///
/// [color] 由调用方按分组语义给（逾期红 / 今天品牌蓝 / 已完成绿），
/// 组件自己不判语义——同一个「今天」在清单和概览里颜色一致与否，
/// 是页面的事，不是组件的事。
class ArrangementGroupHeader extends StatelessWidget {
  const ArrangementGroupHeader({
    super.key,
    required this.label,
    required this.color,
    required this.count,
  });

  final String label;
  final Color color;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.s),
          // 组名可能长到「已逾期／已过期」，跟条数一起折行，不硬截断：
          // 截成「已逾期／已过…」比折行更难读。
          Flexible(
            child: Text(
              '$label · $count',
              style: AppTypography.sectionTitle(context).copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// 分组色调：逾期 / 今天 / 即将到期 / 未来与无期限 / 已完成。
///
/// 放在这里而不是各页面里，是为了让「逾期是红的」这条口径只有一个出处。
Color arrangementGroupColor(
  AppPalette palette,
  ArrangementGroupTone tone,
) {
  switch (tone) {
    case ArrangementGroupTone.overdue:
      return palette.dangerInk;
    case ArrangementGroupTone.today:
      return palette.brandInk;
    case ArrangementGroupTone.soon:
      return palette.warningInk;
    case ArrangementGroupTone.neutral:
      return palette.textSecondary;
    case ArrangementGroupTone.completed:
      return palette.successInk;
  }
}

/// 分组语义色调（页面按语义给，不直接写颜色）。
enum ArrangementGroupTone { overdue, today, soon, neutral, completed }
