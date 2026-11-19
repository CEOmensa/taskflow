import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/event_card.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/calendar_event.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../data/demo_calendar_store.dart';
import 'widgets/day_detail_sheet.dart';
import 'widgets/event_detail_sheet.dart';
import 'widgets/month_grid.dart';
import 'widgets/timeline_board.dart';
import 'widgets/view_switcher.dart';

/// 日历：四类事件（考试 / 任务 / 个人安排 / 学习计划）× 三种视图。
///
/// 与 V2.0 初版的差别：
/// - 事件不再是日历自己造的数据，而是 [DemoCalendarStore]（任务从
///   `DemoTaskStore` 实时派生）——任务页改了，这里立刻变；
/// - 月视图点日期会**打开当日详情半屏面板**，不只是把下方列表换个日期；
/// - 周视图有真正的时间网格与时间块，可拖动、有冲突提示；
/// - 日视图是从早到晚的纵向时间轴，不再是「一张显示几月几号的卡片」；
/// - 顶部可按类型筛选，图例与筛选合并成一排可点的胶囊。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage>
    with TodayAwareMixin<CalendarPage> {
  late DateTime _focusedMonth;
  late DateTime _selectedDate;
  CalendarView _view = CalendarView.month;

  /// 类型筛选：默认全开。
  final Set<EventType> _visibleTypes = <EventType>{...EventType.values};

  /// 视图内累计的水平位移。松手后按位移或速度判定要不要翻页。
  ///
  /// 月 / 周 / 日三种视图共用同一个阈值与同一套判定，所以三处的
  /// 「滑多远算数」完全一致——用户不用分别学。
  double _swipeDx = 0;

  /// 触发翻页需要的位移（dp）。太小会与「点日期 / 点时间块」抢手势，
  /// 太大则用户得拖很久才认账。
  static const double _swipeDistance = 56;

  /// 触发翻页需要的甩动速度（px/s）。慢拖靠距离，快甩靠速度。
  static const double _swipeVelocity = 300;

  DemoCalendarStore get _store => DemoCalendarStore.instance;

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(now.year, now.month, 1);
    _selectedDate = AppDateUtils.dateOnly(now);
    _store.addListener(_onDataChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) {
      return;
    }
    // 任务在别处被改动（新增 / 完成 / 删除），日历跟着重绘。
    setState(() {});
  }

  /// 应用类型筛选后的事件列表。
  ///
  /// V2.6 起没有「页面内的拖动覆盖表」了：拖动直接写回数据源，
  /// 所以这里只做筛选。`_moved` 那套覆盖值曾经让「日历上 9:00、
  /// 任务页 10:00」同时存在，用户没法判断哪个是真时间。
  List<CalendarEvent> get _events {
    return _store.events
        .where((CalendarEvent e) => _visibleTypes.contains(e.type))
        .toList();
  }

  void _changeMonth(int delta) {
    setState(() {
      _focusedMonth = AppDateUtils.addMonths(_focusedMonth, delta);
      final int lastDay =
          DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
      _selectedDate = DateTime(
        _focusedMonth.year,
        _focusedMonth.month,
        _selectedDate.day > lastDay ? lastDay : _selectedDate.day,
      );
    });
  }

  /// 视图内左右滑：左滑下一页、右滑上一页。月 / 周 / 日三个视图共用。
  ///
  /// 为什么不给三个视图各写一套：阈值、方向、取消规则一旦分家，就会出现
  /// 「月视图滑 56dp 生效、日视图要滑 100dp」这种谁也说不清的差异。
  ///
  /// 日期怎么算由调用方给（月：`_changeMonth`；周 / 日：`_shiftDays`），
  /// 这里只负责判定「算不算一次滑动」。
  ///
  /// 与时间块不冲突：时间块只挂了点按与**长按**识别器。普通横向滑动时
  /// 长按还没成立就被抢先判负，手势落到这里；长按一旦成立，竞技场已经
  /// 结算给长按识别器，这里收不到后续移动——这正是「拖着块不会翻页」。
  Widget _withHorizontalSwipe({
    required Widget child,
    required VoidCallback onNext,
    required VoidCallback onPrev,
  }) {
    return GestureDetector(
      onHorizontalDragStart: (DragStartDetails _) => _swipeDx = 0,
      onHorizontalDragUpdate: (DragUpdateDetails details) {
        _swipeDx += details.delta.dx;
      },
      onHorizontalDragEnd: (DragEndDetails details) {
        final double dx = _swipeDx;
        // 先清零再判断：回调里可能同步改状态触发重建，留着旧值会波及下一次。
        _swipeDx = 0;
        final double velocity = details.primaryVelocity ?? 0;
        if (dx <= -_swipeDistance || velocity <= -_swipeVelocity) {
          onNext();
        } else if (dx >= _swipeDistance || velocity >= _swipeVelocity) {
          onPrev();
        }
      },
      child: child,
    );
  }

  /// 周 / 日视图按「一页」平移：周视图一次 7 天、日视图一次 1 天。
  ///
  /// 用 `DateTime(y, m, d + delta)` 而不是 `add(Duration(days: delta))`：
  /// 日历运算走的是「年月日」，跨月、跨年、闰年都由 `DateTime` 自己规范化
  /// （1 月 31 日 +1 → 2 月 1 日；2028 年 2 月 28 日 +1 → 2 月 29 日）。
  /// `Duration` 走的是「经过了多少时间」，遇到夏令时会漂一小时。
  ///
  /// 周视图 +7 / -7 天然保持星期几：同一个星期几，日期差正好是 7 的倍数。
  void _shiftDays(int delta) {
    setState(() {
      final DateTime next = DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day + delta,
      );
      _selectedDate = next;
      // 顶部月份标签跟着走：周视图滑到 12 月，标题还写「11月」就是错的。
      _focusedMonth = DateTime(next.year, next.month, 1);
    });
  }

  /// 切换视图：始终围绕**当前选中日期**，不回到今天。
  ///
  /// 顺带把月份对齐到选中日期所在月：从「12 月的那一周」切回月视图时，
  /// 若不对齐，网格还停在 11 月，用户会看到「选中日在屏外」。
  void _switchView(CalendarView view) {
    if (view == _view) {
      return;
    }
    setState(() {
      _view = view;
      _focusedMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);
    });
  }

  /// 月视图点某天：选中它，并**打开当日详情面板**。
  void _selectDate(DateTime date) {
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(date);
      if (date.month != _focusedMonth.month ||
          date.year != _focusedMonth.year) {
        _focusedMonth = DateTime(date.year, date.month, 1);
      }
    });
    _openDayDetail(_selectedDate);
  }

  void _openDayDetail(DateTime day) {
    DayDetailSheet.show(
      context,
      day: day,
      events: _store.onDay(day).where(
            (CalendarEvent e) => _visibleTypes.contains(e.type),
          ).toList(),
      today: now,
      onTapEvent: _showEventDetail,
      onAdd: () => _showNoQuickAddHint(day),
    );
  }

  void _showNoQuickAddHint(DateTime day) {
    // 面板里点「加一条」时，先关掉面板再给提示：否则提示被面板挡住。
    Navigator.of(context).maybePop();
    AppFeedback.message(
      context,
      '用右下角的「+」添加：可以先说一句话，也可以直接填表单',
    );
  }

  void _goToday() {
    refreshNow();
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(now);
      _focusedMonth = DateTime(now.year, now.month, 1);
    });
  }

  void _toggleType(EventType type) {
    setState(() {
      if (_visibleTypes.contains(type)) {
        // 不允许把四类全关掉：全关之后页面一片空白，用户会以为数据没了。
        if (_visibleTypes.length == 1) {
          return;
        }
        _visibleTypes.remove(type);
      } else {
        _visibleTypes.add(type);
      }
    });
  }

  /// 拖动时间块后的处理：写回数据源，再做冲突检查。
  ///
  /// 顺序是先写后查：冲突检查要拿**移动之后**的列表判断，
  /// 否则自己还停在旧位置，比出来的结果是错的。
  ///
  /// 写回失败（例如只到日的任务在日历上是全天条，没有可挪的时刻）时
  /// 不提交任何东西：块自己弹回原位，提示告诉用户该去哪里改。
  void _moveEvent(CalendarEvent event, int newStartMinutes) {
    final bool moved = _store.moveEvent(event.id, newStartMinutes);
    if (!moved) {
      AppFeedback.message(
        context,
        '这一条没有具体时刻，改不了位置——到任务详情里改时间吧',
      );
      return;
    }

    final int newEnd = newStartMinutes + event.durationMinutes;
    final List<CalendarEvent> sameDay = _store
        .onDay(event.date)
        .where((CalendarEvent e) =>
            e.id != event.id && !e.isAllDay && e.startMinutes != null)
        .toList();

    final CalendarEvent? conflict = sameDay.cast<CalendarEvent?>().firstWhere(
      (CalendarEvent? other) {
        if (other == null) {
          return false;
        }
        final int otherStart = other.startMinutes!;
        final int otherEnd = otherStart + other.durationMinutes;
        return newStartMinutes < otherEnd && otherStart < newEnd;
      },
      orElse: () => null,
    );

    final String time = ClockLabel.of(newStartMinutes);
    if (conflict != null) {
      // 不静默覆盖：两块都留着，同时用提示把重叠这件事说清楚。
      AppFeedback.message(
        context,
        '已移到 $time，但与「${conflict.title}」时间重叠——两块会并排显示，'
        '你可以再挪一次或改那条的时间',
      );
    } else {
      AppFeedback.message(context, '已移到 $time');
    }
  }

  /// 事件详情：与概览页共用同一个面板（`showEventDetailSheet`）。
  void _showEventDetail(CalendarEvent event) {
    showEventDetailSheet(context, event);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<CalendarEvent> visible = _visibleEventsForList();

    return AppScaffold(
      title: AppStrings.calendar,
      subtitle: '考试、任务、个人安排、学习计划都在这里',
      trailing: _todayButton(context, palette),
      // 与工作台共用同一个 [QuickAddFab]：同一个动作在两页长得不一样，
      // 用户会以为是两件不同的事（验收清单「组件与复用」那条）。
      body: Stack(
        children: <Widget>[
          ListView(
            padding: const EdgeInsets.only(bottom: 96),
            children: <Widget>[
              _monthBar(context, palette),
              const SizedBox(height: AppSpacing.m),
              _typeFilter(context),
              const SizedBox(height: AppSpacing.l),
              _buildViewBody(context, palette),
              const SizedBox(height: AppSpacing.sectionGap),
              SectionHeader(
                title: _view == CalendarView.week
                    ? _weekRangeLabel()
                    : '${AppDateUtils.dayLabel(_selectedDate)} 的安排',
                subtitle: '共 ${visible.length} 项',
                // 月视图里，下方列表与「点日期弹出的面板」是同一份数据，
                // 但面板更适合快速浏览；这里给一个显式入口，不用先点格子。
                actionLabel: _view == CalendarView.month ? '当日详情' : null,
                onAction: _view == CalendarView.month
                    ? () => _openDayDetail(_selectedDate)
                    : null,
              ),
              const SizedBox(height: AppSpacing.m),
              if (visible.isEmpty)
                _emptyState(context, palette)
              else
                Column(
                  children: <Widget>[
                    for (int i = 0; i < visible.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                      EventCard(
                        event: visible[i],
                        showDate: _view != CalendarView.day,
                        onTap: () => _showEventDetail(visible[i]),
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: AppSpacing.xl),
              Center(
                child: StatusTag(
                  label: AppStrings.demoBadge,
                  tone: StatusTone.neutral,
                  compact: true,
                ),
              ),
            ],
          ),
          const Positioned(
            right: 0,
            bottom: AppSpacing.xl,
            child: QuickAddFab(),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context, AppPalette palette) {
    final bool filtered = _visibleTypes.length < EventType.values.length;
    // 周视图下方列表是整周的，写「这一天」会让人以为只看了其中一天。
    final String title =
        _view == CalendarView.week ? '这一周还没有安排' : '这一天还没有安排';
    return AppCard(
      child: EmptyState(
        compact: true,
        icon: Icons.event_available_outlined,
        title: title,
        message: filtered
            ? '当前隐藏了部分事件类型，点上面的类型胶囊可以重新显示。'
            : '左右滑动换一页，或者切换日期和视图',
      ),
    );
  }

  List<CalendarEvent> _visibleEventsForList() {
    switch (_view) {
      case CalendarView.month:
      case CalendarView.day:
        return _events
            .where((CalendarEvent e) =>
                AppDateUtils.isSameDay(e.date, _selectedDate))
            .toList();
      case CalendarView.week:
        final List<DateTime> week = AppDateUtils.weekDays(_selectedDate);
        return _events
            .where((CalendarEvent e) =>
                week.any((DateTime d) => AppDateUtils.isSameDay(e.date, d)))
            .toList();
    }
  }

  Widget _todayButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '回到今天',
      child: InkWell(
        onTap: _goToday,
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Text(
            '今天',
            style: AppTypography.bodyStrong(context).copyWith(
              fontSize: 12.5,
              color: palette.brandInk,
            ),
          ),
        ),
      ),
    );
  }

  Widget _monthBar(BuildContext context, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            IconButton(
              onPressed: () => _changeMonth(-1),
              icon: Icon(Icons.chevron_left_rounded,
                  color: palette.textSecondary),
              tooltip: '上个月',
            ),
            Text(
              AppDateUtils.monthLabel(_focusedMonth),
              style: AppTypography.pageTitle(context),
            ),
            IconButton(
              onPressed: () => _changeMonth(1),
              icon: Icon(Icons.chevron_right_rounded,
                  color: palette.textSecondary),
              tooltip: '下个月',
            ),
            const Spacer(),
          ],
        ),
        const SizedBox(height: AppSpacing.s),
        Align(
          alignment: Alignment.centerRight,
          child: ViewSwitcher(
            value: _view,
            onChanged: _switchView,
          ),
        ),
      ],
    );
  }

  /// 类型筛选：图例 + 筛选合并成一排可点的胶囊。
  ///
  /// 原来的图例只是「几个彩色点 + 文字」，用户看完知道颜色含义但没法只看考试。
  /// 合并之后既保留图例的解释力，又多了筛选能力，还省了一行垂直空间。
  Widget _typeFilter(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.s,
      children: <Widget>[
        for (final EventType type in EventType.values)
          AppFilterChip(
            label: type.label,
            selected: _visibleTypes.contains(type),
            count: _store.countOf(type),
            onTap: () => _toggleType(type),
          ),
      ],
    );
  }

  /// 周视图标题应反映**当前选中的那一周**，而不是笼统写「本周安排」。
  String _weekRangeLabel() {
    final List<DateTime> week = AppDateUtils.weekDays(_selectedDate);
    final DateTime first = week.first;
    final DateTime last = week.last;
    final String end = first.month == last.month
        ? '${last.day}日'
        : '${last.month}月${last.day}日';
    return '${first.month}月${first.day}日 - $end 安排';
  }

  Widget _buildViewBody(BuildContext context, AppPalette palette) {
    switch (_view) {
      case CalendarView.month:
        return _withHorizontalSwipe(
          onPrev: () => _changeMonth(-1),
          onNext: () => _changeMonth(1),
          child: MonthGrid(
            month: _focusedMonth,
            selectedDate: _selectedDate,
            today: now,
            events: _events,
            onSelect: _selectDate,
          ),
        );

      case CalendarView.week:
        return _withHorizontalSwipe(
          onPrev: () => _shiftDays(-7),
          onNext: () => _shiftDays(7),
          child: TimelineBoard(
            days: AppDateUtils.weekDays(_selectedDate),
            events: _events,
            selectedDay: _selectedDate,
            onSelectDay: (DateTime day) => setState(() => _selectedDate = day),
            onTapEvent: _showEventDetail,
            onMoveEvent: _moveEvent,
          ),
        );

      case CalendarView.day:
        return _withHorizontalSwipe(
          onPrev: () => _shiftDays(-1),
          onNext: () => _shiftDays(1),
          child: TimelineBoard(
            days: <DateTime>[_selectedDate],
            events: _events,
            onTapEvent: _showEventDetail,
            onMoveEvent: _moveEvent,
          ),
        );
    }
  }
}
