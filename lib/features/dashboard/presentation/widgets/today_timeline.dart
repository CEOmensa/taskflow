import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/calendar_event.dart';

/// 首页「今日时间安排」横向时间轴卡片。
///
/// 依据《设计规范》第 9 节：仅展示今天**接下来**的几节课/事件，
/// 以时间节点打头（如 10:00 信号与系统），横向滚动。
///
/// 过滤责任在页面（`CalendarEvent.hasNotEndedAt`），这里只负责展示，
/// 另外把「正在进行」的事件标出来，避免用户误判时间。
class TodayTimeline extends StatelessWidget {
  const TodayTimeline({
    super.key,
    required this.events,
    required this.now,
    required this.onTap,
  });

  final List<CalendarEvent> events;
  final DateTime now;
  final ValueChanged<CalendarEvent> onTap;

  /// 与日历、概览共用的四类取色（橙=考试、蓝=任务、绿=个人、紫=学习）。
  Color _inkColor(EventType type, AppPalette palette) {
    switch (type) {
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

  bool _ongoing(CalendarEvent event) {
    final int current = now.hour * 60 + now.minute;
    final int? start = event.startMinutes;
    final int? end = event.endMinutes;
    if (start == null || end == null) {
      return false;
    }
    return start <= current && current <= end && end > start;
  }

  /// 卡片副标题：类型 · 地点 · 进行中。
  String _subtitle(CalendarEvent event, bool ongoing) => <String>[
        event.type.label,
        if (event.location.isNotEmpty) event.location,
        if (ongoing) '进行中',
      ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    if (events.isEmpty) {
      return AppCard(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Center(
            child: Text('今天剩下的时间没有安排，去读本书吧',
                textAlign: TextAlign.center,
                style: AppTypography.caption(context)),
          ),
        ),
      );
    }

    // 高度不再由「基础值 × 字体缩放系数」去猜。
    //
    // 之前写死 112×缩放，1.35 倍字体下标题折成两行时内容会超出 2~22px
    // （真机就是底部黑黄条），换一条更长的演示事件就能复现。
    // 现在让卡片按内容自己撑高：IntrinsicHeight 取最高的那张卡作为整条
    // 时间轴高度，其余卡片 stretch 对齐，既不溢出也不会高低不齐。
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int index = 0; index < events.length; index++) ...<Widget>[
              if (index > 0) const SizedBox(width: AppSpacing.cardGap),
              _buildCard(context, palette, events[index]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    AppPalette palette,
    CalendarEvent event,
  ) {
    final bool ongoing = _ongoing(event);
    return SizedBox(
      width: 240,
      child: AppCard(
        onTap: () => onTap(event),
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 时间节点打头
            Text(
              event.startLabel,
              style: AppTypography.numberSmall(context).copyWith(
                fontSize: 15,
                color: _inkColor(event.type, palette),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    event.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.cardTitle(context),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _subtitle(event, ongoing),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.caption(context),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
