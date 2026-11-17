import 'package:flutter/material.dart';

/// 滑动触发操作的卡片容器：左滑「删除」需二次确认，右滑「转为任务」交给外部。
///
/// **为什么不用 [Dismissible]**
///
/// `Dismissible` 的执行顺序是「先滑到底 → 再问 `confirmDismiss`」：卡片滑出屏幕
/// 之后才弹确认框，用户看到的是半条红色背景、内容已经看不见了。取消后它再从
/// 屏幕外滑回来——观感像「删掉了又冒出来」，正是误删焦虑的来源。
///
/// 这里改成**滑到触发位就停住**（[triggerOffset]）：确认框盖上去时卡片仍在
/// 原位可见，取消则原路滑回，不会产生「已经没了」的错觉；确认后才继续滑出并
/// 通知外部移除。
///
/// **左右两侧共用同一条状态机**（第九轮统一）：拖拽跟手 → 松手吸附到触发位 →
/// 等外部确认（弹窗 / 面板）→ 确认则继续动作、取消则回弹归位。两侧只在
/// 「确认之后做什么」上不同：左滑滑出屏幕后移除，右滑归位并交给外部更新状态。
/// 因此跟手程度、触发距离、速度阈值、缓动曲线、回弹时长天然一致。
///
/// 收集箱（消息）与任务列表（任务）共用这一份实现，两者的删除确认行为因此
/// 也天然一致；差异只在文案与背景图标，由调用方传入。
class SwipeConfirmCard extends StatefulWidget {
  const SwipeConfirmCard({
    super.key,
    required this.child,
    required this.endBackground,
    this.startBackground,
    this.onConfirmEnd,
    this.onStartAction,
    this.onDismissed,
    this.triggerOffset = 88,
  });

  final Widget child;

  /// 左滑时露出的底层（删除）。
  final Widget endBackground;

  /// 右滑时露出的底层（转为任务）。为 null 时禁用右滑。
  final Widget? startBackground;

  /// 左滑越过触发位并松手时调用；返回 true 才真正删除。
  /// 为 null 时禁用左滑。
  final Future<bool> Function()? onConfirmEnd;

  /// 右滑越过触发位并松手时调用。
  ///
  /// **异步**：调用方通常在这里弹面板（「转为任务」确认界面），卡片会停在触发位
  /// 等待它返回——面板没关之前卡片不会提前消失或归位。返回后卡片自行平滑回弹；
  /// 调用方在此期间改了数据源，卡片上的内容也会随之更新。
  final Future<void> Function()? onStartAction;

  /// 确认删除、滑出动画播完后调用，由外部把这一项从列表里移除。
  final VoidCallback? onDismissed;

  /// 触发位：滑过这个距离松手即视为"想执行操作"，松手后先吸附到这里等确认。
  final double triggerOffset;

  @override
  State<SwipeConfirmCard> createState() => _SwipeConfirmCardState();
}

class _SwipeConfirmCardState extends State<SwipeConfirmCard>
    with SingleTickerProviderStateMixin {
  /// 当前水平位移，负值=左滑。拖拽时直接改它，松手后由 [_anim] 驱动。
  double _offset = 0;

  /// 布局宽度，拖拽中用来限制最大位移。
  double _width = 0;

  /// 判定为"快速滑动"的速度阈值（px/s）。够不到触发位但甩得够快也算数，
  /// 否则用户会为了滑够 88dp 反复试。
  static const double _flingVelocity = 600;

  static const Duration _settleDuration = Duration(milliseconds: 220);
  static const Duration _dismissDuration = Duration(milliseconds: 180);

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: _settleDuration,
  );

  /// 当前正在播放的补间；拖拽打断后置空，避免残留帧覆盖手指位置。
  Animation<double>? _running;

  /// 手势代次。确认弹窗是异步的，用户在等待期间理论上可能再次拖拽；
  /// 每次新拖拽或新的松手处理都递增它，旧链上的 await 回来后发现自己过期
  /// 就直接退出，不会把卡片从新的位置拉走。
  int _gesture = 0;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      final Animation<double>? running = _running;
      if (running == null) {
        return;
      }
      setState(() => _offset = running.value);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  bool get _canSwipeLeft => widget.onConfirmEnd != null;
  bool get _canSwipeRight =>
      widget.startBackground != null && widget.onStartAction != null;

  /// 动画到 [target]；被新的拖拽打断时静默结束，由拖拽接管。
  Future<void> _runTo(double target, {Duration? duration}) async {
    _running = Tween<double>(begin: _offset, end: target)
        .chain(CurveTween(curve: Curves.easeOutCubic))
        .animate(_anim);
    _anim.duration = duration ?? _settleDuration;
    try {
      await _anim.forward(from: 0).orCancel;
    } on TickerCanceled {
      // 用户又按住卡片开始拖了：当前位置已经交给 _offset，无需善后。
    }
  }

  void _onDragStart(DragStartDetails details) {
    _gesture++;
    _anim.stop();
    _running = null;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final double next = _offset + details.delta.dx;
    // 方向没开放就卡在 0，不要让卡片"能滑动但滑了也没用"。
    final double lower = _canSwipeLeft ? -_width * 0.7 : 0;
    final double upper = _canSwipeRight ? _width * 0.7 : 0;
    setState(() => _offset = next.clamp(lower, upper));
  }

  Future<void> _onDragEnd(DragEndDetails details) async {
    final int gesture = ++_gesture;
    final double velocity = details.velocity.pixelsPerSecond.dx;

    final bool leftIntent = _offset < 0 &&
        _canSwipeLeft &&
        (_offset.abs() >= widget.triggerOffset ||
            (velocity <= -_flingVelocity));
    final bool rightIntent = _offset > 0 &&
        _canSwipeRight &&
        (_offset.abs() >= widget.triggerOffset ||
            velocity >= _flingVelocity);

    if (leftIntent) {
      // 先吸附到触发位，让"准备删除"这个状态看得见、也能被取消。
      await _runTo(-widget.triggerOffset);
      if (!mounted || gesture != _gesture) {
        return;
      }
      final bool confirmed = await widget.onConfirmEnd!();
      if (!mounted || gesture != _gesture) {
        return;
      }
      if (!confirmed) {
        await _runTo(0);
        return;
      }
      await _runTo(-_width, duration: _dismissDuration);
      if (!mounted || gesture != _gesture) {
        return;
      }
      widget.onDismissed?.call();
      return;
    }

    if (rightIntent) {
      // 与左滑完全对称：先吸附到触发位停住，让面板弹起时卡片还在原地可见，
      // 面板关掉（取消 / 返回键 / 点外部）之后再按同样的曲线滑回原位。
      await _runTo(widget.triggerOffset);
      if (!mounted || gesture != _gesture) {
        return;
      }
      try {
        await widget.onStartAction!();
      } finally {
        // 回调抛异常也要把卡片送回去，否则会永久停在触发位露出半截底色。
        if (mounted && gesture == _gesture) {
          await _runTo(0);
        }
      }
      return;
    }

    // 没过阈值：回弹。
    await _runTo(0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _width = constraints.maxWidth;
        final double dx = _offset;

        return Stack(
          children: <Widget>[
            if (dx > 0 && widget.startBackground != null)
              Positioned.fill(child: widget.startBackground!),
            if (dx < 0) Positioned.fill(child: widget.endBackground),
            Transform.translate(
              offset: Offset(dx, 0),
              child: GestureDetector(
                // 只接水平拖拽：竖直方向留给 ListView 滚动，
                // 手势竞技场会按实际移动方向选一个，不需要手动判断。
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                child: widget.child,
              ),
            ),
          ],
        );
      },
    );
  }
}
