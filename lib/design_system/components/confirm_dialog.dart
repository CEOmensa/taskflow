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
    this.confirmLabel = '确定',
    this.cancelLabel = '取消',
    this.dangerous = false,
    this.icon,
  });

  final String title;
  final String? message;
  final String confirmLabel;
  final String cancelLabel;
  final bool dangerous;
  final IconData? icon;

  /// 便捷入口：`final ok = await ConfirmDialog.show(context, title: '删除任务');`
  static Future<bool?> show(
    BuildContext context, {
    required String title,
    String? message,
    String confirmLabel = '确定',
    String cancelLabel = '取消',
    bool dangerous = false,
    IconData? icon,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => ConfirmDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        dangerous: dangerous,
        icon: icon,
      ),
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
      content: message == null
          ? null
          : Text(
              message!,
              style: AppTypography.body(context).copyWith(
                fontSize: 13.5,
                color: palette.textSecondary,
              ),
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
