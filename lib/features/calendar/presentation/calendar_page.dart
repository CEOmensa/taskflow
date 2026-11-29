import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/calendar_event.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../tasks/presentation/widgets/arrangement_card.dart';
import '../data/demo_calendar_store.dart';
import 'widgets/day_detail_sheet.dart';
import 'widgets/ai_suggestion_sheet.dart';
import 'widgets/month_grid.dart';
import 'widgets/timeline_board.dart';
import 'widgets/view_switcher.dart';

/// 日历：三类安排（考试 / 任务 / 个人安排）× 三种视图。
///
/// ## B6 收口了三件事
///
/// 1. **数据源**：正式区读 `ArrangementStore.confirmedArrangements`，
///    建议区读 `aiSuggestions`。日历不再有自己的一份事件列表，
///    也没有「日期覆盖表」——拖动直接写回中央 Store。
/// 2. **类型**：只剩三类。「AI 建议」是状态（虚线 + 待确认），不是第四类。
/// 3. **交互**：长按才拖、冲突先问、切页/切视图/切后台都取消拖动。
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});

  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage>
    with TodayAwareMixin<CalendarPage>, WidgetsBindingObserver {
  late DateTime _focusedMonth;
  late DateTime _selectedDate;
  CalendarView _view = CalendarView.month;

  /// 类型筛选：默认全开（三类）。
  final Set<ArrangementType> _visibleTypes = <ArrangementType>{
    ...ArrangementType.values,
  };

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

  /// **拖动取消令牌**：每次翻页 / 切视图 / 切后台自增。
  ///
  /// 时间块的拖动状态住在 `TimeBlock` 自己的 State 里，页面没法直接喊停。
  /// 父级把一个自增的整数传下去，块在 `didUpdateWidget` 里发现数变了就
  /// 复位——比让页面去持有每一块的回调干净得多，也不会漏掉新加进来的块。
  int _dragEpoch = 0;

  DemoCalendarStore get _store => DemoCalendarStore.instance;
  ArrangementStore get _arrangements => ArrangementStore.instance;

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(now.year, now.month, 1);
    _selectedDate = AppDateUtils.dateOnly(now);
    _store.addListener(_onDataChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) {
      return;
    }
    // 安排在别处被改动（新增 / 完成 / 删除 / 拖时间），日历跟着重绘。
    setState(() {});
  }

  /// 上一次看到的「这一页是否还在前台」。
  ///
  /// 底部四个栏目用 `IndexedStack` 保活，切走的那一页**不会** dispose，
  /// 系统也不会给正在按着的那根手指补发取消事件。于是拖动状态留在
  /// `TimeBlock` 里：切走再回来，块歪在半空；中途松手，还会补一次提交，
  /// 用户明明已经离开日历页了，时间却被改了。
  ///
  /// `AppShell` 用 `TickerMode` 关掉隐藏页的动画，这里把它当作
  /// 「页面还在不在前台」的现成信号：一变 false 就取消拖动（项目四）。
  /// 初值给 null 而不是 true：日历不是首屏，第一次 `didChangeDependencies`
  /// 时它本来就是隐藏的，不该为此白跑一次 setState。
  bool? _pageActive;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool active = TickerMode.valuesOf(context).enabled;
    if (_pageActive == true && !active) {
      _cancelDrag();
    }
    _pageActive = active;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 切后台 / 来电 / 系统手势收走指针：正在拖的那一块必须回到原位。
    // 光靠 `PointerCancel` 不够——应用被挂起时 Flutter 不一定补发取消事件，
    // 回来就会看到块歪在半空，与数据里的时间对不上。
    if (state == AppLifecycleState.resumed) {
      return;
    }
    _cancelDrag();
  }

  /// 让所有时间块回到原位。
  ///
  /// 自增 [_dragEpoch] 会顺着 `cancelToken` 传到每个 [TimeBlock]，
  /// 它们在 `didUpdateWidget` 里复位——所以这**一次** setState 就够了，
  /// 页面不需要挨个去问「谁正在拖」。
  ///
  /// 唯一要小心的是时机：生命周期回调有时就在一帧的构建过程中触发，
  /// 那时 setState 会撞上「setState() called during build」。真处于构建期
  /// 就推到帧末；其余情况（事件回调、手势、翻页）立刻改，别拖一帧——
  /// 拖一帧意味着画面里块还歪着，用户会看到它「先飘一下再弹回来」。
  void _cancelDrag() {
    if (!mounted) {
      return;
    }
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (mounted) {
          setState(() => _dragEpoch++);
        }
      });
      return;
    }
    setState(() => _dragEpoch++);
  }

  // ---------------------------------------------------------------------------
  // 数据
  // ---------------------------------------------------------------------------

  /// **有日期**的正式安排：列表与统计用它。
  ///
  /// `dueAt != null` 只在这里过滤——时间轴画不出没有日期的块。
  /// 但这些安排不能因此从日历消失：它们进 [_unscheduledArrangements]，
  /// 由页面下方的「未安排时间」区域展示。清单和概览本来就看得见它们，
  /// 日历单方面隐藏，正是「三端不一致」最刺眼的一种。
  List<Arrangement> get _scheduledArrangements {
    final List<Arrangement> list = _arrangements.confirmedArrangements
        .where((Arrangement a) =>
            a.dueAt != null && _visibleTypes.contains(a.arrangementType))
        .toList();
    list.sort(_compareArrangement);
    return list;
  }

  /// **没有日期**的正式安排：日历的「未安排时间」区域。
  ///
  /// 刻意**不跟类型胶囊走**。胶囊是时间轴 / 当日列表的查看器；这一区存在
  /// 的意义就是「三端都能看见它」。如果点掉「任务」就让无日期的任务消失，
  /// 它又变成「只在清单和概览里有」——正是本次要修的那个问题。
  ///
  /// 排序与清单「无明确时间」组一致（按标题），三端顺序可预期。
  List<Arrangement> get _unscheduledArrangements {
    final List<Arrangement> list = _arrangements.confirmedArrangements
        .where((Arrangement a) => a.dueAt == null)
        .toList();
    list.sort((Arrangement a, Arrangement b) =>
        a.displayTitle.compareTo(b.displayTitle));
    return list;
  }

  /// 时间块（正式 + 建议，看板专用）。
  List<CalendarEvent> get _boardEvents => _store.boardEvents
      .where((CalendarEvent e) => _visibleTypes.contains(e.type))
      .toList();

  /// 与 [DemoCalendarStore] 同一套排序：日期 → 全天优先 → 开始时刻 → 标题。
  static int _compareArrangement(Arrangement a, Arrangement b) {
    final DateTime ad = AppDateUtils.dateOnly(a.dueAt!);
    final DateTime bd = AppDateUtils.dateOnly(b.dueAt!);
    final int byDate = ad.compareTo(bd);
    if (byDate != 0) {
      return byDate;
    }
    if (a.dueHasTime != b.dueHasTime) {
      return a.dueHasTime ? 1 : -1;
    }
    final int am = a.dueAt!.hour * 60 + a.dueAt!.minute;
    final int bm = b.dueAt!.hour * 60 + b.dueAt!.minute;
    if (am != bm) {
      return am.compareTo(bm);
    }
    return (a.arrangementTitle ?? '').compareTo(b.arrangementTitle ?? '');
  }

  // ---------------------------------------------------------------------------
  // 日期与视图
  // ---------------------------------------------------------------------------

  void _changeMonth(int delta) {
    _cancelDrag();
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
    _cancelDrag();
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
    _cancelDrag();
    setState(() {
      _view = view;
      _focusedMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);
    });
  }

  /// 月视图点某天：选中它，并**打开当日详情面板**。
  void _selectDate(DateTime date) {
    _cancelDrag();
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
    final DateTime target = AppDateUtils.dateOnly(day);
    final List<Arrangement> dayItems = _arrangements.confirmedArrangements
        .where((Arrangement a) =>
            a.dueAt != null &&
            _visibleTypes.contains(a.arrangementType) &&
            AppDateUtils.isSameDay(AppDateUtils.dateOnly(a.dueAt!), target))
        .toList()
      ..sort(_compareArrangement);
    DayDetailSheet.show(
      context,
      day: day,
      arrangements: dayItems,
      now: now,
      onTapArrangement: _openDetail,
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
    _cancelDrag();
    setState(() {
      _selectedDate = AppDateUtils.dateOnly(now);
      _focusedMonth = DateTime(now.year, now.month, 1);
    });
  }

  void _toggleType(ArrangementType type) {
    setState(() {
      if (_visibleTypes.contains(type)) {
        // 不允许把三类全关掉：全关之后页面一片空白，用户会以为数据没了。
        if (_visibleTypes.length == 1) {
          return;
        }
        _visibleTypes.remove(type);
      } else {
        _visibleTypes.add(type);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // 拖动
  // ---------------------------------------------------------------------------

  /// 拖动时间块后的处理。
  ///
  /// ## 顺序很重要（B6 改）
  ///
  /// 旧版是「先写库、再查冲突、然后用提示条说撞了」——用户松手那一刻
  /// 数据已经变了，所谓「提示」其实是事后通知，想反悔只能再拖一次。
  ///
  /// 现在：**先算、再问、最后写**。
  /// 1. 计算新的开始 / 结束（时长取自事件本身，绝不改动）；
  /// 2. 只与**正式安排**比冲突，排除自己；
  /// 3. 无冲突 → 直接写；有冲突 → 弹确认框；
  /// 4. 取消 → 一个字都不写（块自己停在原位，因为数据没变）；
  /// 5. 确认 → 才写回 Store。
  ///
  /// 不静默覆盖是底线：被撞的那一条不会为了让路而被挪走或删除。
  Future<void> _moveEvent(CalendarEvent event, int newStartMinutes) async {
    final Arrangement? target = _arrangements.byId(event.id);
    if (target == null || !target.isActive) {
      return;
    }
    // AI 建议不可拖：它还没被用户认下，把它挪来挪去等于替用户拍板。
    if (target.isAiSuggested) {
      AppFeedback.message(context, '这是 AI 建议，确认加入后才能调整时间');
      return;
    }

    final int duration = event.durationMinutes;
    final int newEnd = newStartMinutes + duration;

    final CalendarEvent? conflict = _conflictOf(
      event: event,
      newStart: newStartMinutes,
      newEnd: newEnd,
    );

    final String time = ClockLabel.of(newStartMinutes);

    if (conflict == null) {
      if (!await _saveMove(event.id, newStartMinutes)) {
        return;
      }
      if (!mounted) {
        return;
      }
      AppFeedback.message(context, '已移到 $time');
      return;
    }

    final bool? save = await ConfirmDialog.show(
      context,
      title: '时间冲突',
      message: '「${event.title}」改到 $time 后，会与「${conflict.title}」'
          '（${conflict.timeRange}）重叠。仍然保存吗？',
      confirmLabel: '仍然保存',
      icon: Icons.warning_amber_rounded,
    );
    if (!mounted || save != true) {
      // 取消：什么都不写。块还在原位，因为数据从来没动过。
      return;
    }
    if (!await _saveMove(event.id, newStartMinutes)) {
      return;
    }
    if (!mounted) {
      return;
    }
    AppFeedback.message(context, '已移到 $time，与「${conflict.title}」时间重叠');
  }

  /// 勾选 / 取消勾选。**落库成功才提示**（V2.8 R1）。
  ///
  /// 日历上的圆环和清单上的圆环是同一个动作，说法必须一致：
  /// 成功说「已标记完成」，被门禁拒绝说「已经不在了」，
  /// 写库失败说「本地保存失败」——三种情况不能混成一句「操作失败」。
  Future<void> _toggleArrangement(String id) async {
    final Arrangement? before = ArrangementStore.instance.byId(id);
    final bool wasCompleted = before?.isCompleted ?? false;
    try {
      final bool ok = await ArrangementStore.instance.toggle(id);
      if (!mounted) {
        return;
      }
      AppFeedback.message(
        context,
        ok
            ? (wasCompleted ? '已恢复为待完成' : '已标记完成')
            : '这条安排已经不在了',
      );
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
    }
  }

  /// 落库一次拖拽结果。**返回 true 才代表真的存住了**。
  ///
  /// 三种「没成」要分开说：门禁拒绝（没有具体时刻）说原因，写库失败说
  /// 「本地保存失败」——它们对用户的含义完全不同。
  Future<bool> _saveMove(String id, int newStartMinutes) async {
    try {
      final bool moved = await _store.moveEvent(id, newStartMinutes);
      if (moved || !mounted) {
        return moved;
      }
      AppFeedback.message(
        context,
        '这一条没有具体时刻，改不了位置——到安排详情里改时间吧',
      );
      return false;
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return false;
    }
  }

  /// 与**其他正式安排**的重叠检查（排除自己、排除全天）。
  CalendarEvent? _conflictOf({
    required CalendarEvent event,
    required int newStart,
    required int newEnd,
  }) {
    final List<CalendarEvent> sameDay = _store
        .boardOnDay(event.date)
        .where((CalendarEvent e) =>
            e.id != event.id &&
            !e.isAiSuggested &&
            !e.isAllDay &&
            e.startMinutes != null)
        .toList();

    for (final CalendarEvent other in sameDay) {
      final int otherStart = other.startMinutes!;
      final int otherEnd = otherStart + other.durationMinutes;
      if (newStart < otherEnd && otherStart < newEnd) {
        return other;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 入口
  // ---------------------------------------------------------------------------

  /// 点时间块 / 列表卡片。
  ///
  /// - 正式安排 → 统一详情页（按 id 读 Store，不用旧快照）；
  /// - AI 建议 → 只读面板（还没进入三处，不能给「编辑 / 删除」）。
  void _onEventTap(CalendarEvent event) {
    final Arrangement? arrangement = _arrangements.byId(event.id);
    if (arrangement == null || !arrangement.isActive) {
      return;
    }
    if (arrangement.isAiSuggested) {
      showAiSuggestionSheet(context, event: event, arrangement: arrangement);
      return;
    }
    _openDetail(arrangement);
  }

  void _openDetail(Arrangement arrangement) {
    Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: arrangement.id),
    );
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return AppScaffold(
      title: AppStrings.calendar,
      subtitle: '考试、任务、个人安排都在这里',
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
              _buildViewArea(context),
              const SizedBox(height: AppSpacing.sectionGap),
              _listHeader(context),
              const SizedBox(height: AppSpacing.m),
              _buildList(context, palette),
              _buildUnscheduledSection(context),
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
            // 「2026年11月」在 1.35 倍字体下比 360dp 屏减去两个箭头还宽，
            // 直接写 Text 会溢出一截（黄黑条纹）。这里让它**缩**而不是截：
            // 月份是页面的主锚点，截成「2026年1…」比略小一号更难认。
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  AppDateUtils.monthLabel(_focusedMonth),
                  style: AppTypography.pageTitle(context),
                ),
              ),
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
  /// 只有三类。**AI 建议不占一格**——它不是类型，是状态；给它开一格，
  /// 用户就会以为「学习计划」又回来了。建议块在看板上用虚线区分。
  Widget _typeFilter(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.s,
      children: <Widget>[
        for (final ArrangementType type in ArrangementType.values)
          AppFilterChip(
            label: type.label,
            selected: _visibleTypes.contains(type),
            count: _store.countOf(type),
            onTap: () => _toggleType(type),
          ),
      ],
    );
  }

  Widget _listHeader(BuildContext context) {
    final int count = _scheduledArrangements
        .where((Arrangement a) => _inListRange(a.dueAt!))
        .length;
    return SectionHeader(
      title: _view == CalendarView.week
          ? _weekRangeLabel()
          : '${AppDateUtils.dayLabel(_selectedDate)} 的安排',
      subtitle: '共 $count 项',
      // 月视图里，下方列表与「点日期弹出的面板」是同一份数据，
      // 但面板更适合快速浏览；这里给一个显式入口，不用先点格子。
      actionLabel: _view == CalendarView.month ? '当日详情' : null,
      onAction:
          _view == CalendarView.month ? () => _openDayDetail(_selectedDate) : null,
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

  bool _inListRange(DateTime at) {
    final DateTime day = AppDateUtils.dateOnly(at);
    switch (_view) {
      case CalendarView.month:
      case CalendarView.day:
        return AppDateUtils.isSameDay(day, _selectedDate);
      case CalendarView.week:
        return AppDateUtils.weekDays(_selectedDate)
            .any((DateTime d) => AppDateUtils.isSameDay(day, d));
    }
  }

  Widget _buildList(BuildContext context, AppPalette palette) {
    final List<Arrangement> items = _scheduledArrangements
        .where((Arrangement a) => _inListRange(a.dueAt!))
        .toList();

    if (items.isEmpty) {
      return _emptyState(context, palette);
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < items.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.itemGap),
          ArrangementCard(
            arrangement: items[i],
            now: now,
            onTap: () => _openDetail(items[i]),
            // 三类都能在日历上勾完成：勾完清单、概览、详情同步变。
            onToggle: () => _toggleArrangement(items[i].id),
            pending: _arrangements.isWriting(items[i].id),
          ),
        ],
      ],
    );
  }

  /// 「未安排时间」区域：正式安排里没有 `dueAt` 的那些。
  ///
  /// 为什么不塞进时间轴：块的位置就是它的时间，没有时间就没有位置。
  /// 编一个 00:00 或「今天全天」是**造假**——用户会在日历上看到一条
  /// 他从未设置过的安排，转头去清单核对，发现时间和自己记的不一样。
  ///
  /// 所以它单独成区，用与清单 / 概览**同一张** [ArrangementCard]：
  /// 标题、类型标签、「未设置时间」、完成圆圈、来源行、详情入口全都一样。
  /// 用户在这里勾完成、点进详情改日期，改完这条安排立刻离开本区、
  /// 出现在对应日期的时间轴上——因为三端读的是同一份
  /// [ArrangementStore.confirmedArrangements]。
  Widget _buildUnscheduledSection(BuildContext context) {
    final List<Arrangement> items = _unscheduledArrangements;
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: AppSpacing.sectionGap),
        SectionHeader(
          title: '未安排时间',
          subtitle: '共 ${items.length} 项 · 不进时间轴，设定日期后自动归位',
        ),
        const SizedBox(height: AppSpacing.m),
        for (int i = 0; i < items.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.itemGap),
          ArrangementCard(
            arrangement: items[i],
            now: now,
            onTap: () => _openDetail(items[i]),
            onToggle: () => _toggleArrangement(items[i].id),
            pending: _arrangements.isWriting(items[i].id),
          ),
        ],
      ],
    );
  }

  Widget _emptyState(BuildContext context, AppPalette palette) {
    final bool filtered =
        _visibleTypes.length < ArrangementType.values.length;
    // 周视图下方列表是整周的，写「这一天」会让人以为只看了其中一天。
    final String title =
        _view == CalendarView.week ? '这一周还没有安排' : '这一天还没有安排';
    return AppCard(
      child: EmptyState(
        compact: true,
        icon: Icons.event_available_outlined,
        title: title,
        message: filtered
            ? '当前隐藏了部分安排类型，点上面的类型胶囊可以重新显示。'
            : '左右滑动换一页，或者切换日期和视图',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 视图区（含过渡动画）
  // ---------------------------------------------------------------------------

  /// 视图区的**过渡动画**（B6）。
  ///
  /// 三种切换都走这里：月→周→日、以及月→月 / 周→周 / 日→日翻页。
  /// 用的是「淡入 + 3% 横移」的轻量共享轴效果，不是一整套滑动转场——
  /// 日历一屏内容很多，横着推屏会让人找不到刚看的那一块。
  ///
  /// `key` 里带上了「视图 + 当前页锚点」：锚点一变，[AnimatedSwitcher]
  /// 就认作新内容，于是翻页也有过渡，而不是硬切。
  Widget _buildViewArea(BuildContext context) {
    final String key = '${_view.name}-${_anchorStamp()}';
    return _withHorizontalSwipe(
      onPrev: _onSwipePrev,
      onNext: _onSwipeNext,
      child: AnimatedSwitcher(
        duration: context.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        // 默认的 layoutBuilder 会把新旧两块叠在一起取**最大高度**：
        // 月网格（约 300dp）切到时间轴（1008dp）时，下方列表会先被推下去
        // 再弹回来。这里让 Stack 只按「新内容」定高，旧内容叠在上面淡出。
        layoutBuilder: (Widget? current, List<Widget> previous) {
          return Stack(
            alignment: Alignment.topCenter,
            children: <Widget>[
              for (final Widget child in previous)
                Positioned(top: 0, left: 0, right: 0, child: child),
              if (current != null) current,
            ],
          );
        },
        transitionBuilder: (Widget child, Animation<double> animation) {
          if (context.reduceMotion) {
            // 减少动画：不位移，只保留最后的淡入帧（状态变化仍看得见）。
            return FadeTransition(opacity: animation, child: child);
          }
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.03, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey<String>(key),
          child: _buildViewBody(context),
        ),
      ),
    );
  }

  /// 当前页的锚点：月视图看月份，周 / 日视图看选中日。
  String _anchorStamp() {
    switch (_view) {
      case CalendarView.month:
        return '${_focusedMonth.year}-${_focusedMonth.month}';
      case CalendarView.week:
        return '${_selectedDate.year}-${_selectedDate.month}-${_selectedDate.day}-w';
      case CalendarView.day:
        return '${_selectedDate.year}-${_selectedDate.month}-${_selectedDate.day}';
    }
  }

  void _onSwipeNext() {
    switch (_view) {
      case CalendarView.month:
        _changeMonth(1);
      case CalendarView.week:
        _shiftDays(7);
      case CalendarView.day:
        _shiftDays(1);
    }
  }

  void _onSwipePrev() {
    switch (_view) {
      case CalendarView.month:
        _changeMonth(-1);
      case CalendarView.week:
        _shiftDays(-7);
      case CalendarView.day:
        _shiftDays(-1);
    }
  }

  Widget _buildViewBody(BuildContext context) {
    switch (_view) {
      case CalendarView.month:
        return MonthGrid(
          month: _focusedMonth,
          selectedDate: _selectedDate,
          today: now,
          events: _boardEvents,
          onSelect: _selectDate,
        );

      case CalendarView.week:
        return TimelineBoard(
          days: AppDateUtils.weekDays(_selectedDate),
          events: _boardEvents,
          selectedDay: _selectedDate,
          cancelToken: _dragEpoch,
          onSelectDay: (DateTime day) => setState(() => _selectedDate = day),
          onTapEvent: _onEventTap,
          onMoveEvent: _moveEvent,
        );

      case CalendarView.day:
        return TimelineBoard(
          days: <DateTime>[_selectedDate],
          events: _boardEvents,
          cancelToken: _dragEpoch,
          onTapEvent: _onEventTap,
          onMoveEvent: _moveEvent,
        );
    }
  }
}
