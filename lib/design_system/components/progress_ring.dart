import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../colors.dart';
import '../typography.dart';

/// 环形进度（Progress Ring）。
///
/// 策划案 2.1-B-2：今日任务进度用环形组件展示完成比例，数字必须由同一份
/// 演示数据算出来。这里只负责「画一个比例」，不关心比例从哪来。
///
/// 细节：
/// - 轨道用 `divider` 色，进度弧用品牌色，圆头收尾；
/// - 比例变化走 500ms easeOutCubic 插值，勾完一条任务时环是「长过去」的，
///   而不是直接跳到新值；
/// - 系统开启「减少动画」时直接给终态；
/// - 中间内容由调用方塞进来（本项目放大号百分比 + 小字说明）。
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    this.size = 118,
    this.strokeWidth = 10,
    this.color,
    this.trackColor,
    this.center,
    this.semanticLabel,
  });

  /// 0.0 – 1.0。
  final double value;
  final double size;
  final double strokeWidth;
  final Color? color;
  final Color? trackColor;
  final Widget? center;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final double target = value.isNaN ? 0 : value.clamp(0.0, 1.0);
    final Color arcColor = color ?? palette.brand;
    final Color track = trackColor ?? palette.divider;

    final Widget ring = Semantics(
      label: semanticLabel,
      // 进度环对读屏用户来说是一个数值，不是图形。
      value: '${(target * 100).round()}%',
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: target),
        duration: context.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        builder: (BuildContext context, double animated, Widget? child) {
          return SizedBox(
            width: size,
            height: size,
            child: CustomPaint(
              painter: _RingPainter(
                value: animated,
                strokeWidth: strokeWidth,
                color: arcColor,
                trackColor: track,
              ),
              child: Center(child: child),
            ),
          );
        },
        child: center,
      ),
    );

    return ring;
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.value,
    required this.strokeWidth,
    required this.color,
    required this.trackColor,
  });

  final double value;
  final double strokeWidth;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final double radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final Offset center = Offset(size.width / 2, size.height / 2);
    final Rect rect = Rect.fromCircle(center: center, radius: radius);

    final Paint trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = trackColor;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    if (value <= 0) {
      return;
    }
    final Paint arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;
    // -90° 起画：12 点方向起步更符合「进度从零开始长」的直觉。
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor;
  }
}

/// 环形进度 + 百分比 + 一行说明的组合。
///
/// 概览页与 AI 数据分析卡片共用，避免两处各画一套导致字号/间距不一致。
class ProgressRingSummary extends StatelessWidget {
  const ProgressRingSummary({
    super.key,
    required this.value,
    required this.caption,
    this.size = 118,
    this.color,
  });

  final double value;
  final String caption;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return ProgressRing(
      value: value,
      size: size,
      color: color,
      semanticLabel: '完成进度',
      center: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '${(value.clamp(0.0, 1.0) * 100).round()}%',
            style: AppTypography.display(context).copyWith(fontSize: 26, height: 1.1),
          ),
          const SizedBox(height: 2),
          Text(caption, style: AppTypography.caption(context), textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
