import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';

/// 通用卡片。
///
/// 依据《设计规范》第 6/17/18 节：
/// - 浅色：Surface 底 + Y4/Blur12/黑4% 柔和投影，建立 Z 轴深度，弱化边框。
/// - 深色：完全禁用阴影，靠 1px 边框 + 表面色阶区分层级。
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
    final Brightness brightness = Theme.of(context).brightness;
    final bool dark = brightness == Brightness.dark;
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: backgroundColor ?? palette.surface,
        borderRadius: AppRadius.cardBorder,
        // 浅色：柔投影（无描边）；深色：禁用阴影，改用 1px 描边勾勒边界。
        boxShadow: dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x400A0A0A),
                  offset: Offset(1, 2),
                  blurRadius: 0,
                ),
              ],
        border: Border.all(
          color:
              borderColor ?? (dark ? palette.divider : const Color(0xFF0A0A0A)),
          width: 1,
        ),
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
