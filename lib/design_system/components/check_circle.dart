import 'package:flutter/material.dart';

import '../colors.dart';

/// 空心圆环复选框（清单 / 概览共用）。
///
/// 视觉 24dp，选中时 200ms `easeOutBack` 缩放弹跳；系统开启「减少动画」时
/// 跳过动画，状态本身仍然立即生效。
///
/// 触控区不在这里：由调用方用 48×48 的盒子包住（WCAG 2.5.5）。
/// 从 `TaskCard` 里抽出来的原因是 B4 起清单改用 `ArrangementCard`，
/// 两条卡片必须是同一个圆环——同一个动作在两处长得不一样，用户会以为
/// 那是两件不同的事。
class CheckCircle extends StatefulWidget {
  const CheckCircle({
    super.key,
    required this.checked,
    required this.color,
    required this.checkColor,
    required this.borderColor,
  });

  final bool checked;

  /// 选中时的实心底色。
  final Color color;

  /// 勾的颜色。
  final Color checkColor;

  /// 未选中时的描边色。
  final Color borderColor;

  @override
  State<CheckCircle> createState() => _CheckCircleState();
}

class _CheckCircleState extends State<CheckCircle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    lowerBound: 0.85,
    upperBound: 1.0,
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant CheckCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.checked != oldWidget.checked && widget.checked) {
      if (!context.reduceMotion) {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 24,
      height: 24,
      child: ScaleTransition(
        scale: CurvedAnimation(
          parent: _controller,
          curve: Curves.easeOutBack,
        ),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.checked ? widget.color : Colors.transparent,
            border: Border.all(
              color: widget.checked ? widget.color : widget.borderColor,
              width: 1.6,
            ),
          ),
          child: widget.checked
              ? Icon(Icons.check_rounded, size: 16, color: widget.checkColor)
              : null,
        ),
      ),
    );
  }
}
