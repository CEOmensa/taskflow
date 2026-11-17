import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/status_tag.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/dashboard_highlight.dart';

/// 概览页第三部分：**重要事项横向卡片**（策划案 2.1 / 三）。
///
/// 与原来竖向列表的区别：竖向列表一屏只能放两条，今天有五六件要紧事时
/// 用户得往下翻才看得全；横滑卡片把第一屏的纵向空间留给下面的进度与安排。
///
/// 颜色与标签仍然按状态区分（逾期=危险 / 即将截止=警示 / 提醒=信息），
/// 和任务卡、日历的语义保持一致，不另起一套配色。
class HighlightRail extends StatelessWidget {
  const HighlightRail({
    super.key,
    required this.highlights,
    required this.onTap,
  });

  final List<DashboardHighlight> highlights;
  final ValueChanged<DashboardHighlight> onTap;

  /// 横向卡片宽度。较窄的机型上仍然能露出下一张的一角，
  /// 这是「可以滑」的唯一可见暗示。
  static const double cardWidth = 208;

  static StatusTone _tone(HighlightKind kind) {
    switch (kind) {
      case HighlightKind.dueSoon:
        return StatusTone.warning;
      case HighlightKind.reminder:
        return StatusTone.info;
      case HighlightKind.overdue:
        return StatusTone.danger;
    }
  }

  static Color _barColor(HighlightKind kind, AppPalette palette) {
    switch (kind) {
      case HighlightKind.dueSoon:
        return palette.warning;
      case HighlightKind.reminder:
        return palette.info;
      case HighlightKind.overdue:
        return palette.danger;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (highlights.isEmpty) {
      return AppCard(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Center(
          child: Text(
            '今天没有需要特别关注的事项',
            style: AppTypography.caption(context),
          ),
        ),
      );
    }

    // 与 OverviewGrid 同样的理由：高度跟随系统字体缩放，写死会在 1.35 倍下溢出。
    //
    // 126 这个基数不是拍脑袋：实测一行 20（状态标签）+ 间隔 + 两行标题 44
    // + 3 + 一行副标题 17 + 上下内边距 32 = 116，留 10 的余量防止字体族差异。
    // 之前写 108，运行期直接报「overflowed by 9.0 pixels」。
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final double cardHeight =
        (126 * (1 + (textScale - 1) * 0.6)).clamp(126, 190).toDouble();

    return SizedBox(
      height: cardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: highlights.length,
        clipBehavior: Clip.none,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.cardGap),
        itemBuilder: (BuildContext context, int index) {
          return _HighlightCard(
            item: highlights[index],
            onTap: () => onTap(highlights[index]),
          );
        },
      ),
    );
  }
}

class _HighlightCard extends StatelessWidget {
  const _HighlightCard({required this.item, required this.onTap});

  final DashboardHighlight item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color bar = HighlightRail._barColor(item.kind, palette);

    return SizedBox(
      width: HighlightRail.cardWidth,
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Row(
              children: <Widget>[
                // 左侧 3dp 色条：状态不靠文字传达，弱视力用户也能分辨。
                Container(
                  width: 3,
                  height: 14,
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                StatusTag(
                  label: item.kind.label,
                  tone: HighlightRail._tone(item.kind),
                  compact: true,
                ),
                const Spacer(),
                Text(
                  item.timeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.overline(context).copyWith(
                    color: palette.textHint,
                    fontSize: 10.5,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context),
                ),
                const SizedBox(height: 3),
                Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
