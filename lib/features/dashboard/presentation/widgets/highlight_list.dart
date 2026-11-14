import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/status_tag.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/dashboard_highlight.dart';

/// 首页「重要事项」：即将截止 / 今日提醒 / 逾期，用颜色与标签区分状态。
class HighlightList extends StatelessWidget {
  const HighlightList({
    super.key,
    required this.highlights,
    required this.onTap,
  });

  final List<DashboardHighlight> highlights;
  final ValueChanged<DashboardHighlight> onTap;

  StatusTone _tone(HighlightKind kind) {
    switch (kind) {
      case HighlightKind.dueSoon:
        return StatusTone.warning;
      case HighlightKind.reminder:
        return StatusTone.info;
      case HighlightKind.overdue:
        return StatusTone.danger;
    }
  }

  Color _barColor(HighlightKind kind, AppPalette palette) {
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
    final AppPalette palette = context.palette;
    if (highlights.isEmpty) {
      return AppCard(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Center(
            child: Text('今天没有需要特别关注的事项',
                style: AppTypography.caption(context)),
          ),
        ),
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < highlights.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.itemGap),
          _buildItem(context, highlights[i], palette),
        ],
      ],
    );
  }

  Widget _buildItem(
    BuildContext context,
    DashboardHighlight item,
    AppPalette palette,
  ) {
    return AppCard(
      onTap: () => onTap(item),
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 40,
            decoration: BoxDecoration(
              color: _barColor(item.kind, palette),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.title,
                  maxLines: 1,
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
          ),
          const SizedBox(width: AppSpacing.s),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              StatusTag(
                label: item.kind.label,
                tone: _tone(item.kind),
                compact: true,
              ),
              const SizedBox(height: 5),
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
        ],
      ),
    );
  }
}
