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

  /// 类型 → 标签色调。
  ///
  /// 任务从 `warning` 改成 `brand`：V2.0 把任务的定义色改成了品牌蓝，
  /// 但这里漏改，导致「日历列表里任务标签是琥珀、月视图圆点是蓝」——
  /// 同一个类型两种颜色。提醒语与圆点同色是硬要求。
  StatusTone get _tone {
    switch (event.type) {
      case EventType.exam:
        return StatusTone.exam;
      case EventType.task:
        return StatusTone.brand;
      case EventType.personal:
        return StatusTone.personal;
      case EventType.study:
        return StatusTone.study;
    }
  }

  /// 左侧色条颜色，与月视图圆点同源。
  Color _barColor(AppPalette palette) {
    switch (event.type) {
      case EventType.exam:
        return palette.examInk;
      case EventType.task:
        return palette.brandInk;
      case EventType.personal:
        return palette.personalInk;
      case EventType.study:
        return palette.studyInk;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 时间列写死 48dp 时，大字体下「23:59」会被挤成两行甚至裁掉。
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final double timeColumnWidth =
        (48 * (1 + (textScale - 1) * 0.9)).clamp(48, 72).toDouble();
    // 第 14 节：左侧固定宽度时间 + 竖向时间轴分割线，右侧带底色卡片。
    // 用 IntrinsicHeight 对齐轴线高度。
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 时间列 + 竖向时间轴
          SizedBox(
            width: timeColumnWidth,
            child: Column(
              children: <Widget>[
                Text(
                  event.startLabel,
                  style:
                      AppTypography.numberSmall(context).copyWith(fontSize: 14),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Container(
                    width: 2,
                    color: palette.divider,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.m),
              child: AppCard(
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
                    StatusTag(label: event.type.label, tone: _tone),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
