import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_buttons.dart';

/// 统一操作确认弹窗。删除等破坏性操作必须走这里，返回 bool 表示是否确认。
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.footnote,
    this.confirmLabel = '确定',
    this.cancelLabel = '取消',
    this.dangerous = false,
    this.icon,
  });

  final String title;
  final String? message;

  /// 说明下方的一行弱化小字，用来说明副作用范围（例如「演示数据不会写入
  /// 真实数据库」）。与 [message] 分开是为了不让它污染主说明的措辞——
  /// 主说明只讲这次操作做什么，附带条件放在更弱的一层。
  final String? footnote;

  final String confirmLabel;
  final String cancelLabel;
  final bool dangerous;
  final IconData? icon;

  /// 便捷入口：`final ok = await ConfirmDialog.show(context, title: '删除任务');`
  ///
  /// 弹窗动效按规范第 19 节实现：**300ms、easeOutCubic、淡入 + 轻微放大**。
  /// 这里用 [showGeneralDialog] 自带动效，因为 `showDialog` 只读取
  /// `dialogTheme`，无法单独控制转场曲线；之前的注释写着动效、实际只配了
  /// 颜色与形状，属于「注释先行、实现缺席」，现在补上。
  ///
  /// 系统开启「减少动画」时退化为无转场，只保留淡入的最后一帧。
  static Future<bool?> show(
    BuildContext context, {
    required String title,
    String? message,
    String? footnote,
    String confirmLabel = '确定',
    String cancelLabel = '取消',
    bool dangerous = false,
    IconData? icon,
  }) {
    final bool reduceMotion = context.reduceMotion;
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel:
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 300),
      pageBuilder: (BuildContext dialogContext, Animation<double> animation,
          Animation<double> secondaryAnimation) {
        return ConfirmDialog(
          title: title,
          message: message,
          footnote: footnote,
          confirmLabel: confirmLabel,
          cancelLabel: cancelLabel,
          dangerous: dangerous,
          icon: icon,
        );
      },
      transitionBuilder: (BuildContext dialogContext,
          Animation<double> animation, Animation<double> secondaryAnimation,
          Widget child) {
        if (reduceMotion) {
          return child;
        }
        final CurvedAnimation curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AlertDialog(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card + 4),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.xl,
        AppSpacing.xl,
        AppSpacing.s,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      actionsPadding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        AppSpacing.l,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      title: Row(
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(
              icon,
              size: AppSpacing.iconLarge,
              color: dangerous ? palette.danger : palette.brand,
            ),
            const SizedBox(width: AppSpacing.s),
          ],
          Expanded(
            child: Text(title, style: AppTypography.sectionTitle(context)),
          ),
        ],
      ),
      content: (message == null && footnote == null)
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (message != null)
                  Text(
                    message!,
                    style: AppTypography.body(context).copyWith(
                      fontSize: 13.5,
                      color: palette.textSecondary,
                    ),
                  ),
                if (footnote != null) ...<Widget>[
                  if (message != null) const SizedBox(height: AppSpacing.s),
                  Text(
                    footnote!,
                    style: AppTypography.caption(context),
                  ),
                ],
              ],
            ),
      actions: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: SecondaryButton(
                label: cancelLabel,
                height: AppSpacing.smallButtonHeight + 4,
                onPressed: () => Navigator.of(context).pop(false),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: PrimaryButton(
                label: confirmLabel,
                height: AppSpacing.smallButtonHeight + 4,
                dangerous: dangerous,
                onPressed: () => Navigator.of(context).pop(true),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
