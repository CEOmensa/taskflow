import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/calendar_event.dart';

/// 时间轴的几何约定（周视图与日视图共用，保证两个视图的刻度能对上）。
///
/// - 可视范围 **06:00 - 24:00**：凌晨 0-6 点在学生日程里几乎不会有事，
///   画出来只会把有效内容压到屏幕下半部分。跨零点的极端情况按 24:00 截断。
/// - 每小时 56dp：一小时里放一条「标题 + 时间」的最小可读高度约 44dp，
///   56 留出了上下呼吸空间，又不至于一屏只能看 4 小时。
class TimelineMetrics {
  const TimelineMetrics._();

  static const int startHour = 6;
  static const int endHour = 24;
  static const double hourHeight = 56;

  static const int startMinutes = startHour * 60;
  static const int endMinutes = endHour * 60;
  static const int totalMinutes = endMinutes - startMinutes;
  static const double totalHeight = totalMinutes / 60 * hourHeight;

  /// 左侧刻度列宽度。
  static const double gutterWidth = 44;

  /// 拖动吸附粒度（分钟）。15 分钟是「人能接受的最小约定粒度」，
  /// 再细就是伪精度——用户拖不出 5 分钟的差别，看着还乱跳。
  static const int snapMinutes = 15;

  /// 时间块最小高度：30 分钟的块也要能点得到。
  static const double minBlockHeight = 26;

  /// 窄列模式下才敢再塞一行「起止时间」的最小块高。
  ///
  /// 标题两行 22.8dp + 时刻一行 9.2dp + 上下内边距 6dp ≈ 38dp，
  /// 44dp 留出余量。低于它的块只放标题——为了塞时刻把标题压成
  /// 一个「英…」，等于用有用的信息换没什么用的信息。
  static const double denseTimeMinHeight = 44;

  /// 「当天第几分钟」→ 相对时间轴顶部的像素偏移。
  static double offsetOf(int minutes) =>
      (minutes - startMinutes) / 60 * hourHeight;

  /// 像素偏移 → 「当天第几分钟」，并吸附到 [snapMinutes]。
  static int minutesAt(double offset) {
    final int raw = startMinutes + (offset / hourHeight * 60).round();
    final int snapped = (raw / snapMinutes).round() * snapMinutes;
    return snapped.clamp(startMinutes, endMinutes);
  }

  /// 事件块在时间轴上的顶部偏移；全天事件返回 0。
  static double topOf(CalendarEvent event) {
    final int? start = event.startMinutes;
    if (event.isAllDay || start == null) {
      return 0;
    }
    return offsetOf(start);
  }

  /// 事件块高度。
  static double heightOf(CalendarEvent event) {
    if (event.isAllDay) {
      return minBlockHeight;
    }
    final double raw = event.durationMinutes / 60 * hourHeight;
    return raw < minBlockHeight ? minBlockHeight : raw;
  }
}

/// 左侧时间刻度列。
class TimeGutter extends StatelessWidget {
  const TimeGutter({super.key});

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return SizedBox(
      width: TimelineMetrics.gutterWidth,
      height: TimelineMetrics.totalHeight,
      child: Stack(
        // 6:00 那个刻度标签是「时刻 - 7dp」居中画的，有一半在网格上方。
        // Stack 默认裁剪溢出内容，会把这一半切掉，所以显式关掉裁剪，
        // 由外层的顶部留白接住它。
        clipBehavior: Clip.none,
        children: <Widget>[
          for (int hour = TimelineMetrics.startHour;
              hour <= TimelineMetrics.endHour;
              hour++)
            Positioned(
              top: TimelineMetrics.offsetOf(hour * 60) - 7,
              right: 6,
              child: Text(
                ClockLabel.of(hour * 60),
                style: AppTypography.overline(context).copyWith(
                  fontSize: 9.5,
                  letterSpacing: 0,
                  color: palette.textHint,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 横向小时分隔线 + 半小时淡线。
///
/// 单独抽出来是因为周视图和日视图都要铺一层同样的底纹；
/// 各画一遍必然出现「日视图 56dp、周视图 60dp」这种对不齐。
class TimeGridBackdrop extends StatelessWidget {
  const TimeGridBackdrop({super.key});

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<Widget> lines = <Widget>[];
    for (int hour = TimelineMetrics.startHour;
        hour <= TimelineMetrics.endHour;
        hour++) {
      lines.add(Positioned(
        top: TimelineMetrics.offsetOf(hour * 60),
        left: 0,
        right: 0,
        child: Container(
          height: 1,
          color: palette.divider.withValues(alpha: 0.7),
        ),
      ));
      if (hour < TimelineMetrics.endHour) {
        lines.add(Positioned(
          top: TimelineMetrics.offsetOf(hour * 60 + 30),
          left: 0,
          right: 0,
          child: Container(
            height: 1,
            color: palette.divider.withValues(alpha: 0.28),
          ),
        ));
      }
    }
    return SizedBox(
      height: TimelineMetrics.totalHeight,
      child: Stack(children: lines),
    );
  }
}

/// 一个时间块（周视图与日视图共用）。
///
/// 交互：
/// - 点击 → 打开详情；
/// - 长按拖动 → 调整时间（演示）。拖动中块跟手走，松手后回调
///   [onMoved]，由页面判断是否冲突。
///
/// 视觉上区分「AI 建议未确认」：虚线边框 + 半透明底。已确认的计划是实线。
class TimeBlock extends StatefulWidget {
  const TimeBlock({
    super.key,
    required this.event,
    required this.color,
    required this.onTap,
    this.onMoved,
    this.dense = false,
    this.draggable = true,
    this.left,
    this.width,
    this.compactTimeLabel,
  });

  final CalendarEvent event;

  /// 类型色（与圆点、卡片色条同源）。
  final Color color;
  final VoidCallback onTap;

  /// 拖动结束：参数是新的开始时刻（当天第几分钟）。
  final ValueChanged<int>? onMoved;

  /// 窄列模式（周视图 7 列）：只显示最必要的信息。
  final bool dense;

  /// 是否可拖动。已完成的事件不可拖（拖了也没意义）。
  final bool draggable;

  /// 重叠分栏时的左偏移与宽度。
  ///
  /// 由调用方（看板）用 `LayoutBuilder` 量出列宽后算好传进来。
  /// 之所以不在这里自己套 `Align`/`FractionallySizedBox`：
  /// 本组件返回的是 `Positioned`，必须是 `Stack` 的直接子级，
  /// 往里套布局会把 `Positioned` 埋进非 `Stack` 的父级而报错。
  final double? left;
  final double? width;

  /// 窄列（周视图）里额外显示的时刻文案，例如「8:00-9:50」。
  ///
  /// 为什么由调用方给：一天只有 1/7 屏宽，能不能放下 9 个字符取决于
  /// 列宽与重叠分栏数，只有看板知道。放不下时传 null，块里只留标题，
  /// 起止时间靠块的上下边缘 + 点开详情来读——总比截成「8:0…」好。
  ///
  /// 块高不足 [denseTimeMinHeight] 时同样不显示：硬塞会被裁掉半行字。
  final String? compactTimeLabel;

  @override
  State<TimeBlock> createState() => _TimeBlockState();
}

class _TimeBlockState extends State<TimeBlock> {
  double _dragPx = 0;
  bool _dragging = false;

  bool get _canDrag =>
      widget.draggable &&
      widget.onMoved != null &&
      !widget.event.isAllDay &&
      !widget.event.isCompleted;

  int get _startMinutes =>
      widget.event.startMinutes ?? TimelineMetrics.startMinutes;

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!_canDrag) {
      return;
    }
    setState(() {
      _dragging = true;
      _dragPx += details.delta.dy;
    });
  }

  void _handlePanEnd(DragEndDetails details) {
    if (!_canDrag || !_dragging) {
      return;
    }
    final double top = TimelineMetrics.offsetOf(_startMinutes) + _dragPx;
    final int newStart = TimelineMetrics.minutesAt(top);
    final int maxStart =
        TimelineMetrics.endMinutes - widget.event.durationMinutes;
    final int clamped = newStart.clamp(TimelineMetrics.startMinutes, maxStart);
    setState(() {
      _dragPx = 0;
      _dragging = false;
    });
    if (clamped != _startMinutes) {
      widget.onMoved!(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final CalendarEvent event = widget.event;
    final bool suggested = event.isAiSuggested;
    final bool done = event.isCompleted;

    // 已完成的用「弱化」表达：底色变浅、文字次级。不用删除线——
    // 时间块本来就小，删除线会把字压得看不清。
    final Color background = done
        ? palette.surfaceMuted
        : widget.color.withValues(alpha: suggested ? 0.10 : 0.14);
    final Color border =
        done ? palette.divider : widget.color.withValues(alpha: 0.55);

    // 窄列里「起止时间」只在块高够、且调用方认为放得下时显示。
    final double blockHeight = TimelineMetrics.heightOf(event);
    final bool showCompactTime = widget.dense &&
        widget.compactTimeLabel != null &&
        blockHeight >= TimelineMetrics.denseTimeMinHeight;
    // 一行标题约 11.4dp：块高不够两行就只给一行，别让第二行被裁成半个字。
    // 即使显示时刻，标题也保留两行——把「英语四级词汇」压成「英…」
    // 换一行 8:00，信息量是倒退的。
    final int titleLines =
        widget.dense ? (blockHeight >= 34 ? 2 : 1) : 3;

    final Widget content = Container(
      padding: EdgeInsets.symmetric(
        horizontal: widget.dense ? 4 : AppSpacing.s,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.tagRadius),
        border: Border.all(
          color: border,
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 左侧 3dp 色条：块很小的时候，颜色是最快的识别通道。
          Container(
            width: 3,
            decoration: BoxDecoration(
              color: done ? palette.textHint : widget.color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          SizedBox(width: widget.dense ? 3 : 6),
          Expanded(
            // OverflowBox + ClipRect：块可能只有 26dp 高，而「标题 + 时间」
            // 的自然高度比它大。直接放进固定高度的 Column 里会在 debug 下报
            // RenderFlex overflowed；这里让内容按自然高度排、由外层裁掉，
            // 效果就是真实日历那种「字被块边缘切掉」，而不是一屏红条。
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minHeight: 0,
                maxHeight: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      event.title,
                      maxLines: titleLines,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context).copyWith(
                        fontSize: widget.dense ? 9.5 : 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color:
                            done ? palette.textSecondary : palette.textPrimary,
                      ),
                    ),
                    if (!widget.dense) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        _timeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(context).copyWith(
                          fontSize: 9.5,
                          height: 1.15,
                          color: palette.textSecondary,
                        ),
                      ),
                    ] else if (showCompactTime) ...<Widget>[
                      const SizedBox(height: 1),
                      Text(
                        widget.compactTimeLabel!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(context).copyWith(
                          fontSize: 8,
                          height: 1.15,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );

    // 虚线边框表达「AI 建议、还没确认」。
    final Widget decorated = suggested
        ? CustomPaint(
            painter: _DashedBorderPainter(
              color: widget.color,
              radius: AppRadius.tagRadius,
            ),
            child: content,
          )
        : content;

    return Positioned(
      top: TimelineMetrics.topOf(event) + _dragPx,
      height: TimelineMetrics.heightOf(event),
      left: widget.left ?? 0,
      right: widget.left == null ? 0 : null,
      width: widget.width,
      child: Semantics(
        button: true,
        label: '${event.type.label}，${event.title}，$_timeLabel'
            '${suggested ? '，待确认' : ''}${done ? '，已完成' : ''}',
        child: GestureDetector(
          onTap: widget.onTap,
          onPanUpdate: _handlePanUpdate,
          onPanEnd: _handlePanEnd,
          child: AnimatedContainer(
            duration: Duration(milliseconds: _dragging ? 0 : 160),
            // 拖动时抬高并加阴影，让用户知道「这个东西正在被我拿着」。
            margin: EdgeInsets.symmetric(
              horizontal: widget.dense ? 1 : AppSpacing.xs,
              vertical: 1,
            ),
            decoration: _dragging
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.tagRadius),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: palette.shadow,
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  )
                : null,
            child: decorated,
          ),
        ),
      ),
    );
  }

  String get _timeLabel {
    final CalendarEvent e = widget.event;
    if (e.isAllDay) {
      return '全天';
    }
    if (e.endLabel.isEmpty) {
      return e.startLabel;
    }
    return e.timeRange;
  }
}

/// 给「AI 建议」的时间块画虚线边框。
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final RRect rect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    // 手写虚线：Flutter 没有内置 dash，逐段画比引入依赖更轻。
    final Path path = Path()..addRRect(rect);
    for (final PathMetric metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final double next = distance + 4;
        canvas.drawPath(
          metric.extractPath(distance, next.clamp(0, metric.length)),
          paint,
        );
        distance = next + 3;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}

/// 把「同一时段重叠的事件」横向分栏，避免两块完全叠在一起互相遮住。
///
/// 简单实现：把重叠的事件分到不同 lane（最多 3 条），每条占 1/laneCount 宽。
/// 接入真实日历引擎时这里应该换成标准的 day-view layout 算法，
/// 但项目一只需要「看得见两块」。
class OverlapLayout {
  const OverlapLayout(this.lane, this.laneCount);

  final int lane;
  final int laneCount;

  static Map<String, OverlapLayout> of(List<CalendarEvent> events) {
    final List<CalendarEvent> timed = events
        .where((CalendarEvent e) => !e.isAllDay && e.startMinutes != null)
        .toList()
      ..sort((CalendarEvent a, CalendarEvent b) =>
          (a.startMinutes ?? 0).compareTo(b.startMinutes ?? 0));

    final Map<String, OverlapLayout> result = <String, OverlapLayout>{};
    final List<List<CalendarEvent>> groups = <List<CalendarEvent>>[];

    for (final CalendarEvent event in timed) {
      final int start = event.startMinutes!;
      final int end = start + event.durationMinutes;
      bool placed = false;
      for (final List<CalendarEvent> group in groups) {
        final bool overlaps = group.any((CalendarEvent other) {
          final int otherStart = other.startMinutes!;
          final int otherEnd = otherStart + other.durationMinutes;
          return start < otherEnd && otherStart < end;
        });
        if (overlaps) {
          group.add(event);
          placed = true;
          break;
        }
      }
      if (!placed) {
        groups.add(<CalendarEvent>[event]);
      }
    }

    for (final List<CalendarEvent> group in groups) {
      for (int i = 0; i < group.length; i++) {
        result[group[i].id] = OverlapLayout(i, group.length);
      }
    }
    return result;
  }
}
