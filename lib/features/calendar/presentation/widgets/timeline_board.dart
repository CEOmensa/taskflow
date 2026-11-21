import 'package:flutter/material.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/calendar_event.dart';
import 'month_grid.dart';
import 'time_grid.dart';

/// 时间轴看板：日视图（1 列）与周视图（7 列）共用同一个组件。
///
/// 为什么共用：两个视图的差别只是「列数」，刻度、块高、拖动吸附、冲突提示
/// 完全一样。各写一份必然出现「日视图能拖、周视图拖不动」这类偏差。
///
/// 布局：
/// ```
/// [星期头（周视图才有）]
/// [全天事件条]
/// ┌────┬────┬────┬────┐
/// │刻度│ 列 │ 列 │ 列 │   ← 每列是 Stack，块按时间比例绝对定位
/// └────┴────┴────┴────┘
/// ```
class TimelineBoard extends StatefulWidget {
  const TimelineBoard({
    super.key,
    required this.days,
    required this.events,
    required this.onTapEvent,
    required this.onMoveEvent,
    this.selectedDay,
    this.onSelectDay,
    this.scrollToHour = 8,
    this.cancelToken = 0,
  });

  /// 要显示的日期（日视图 1 个、周视图 7 个）。
  final List<DateTime> days;

  /// 全部事件（内部按天过滤）。
  final List<CalendarEvent> events;

  final ValueChanged<CalendarEvent> onTapEvent;

  /// 拖动结束：把事件挪到新的开始时刻（当天第几分钟）。
  final void Function(CalendarEvent event, int newStartMinutes) onMoveEvent;

  final DateTime? selectedDay;
  final ValueChanged<DateTime>? onSelectDay;

  /// 初次滚动到的时刻（默认 8:00，而不是 6:00 —— 6-8 点通常是空的）。
  final int scrollToHour;

  /// 拖动取消令牌：父级（日历页）翻页 / 切视图 / 切后台时自增一次，
  /// 所有正在拖的块收到新值就复位。见 `TimeBlock.cancelToken`。
  final int cancelToken;

  @override
  State<TimelineBoard> createState() => _TimelineBoardState();
}

class _TimelineBoardState extends State<TimelineBoard> {
  /// 正在被长按拖动的块所属事件 id。
  ///
  /// 只用来决定绘制顺序：这块要排到当天所有块的最后（= 最上层）。
  /// 同一天里时间靠后的块默认后画，会盖住靠前的块——拖动中被压住，
  /// 用户会以为它没跟上手指。
  String? _draggingId;

  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: (widget.scrollToHour - TimelineMetrics.startHour)
            .clamp(0, 18) *
        TimelineMetrics.hourHeight,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TimelineBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级要求取消（翻页 / 切视图 / 切后台）：把「谁在最上层」也清掉，
    // 否则下一块被拿起来时，旧的 id 还留在列表里，绘制顺序会错一层。
    // didUpdateWidget 处在构建期，不能 setState；改字段后 build() 马上就会跑。
    if (widget.cancelToken != oldWidget.cancelToken) {
      _draggingId = null;
    }
  }

  bool get _dense => widget.days.length > 1;

  List<CalendarEvent> _eventsOf(DateTime day) => widget.events
      .where((CalendarEvent e) => AppDateUtils.isSameDay(e.date, day))
      .toList();

  /// 全天事件条只显示**当前看板范围内的**全天事件。
  ///
  /// 之前这里没按 [TimelineBoard.days] 过滤，日视图会把别的日子的全天事项
  /// 也铺在顶上——用户以为今天有一件事，其实那是下周的。
  List<CalendarEvent> get _allDayEvents => widget.events
      .where((CalendarEvent e) =>
          e.isAllDay &&
          widget.days.any((DateTime day) => AppDateUtils.isSameDay(e.date, day)))
      .toList();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // 日视图没有星期头（那是周视图 7 列才有的东西），而页面顶部只有
        // 「2026年11月」——滑到别的日子之后，用户根本看不出这是哪天。
        // 单独给一行完整日期；周视图不用管，它自己的表头已经写了 7 个日子。
        if (!_dense && widget.days.isNotEmpty) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(
              left: TimelineMetrics.gutterWidth,
              bottom: 2,
            ),
            child: Text(
              AppDateUtils.dayLabel(widget.days.single),
              style: AppTypography.bodyStrong(context).copyWith(fontSize: 13),
            ),
          ),
          const SizedBox(height: 2),
        ],
        if (_allDayEvents.isNotEmpty) ...<Widget>[
          _allDayStrip(context, palette),
          const SizedBox(height: AppSpacing.s),
        ],
        // 星期头（周视图）：可点击切到那一天
        if (_dense) ...<Widget>[
          _weekHeader(context, palette),
          const SizedBox(height: AppSpacing.xs),
        ],
        // 顶部留 8dp：刻度标签是「时刻 - 7dp」居中画的，6:00 那个标签
        // 有 7dp 长在网格上方，不留白就会被页面顶边齐刷刷切掉半行。
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SizedBox(
            height: TimelineMetrics.totalHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const TimeGutter(),
                Expanded(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    child: SizedBox(
                      height: TimelineMetrics.totalHeight,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          for (int i = 0; i < widget.days.length; i++)
                            Expanded(
                              child: _dayColumn(
                                context,
                                palette,
                                widget.days[i],
                                isLast: i == widget.days.length - 1,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        Row(
          children: <Widget>[
            Icon(Icons.touch_app_outlined, size: 13, color: palette.textHint),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '长按时间块可拖动改时间；虚线块是 AI 建议，确认后才能调整。'
                '跨日期请到安排详情里改。',
                style: AppTypography.caption(context).copyWith(
                  color: palette.textHint,
                  fontSize: 10.5,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _weekHeader(BuildContext context, AppPalette palette) {
    return Row(
      children: <Widget>[
        const SizedBox(width: TimelineMetrics.gutterWidth),
        for (final DateTime day in widget.days)
          Expanded(
            child: Semantics(
              button: true,
              selected: widget.selectedDay != null &&
                  AppDateUtils.isSameDay(day, widget.selectedDay!),
              label: AppDateUtils.dayLabel(day),
              child: InkWell(
                onTap: () => widget.onSelectDay?.call(day),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    children: <Widget>[
                      Text(
                        '周${AppDateUtils.weekdayLabels[day.weekday - 1]}',
                        style: AppTypography.overline(context).copyWith(
                          fontSize: 9.5,
                          letterSpacing: 0,
                          color: palette.textHint,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${day.day}',
                        style: AppTypography.numberSmall(context).copyWith(
                          fontSize: 13,
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 全天事件条：单独一行，不占时间轴。
  ///
  /// 「全天」放在 06:00 的位置会让人以为它从早上六点开始，
  /// 所以严格与时间轴分开。
  Widget _allDayStrip(BuildContext context, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '全天',
          style: AppTypography.overline(context).copyWith(letterSpacing: 0),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: <Widget>[
            for (final CalendarEvent event in _allDayEvents)
              InkWell(
                onTap: () => widget.onTapEvent(event),
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.s,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: MonthGrid.dotColorOf(event.type, palette)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    // 周视图里 7 天的全天事项挤在一行，不标日期就分不清是哪天。
                    _dense
                        ? '${event.date.day}日 ${event.title}'
                        : event.title,
                    style: AppTypography.caption(context).copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: MonthGrid.dotColorOf(event.type, palette),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _dayColumn(
    BuildContext context,
    AppPalette palette,
    DateTime day, {
    required bool isLast,
  }) {
    final List<CalendarEvent> dayEvents = _eventsOf(day)
        .where((CalendarEvent e) => !e.isAllDay)
        .toList();
    final Map<String, OverlapLayout> layout = OverlapLayout.of(dayEvents);
    final bool selected =
        widget.selectedDay != null && AppDateUtils.isSameDay(day, widget.selectedDay!);

    return Container(
      decoration: BoxDecoration(
        border: Border(
          right: isLast
              ? BorderSide.none
              : BorderSide(color: palette.divider.withValues(alpha: 0.5)),
        ),
        // 选中日给一层极淡的底色，周视图里知道自己在看哪天。
        color: selected && _dense
            ? palette.brand.withValues(alpha: 0.03)
            : Colors.transparent,
      ),
      // 用 LayoutBuilder 量出列宽，再把「第几栏 / 共几栏」直接算成像素。
      // 交给 Align/FractionallySizedBox 去做会把 TimeBlock 里的 Positioned
      // 埋进非 Stack 父级，运行期直接报 Incorrect use of ParentDataWidget。
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double columnWidth = constraints.maxWidth;
          // 拖动中的那块最后画。事件列表本身顺序不变，只是绘制顺序换一下，
          // 所以不存在「拖动一件东西，别的块跳位置」的观感。
          CalendarEvent? lifted;
          final List<CalendarEvent> behind = <CalendarEvent>[];
          for (final CalendarEvent event in dayEvents) {
            if (event.id == _draggingId) {
              lifted = event;
            } else {
              behind.add(event);
            }
          }
          return Stack(
            children: <Widget>[
              const Positioned.fill(child: TimeGridBackdrop()),
              for (final CalendarEvent event in behind)
                _lanedBlock(context, event, layout[event.id], columnWidth),
              if (lifted != null)
                _lanedBlock(context, lifted, layout[lifted.id], columnWidth),
            ],
          );
        },
      ),
    );
  }

  /// 同一时段重叠的事件横向分栏显示。
  ///
  /// 两块完全重叠时，上面那块会把下面那块整个盖住，用户以为「今天只有一件事」。
  /// 分栏后两件事都看得见，代价是每块窄一点——比看不见好。
  Widget _lanedBlock(
    BuildContext context,
    CalendarEvent event,
    OverlapLayout? layout,
    double columnWidth,
  ) {
    final AppPalette palette = context.palette;
    final int lane = layout?.lane ?? 0;
    final int laneCount = layout?.laneCount ?? 1;
    final double laneWidth = columnWidth / laneCount;

    // 周视图一天只有 1/7 屏宽（约 47dp），还要再扣掉色条与内边距，
    // 真正能放字的宽度只剩 30dp 上下：
    // - 58dp 以上（平板 / 重叠分栏只有一栏时）放得下「8:00-9:50」；
    // - 40dp 以上只放得下开始时刻「8:00」；
    // - 再窄就只留标题，起止时间靠块的上下边缘与点开详情来读。
    final String? compactLabel = !_dense
        ? null
        : (laneWidth >= 58
            ? event.compactTimeRange
            : (laneWidth >= 40 ? event.compactStartLabel : null));

    return TimeBlock(
      // 拖动开始时这块会被排到最后（换绘制顺序）。没有 key 的话，
      // 重排会让 Flutter 按位置匹配 Element，正在拖的那块的 State
      // （_armed / _dragPx）会串到别的块上——表现为「拖着 A，B 在动」。
      key: ValueKey<String>(event.id),
      event: event,
      color: MonthGrid.dotColorOf(event.type, palette),
      dense: _dense,
      compactTimeLabel: compactLabel,
      // AI 建议不可拖：它还没被用户认下，让它能被挪动，等于替用户
      // 决定了「这件事排在几点」。确认加入（变成正式安排）之后才能拖。
      draggable: !event.isAiSuggested,
      cancelToken: widget.cancelToken,
      left: laneCount <= 1 ? null : lane * laneWidth,
      width: laneCount <= 1 ? null : laneWidth,
      onTap: () => widget.onTapEvent(event),
      onMoved: (int newStart) => widget.onMoveEvent(event, newStart),
      onDragActiveChanged: (bool active) {
        if (!mounted) {
          return;
        }
        setState(() => _draggingId = active ? event.id : null);
      },
    );
  }
}
