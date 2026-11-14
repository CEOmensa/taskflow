import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';

/// 通用卡片。
///
/// 视觉约定：纯色 surface 背景 + 1px 极淡描边 + 统一圆角，**不使用复杂阴影**，
/// 靠留白和层级区分信息，符合「简洁但不简陋」的设计方向。
/// 组件只负责容器与点击回调，不承载任何业务逻辑。
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding,
    this.margin,
    this.backgroundColor,
    this.borderColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: backgroundColor ?? palette.surface,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: borderColor ?? palette.divider, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: AppRadius.cardBorder,
          child: Padding(
            padding: padding ?? const EdgeInsets.all(AppSpacing.cardPadding),
            child: child,
          ),
        ),
      ),
    );
  }
}
