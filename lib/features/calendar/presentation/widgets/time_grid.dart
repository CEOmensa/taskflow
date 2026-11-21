import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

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
/// ## 交互（V2.6 起：长按才拖）
///
/// - **点击** → 打开详情，时间不变；
/// - **直接上下/左右滑** → 什么都不做，手势交给外层（纵向滚动 / 横向换周换日）。
///   旧版用 `onPanUpdate` 直接拖，手指一碰块就被拿走，滚动页面时经常
///   「滚着滚着把一节课挪走了」——这正是要改掉的问题；
/// - **长按（约 500ms）** → 块轻微抖一下 + 触觉反馈，进入「拿起来」状态；
/// - **继续按住并移动** → 块跟手走，顶部实时显示吸附后的目标时间；
/// - **松手** → 回调 [onMoved]，由页面**先查冲突、再决定要不要写**；
///   没真移动就不提交。
///
/// 已完成的安排同样可拖：完成态与新时间是两回事，挪一下不会把「已完成」
/// 抹掉。唯一不允许拖的是**全天条**（没有可挪的时刻）与 **AI 建议**
/// （还没被用户认下，确认加入后才能调）。
///
/// 长按与拖动是**一套连续操作**：长按成立后不必松手重按，直接移动手指即可。
/// 这是 Flutter 长按识别器的原生行为（识别成功后同一个指针继续跟踪），
/// 不需要自己拼「长按 + 再按一次」。
///
/// 视觉上区分「AI 建议未确认」：虚线边框 + 半透明底。已确认的计划是实线。
class TimeBlock extends StatefulWidget {
  const TimeBlock({
    super.key,
    required this.event,
    required this.color,
    required this.onTap,
    this.onMoved,
    this.onDragActiveChanged,
    this.dense = false,
    this.draggable = true,
    this.cancelToken = 0,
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

  /// 进入 / 退出「拿起来」状态。
  ///
  /// 看板用它把正在拖的那一块排到 Stack 最上层：同一天里时间靠后的块
  /// 默认后画、会盖住靠前的块，拖动中这块被压住会让人以为它没跟上手指。
  final ValueChanged<bool>? onDragActiveChanged;

  /// 窄列模式（周视图 7 列）：只显示最必要的信息。
  final bool dense;

  /// 是否可拖动。
  ///
  /// 已完成的安排**照样能拖**（B6）：改时间与完成没完成是两条轴，
  /// 挪一下不撤销已经做完的结果。真正被排除的只有全天条与 AI 建议。
  final bool draggable;

  /// 拖动取消令牌：值一变就立刻复位（见 [_TimeBlockState.didUpdateWidget]）。
  final int cancelToken;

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

class _TimeBlockState extends State<TimeBlock>
    with SingleTickerProviderStateMixin {
  /// 长按成立后手指的纵向位移（相对长按点，往上是负）。
  ///
  /// 直接取 `offsetFromOrigin` 而不是累加 `delta`：长按点就是块的基准，
  /// 手指拖回原点时块必须精确回到原位，累加会有亚像素漂移。
  double _dragPx = 0;

  /// 长按已成立 = 块已经「被拿起来」，可以拖。
  ///
  /// 抖动播完**不**退回 false：那一刻用户手指还按着，退回去等于让他
  /// 重新长按一次，而需求要的是「长按和拖动是一套连续操作」。
  bool _armed = false;

  /// 轻微抖动：左右 -2.5 → +2.5 → -1.5 → 0，220ms 收完。
  ///
  /// 幅度刻意压到 2.5dp：时间块只有 26dp 高，晃 6dp 会像卡顿掉帧。
  /// 目的是「提示可以拖了」，不是「表演一个动画」。
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  late final Animation<double> _shakeDx = TweenSequence<double>(
    <TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 0, end: -2.5),
        weight: 1,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: -2.5, end: 2.5),
        weight: 2,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: 2.5, end: -1.5),
        weight: 2,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(begin: -1.5, end: 0),
        weight: 1,
      ),
    ],
  ).animate(_shake);

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TimeBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级要求取消（日历翻页 / 切视图 / 切后台 / 换到别的日子）：
    // 立刻回到原位，不提交。这是「中途被打断」的兜底，
    // PointerCancel 只在指针被系统收走时才会来，翻页不会。
    if (widget.cancelToken != oldWidget.cancelToken) {
      // 这里**不能**走 _reset()：它内部 setState，而 didUpdateWidget 正处在
      // 构建期，会抛「setState() called during build」。也不必 setState——
      // 紧接着就要跑 build()，直接改字段就能反映到画面上。
      // 通知外层「拖动结束」同样要推迟：那个回调本身是 setState。
      // 时间轴看板本来就会在同一个 token 上自己清 `_draggingId`，
      // 所以这里只把状态复位，不回调。
      _clearDragState();
    }
  }

  bool get _canDrag =>
      widget.draggable &&
      widget.onMoved != null &&
      !widget.event.isAllDay &&
      // AI 建议双重保险：就算调用方忘了关 draggable，这里也不放行。
      !widget.event.isAiSuggested;

  int get _startMinutes =>
      widget.event.startMinutes ?? TimelineMetrics.startMinutes;

  /// 松手会落到的开始时刻（已吸附到 15 分钟、已夹在时间轴内）。
  ///
  /// 这也是拖动中显示给用户的那个时间——**显示的和提交的必须是同一个值**，
  /// 否则用户看到「9:20」松手却变成「9:15」，会觉得应用在乱改。
  int get _targetStart {
    final double top = TimelineMetrics.offsetOf(_startMinutes) + _dragPx;
    final int snapped = TimelineMetrics.minutesAt(top);
    // 边界一：块的最晚起点要留出自身时长，且结束必须**早于** 24:00。
    // 差这 1 分钟不是保守：`ClockLabel.of(1440)` 会回绕成 00:00，
    // 于是 endLabel 变成 "00:00"，`durationMinutes` 又按「结束早于开始」
    // 退回 30 分钟——块的高度和位置会一起乱掉。
    // 边界二：`max` 兜住「时长本身比时间轴还长」的异常数据——直接
    // clamp(360, 负数) 会抛「upper bound < lower bound」，整页崩掉。
    final int maxStart = math.max(
      TimelineMetrics.startMinutes,
      TimelineMetrics.endMinutes - 1 - widget.event.durationMinutes,
    );
    return snapped.clamp(TimelineMetrics.startMinutes, maxStart);
  }

  /// 长按成立：进入可拖状态，给触觉与抖动。
  void _arm() {
    if (!_canDrag || _armed) {
      return;
    }
    setState(() {
      _armed = true;
      _dragPx = 0;
    });
    widget.onDragActiveChanged?.call(true);
    // 触觉是由系统「触感反馈 / 振动」开关决定要不要真的振的，
    // 这里只表达意图；不做「先查设置再决定」的判断，那样反而会在
    // 关掉触感的机器上悄悄少一层反馈。
    HapticFeedback.mediumImpact();
    if (!context.reduceMotion) {
      _shake.forward(from: 0);
    }
  }

  void _drag(LongPressMoveUpdateDetails details) {
    if (!_armed) {
      return;
    }
    setState(() => _dragPx = details.offsetFromOrigin.dy);
  }

  /// 松手：先算目标，再复位，再提交。
  ///
  /// 顺序不能反：复位会把 `_dragPx` 清零，清了就再也算不出目标时刻。
  void _drop() {
    if (!_armed) {
      return;
    }
    final int target = _targetStart;
    final int origin = _startMinutes;
    _reset();
    // 没真移动（原地松手、或位移不够一个吸附刻度）就不提交。
    // 不靠「位移像素是否为 0」判断：拖了 3dp 也可能是用户抖了一下手。
    if (target != origin) {
      widget.onMoved!(target);
    }
  }

  /// 中断 / 取消：回原位，数据不动。
  void _abort() {
    if (!_armed) {
      return;
    }
    _reset();
  }

  /// 只改状态，不触发重建、不回调外层。
  ///
  /// 供 [didUpdateWidget] 使用：那时这一帧正在构建，改字段就够了。
  void _clearDragState() {
    // 抖动播到一半被松手时，控制器会停在半途的偏移上，块就歪着不动了。
    _shake.reset();
    _armed = false;
    _dragPx = 0;
  }

  void _reset() {
    _clearDragState();
    setState(() {});
    widget.onDragActiveChanged?.call(false);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final CalendarEvent event = widget.event;
    final bool suggested = event.isAiSuggested;
    final bool done = event.isCompleted;

    // 已完成的用「弱化」表达：底色变浅、文字次级。不用删除线——
    // 时间块本来就小，删除线会把字压得看不清。
    //
    // 拿起来（_armed）时底色变实、边框变粗变浓：块要跟手指走过网格线，
    // 半透明的块叠在线上会糊成一团，用户看不清它到底落在哪一格。
    // 这也正是「减少动画」下唯一还留着的可拖动提示——抖动被关掉时，
    // 底色、边框、缩放三样都还在。
    final Color background = done
        ? palette.surfaceMuted
        : widget.color.withValues(
            alpha: suggested ? 0.10 : (_armed ? 0.26 : 0.14),
          );
    final Color border = done
        ? palette.divider
        : widget.color.withValues(alpha: _armed ? 0.95 : 0.55);

    // 窄列里「起止时间」只在块高够、且调用方认为放得下时显示。
    // 拖动中是例外：目标时间是这一刻最该读到的信息，宁可挤掉标题。
    final double blockHeight = TimelineMetrics.heightOf(event);
    final bool showCompactTime = widget.dense &&
        ((widget.compactTimeLabel != null &&
                blockHeight >= TimelineMetrics.denseTimeMinHeight) ||
            _armed);
    // 一行标题约 11.4dp：块高不够两行就只给一行，别让第二行被裁成半个字。
    // 即使显示时刻，标题也保留两行——把「英语四级词汇」压成「英…」
    // 换一行 8:00，信息量是倒退的。
    // 拖动中标题只留一行：多出来的空间给目标时间。
    final int titleLines =
        _armed ? 1 : (widget.dense ? (blockHeight >= 34 ? 2 : 1) : 3);

    // 拖动中标题让位给时间：块可能只有 26dp 高，两行必然裁掉一行，
    // 那就裁标题——用户正在拖这一块，他清楚它是哪件事，不知道的是「会落到几点」。
    final bool showTitle = !_armed || blockHeight >= 34;

    final Widget titleLine = Text(
      event.title,
      maxLines: titleLines,
      overflow: TextOverflow.ellipsis,
      style: AppTypography.caption(context).copyWith(
        fontSize: widget.dense ? 9.5 : 11.5,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: done ? palette.textSecondary : palette.textPrimary,
      ),
    );

    // 时间行文案：拖动中换成**吸附后的目标时间**——显示的和松手提交的
    // 必须是同一个值，否则用户看到「9:20」却落到「9:15」，会觉得应用在乱改。
    final String? timeText = widget.dense
        ? (showCompactTime
            ? (_armed ? _compactLabel : (widget.compactTimeLabel ?? ''))
            : null)
        : _timeLabel;

    final Widget? timeLine = timeText == null
        ? null
        : Text(
            timeText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption(context).copyWith(
              fontSize: widget.dense ? 8 : 9.5,
              height: 1.15,
              // 用 textPrimary 而不是品牌色：块底色是类型色的半透明，
              // 品牌蓝压在上面时深色主题下对比度不够，读不清。
              fontWeight: _armed ? FontWeight.w700 : FontWeight.w400,
              color: _armed ? palette.textPrimary : palette.textSecondary,
            ),
          );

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
          width: _armed ? 1.6 : 1,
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
                    if (_armed && timeLine != null) ...<Widget>[
                      timeLine,
                      if (showTitle) ...<Widget>[
                        SizedBox(height: widget.dense ? 1 : 2),
                        titleLine,
                      ],
                    ] else ...<Widget>[
                      if (showTitle) titleLine,
                      if (timeLine != null) ...<Widget>[
                        SizedBox(height: widget.dense ? 1 : 2),
                        timeLine,
                      ],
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
        child: AnimatedBuilder(
          animation: _shakeDx,
          builder: (BuildContext context, Widget? child) {
            // 抖动只做平移。缩放交给下面的 AnimatedScale 单独做——
            // 两个 Transform 叠在一起写，抖起来会像「忽大忽小」。
            return Transform.translate(
              offset: Offset(_shakeDx.value, 0),
              child: child,
            );
          },
          child: AnimatedScale(
            // 拿起来时放大 3%：这是「减少动画」下仍然保留的可拖动提示，
            // 所以即使 ReduceMotion 也不去掉它，只是把过渡时长设为 0。
            scale: _armed ? 1.03 : 1.0,
            duration: context.reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            child: Listener(
              // 系统中断（来电、手势被系统收走、页面被切走）时不会走
              // onLongPressEnd，只能用 PointerCancel 兜住。不复位的话块会
              // 「歪在半空」，与手指实际位置对不上，看着像卡住了。
              // 正常松手走的是 PointerUp，不会和这里重复触发。
              onPointerCancel: (PointerCancelEvent _) => _abort(),
              child: GestureDetector(
                onTap: widget.onTap,
                // 只有真的能拖时才挂长按识别器。
                // 挂上了即使 `_arm()` 里 return，长按也会赢下手势竞技场，
                // 用户在已完成 / 全天块上按住想滚动页面就滚不动了。
                onLongPressStart:
                    _canDrag ? (LongPressStartDetails _) => _arm() : null,
                onLongPressMoveUpdate: _canDrag ? _drag : null,
                onLongPressEnd:
                    _canDrag ? (LongPressEndDetails _) => _drop() : null,
                onLongPressCancel: _canDrag ? _abort : null,
                child: AnimatedContainer(
                  // 拿起来之后 0ms：块要立刻跟手，不能有 160ms 的缓动拖尾。
                  duration: Duration(milliseconds: _armed ? 0 : 160),
                  // 抬高并加阴影，让用户知道「这个东西正在被我拿着」。
                  margin: EdgeInsets.symmetric(
                    horizontal: widget.dense ? 1 : AppSpacing.xs,
                    vertical: 1,
                  ),
                  decoration: _armed
                      ? BoxDecoration(
                          borderRadius:
                              BorderRadius.circular(AppRadius.tagRadius),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: palette.shadow.withValues(alpha: 0.26),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        )
                      : null,
                  child: decorated,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 块上显示的时间文案。
  ///
  /// 拖动中返回**目标时间**而不是原时间：块已经移到别处了，
  /// 还写着原来的时刻，用户无法判断松手会落在几点。
  String get _timeLabel {
    final CalendarEvent e = widget.event;
    if (e.isAllDay) {
      return '全天';
    }
    if (_armed) {
      return _rangeText(e, ClockLabel.of(_targetStart));
    }
    if (e.endLabel.isEmpty) {
      return e.startLabel;
    }
    return e.timeRange;
  }

  /// 窄列（周视图）用的紧凑写法：「9:15-10:45」，去掉前导零与两侧空格。
  String get _compactLabel => _rangeText(
        widget.event,
        _compact(ClockLabel.of(_targetStart)),
      );

  /// 单点事件（只有开始时刻、没有结束时刻）**不补一个结束时间**。
  ///
  /// 「23:59 交作业」本来就没有时长，拖动时给它编一个 30 分钟的结束时间，
  /// 用户会以为这块被拉长了——需求要求「拖动前后保持事项自身的时长」，
  /// 对单点事件而言，保持的意思就是「还是一个点」。
  String _rangeText(CalendarEvent e, String startText) {
    if (e.endLabel.isEmpty) {
      return startText;
    }
    final String endText = ClockLabel.of(_targetStart + e.durationMinutes);
    return '$startText - ${widget.dense ? _compact(endText) : endText}';
  }

  static String _compact(String hhmm) =>
      hhmm.length == 5 && hhmm.startsWith('0') ? hhmm.substring(1) : hhmm;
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
