import 'package:flutter/material.dart';

import '../../shared/models/calendar_event.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_card.dart';
import 'status_tag.dart';

/// 日历事件卡片：左侧色条编码事件类型，右侧状态标签说明类型。
class EventCard extends StatelessWidget {
  const EventCard({
    super.key,
    required this.event,
    this.onTap,
    this.showDate = false,
  });

  final CalendarEvent event;
  final VoidCallback? onTap;
  final bool showDate;

  StatusTone get _tone {
    switch (event.type) {
      case EventType.course:
        return StatusTone.info;
      case EventType.exam:
        return StatusTone.exam;
      case EventType.task:
        return StatusTone.warning;
      case EventType.personal:
        return StatusTone.success;
    }
  }

  Color _barColor(AppPalette palette) {
    switch (event.type) {
      case EventType.course:
        return palette.info;
      case EventType.exam:
        return palette.exam;
      case EventType.task:
        return palette.warning;
      case EventType.personal:
        return palette.success;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 46,
            decoration: BoxDecoration(
              color: _barColor(palette),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          SizedBox(
            width: 48,
            child: Text(
              event.startLabel,
              style: AppTypography.numberSmall(context).copyWith(fontSize: 14),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  event.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context),
                ),
                const SizedBox(height: 3),
                Text(
                  <String>[
                    if (event.location.isNotEmpty) event.location,
                    if (showDate) event.dateLabel,
                    if (event.endLabel.isNotEmpty) event.timeRange,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          StatusTag(label: event.type.label, tone: _tone, compact: true),
        ],
      ),
    );
  }
}
