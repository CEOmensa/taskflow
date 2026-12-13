import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 统一输入框。
///
/// 基于 [TextFormField]，既可用于搜索框（只传 onChanged），
/// 也可用于表单占位页（配合 validator 做基本校验）。
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.suffix,
    this.onChanged,
    this.onTap,
    this.onSubmitted,
    this.validator,
    this.keyboardType,
    this.textInputAction,
    this.maxLines = 1,
    this.autofocus = false,
    this.readOnly = false,
    this.enabled = true,
    this.errorText,
    this.initialValue,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? hintText;
  final String? labelText;
  final IconData? prefixIcon;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;
  final ValueChanged<String>? onSubmitted;
  final String? Function(String?)? validator;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final int maxLines;
  final bool autofocus;
  final bool readOnly;
  final bool enabled;
  final String? errorText;
  final String? initialValue;

  bool get _validInputSources => controller == null || initialValue == null;

  @override
  Widget build(BuildContext context) {
    assert(
      _validInputSources,
      'AppTextField: controller 与 initialValue 不能同时传入',
    );
    final AppPalette palette = context.palette;
    final OutlineInputBorder border = OutlineInputBorder(
      borderRadius: AppRadius.inputBorder,
      borderSide: BorderSide(color: palette.divider, width: 1.2),
    );
    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      initialValue: initialValue,
      autofocus: autofocus,
      readOnly: readOnly,
      enabled: enabled,
      onChanged: onChanged,
      onTap: onTap,
      onFieldSubmitted: onSubmitted,
      validator: validator,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      maxLines: maxLines,
      style: AppTypography.body(context),
      decoration: InputDecoration(
        hintText: hintText,
        labelText: labelText,
        errorText: errorText,
        filled: true,
        fillColor: enabled ? palette.surface : palette.surfaceAlt,
        hintStyle: AppTypography.body(context)
            .copyWith(color: palette.textHint),
        labelStyle: AppTypography.caption(context),
        errorStyle: AppTypography.caption(context)
            .copyWith(color: palette.danger),
        prefixIcon: prefixIcon == null
            ? null
            : Icon(prefixIcon, size: AppSpacing.icon, color: palette.textHint),
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.l,
          vertical: 13,
        ),
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: palette.textPrimary, width: 1.5),
        ),
        errorBorder: border.copyWith(
          borderSide: BorderSide(color: palette.danger, width: 1.2),
        ),
        focusedErrorBorder: border.copyWith(
          borderSide: BorderSide(color: palette.danger, width: 1.5),
        ),
        disabledBorder: border,
      ),
    );
  }
}
