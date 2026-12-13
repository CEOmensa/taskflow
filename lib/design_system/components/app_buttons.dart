import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 主按钮：品牌色实心，用于页面主要动作。
///
/// 对比度：底色取 [AppPalette.brandFill]（#2563EB）而非 `brand`
/// （深色主题是 #3B82F6，白字只有 3.68:1），`#2563EB` 上白字是 5.17:1；
/// 危险态取 [AppPalette.dangerFill]，白字 4.83:1。
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
    this.height = AppSpacing.buttonHeight,
    this.dangerous = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;
  final double height;
  final bool dangerous;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: expand ? double.infinity : null,
      height: height,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: dangerous
              ? palette.dangerFill
              : (dark ? Colors.white : const Color(0xFF0A0A0A)),
          foregroundColor: dangerous || !dark ? Colors.white : Colors.black,
          disabledBackgroundColor: palette.surfaceAlt,
          disabledForegroundColor: palette.textHint,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonBorder),
          textStyle: AppTypography.bodyStrong(context).copyWith(fontSize: 16),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: AppSpacing.iconSmall + 2),
              const SizedBox(width: AppSpacing.s),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 次按钮：Primary Container 底 + Primary 文字（规范第 14 节），
/// 用于取消、次要操作。
///
/// 前景改用 [AppPalette.brandInk] / [AppPalette.onDangerSoft]，
/// 因为浅色 `brandSoft`(#DBEAFE) 上的 `brand`(#2563EB) 只有 4.3:1，
/// 深色 `brandSoft`(#1E3A8A) 上的 `brand`(#3B82F6) 更是只有 2.4:1。
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
    this.height = AppSpacing.buttonHeight,
    this.dangerous = false,
    this.foregroundColor,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expand;
  final double height;
  final bool dangerous;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: expand ? double.infinity : null,
      height: height,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: dangerous
              ? palette.dangerSoft
              : (dark ? const Color(0xFF191919) : Colors.white),
          foregroundColor: dangerous
              ? palette.onDangerSoft
              : (foregroundColor ??
                    (dark ? Colors.white : const Color(0xFF0A0A0A))),
          disabledBackgroundColor: palette.surfaceAlt,
          disabledForegroundColor: palette.textHint,
          elevation: 0,
          side: BorderSide(
            color: dangerous
                ? palette.onDangerSoft
                : (dark ? Colors.white70 : const Color(0xFF0A0A0A)),
            width: 1.5,
          ),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
          shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonBorder),
          textStyle: AppTypography.bodyStrong(context).copyWith(fontSize: 16),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: AppSpacing.iconSmall + 2),
              const SizedBox(width: AppSpacing.s),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
