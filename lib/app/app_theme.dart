import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design_system/colors.dart';
import '../design_system/radius.dart';
import '../design_system/spacing.dart';

/// 全局主题构建器。
///
/// 自定义色板通过 `ThemeData.extensions` 注入，组件统一用 `context.palette`
/// 取色；Material 3 默认组件（弹窗、日期选择器等）由 [ColorScheme] 兜底。
class AppTheme {
  const AppTheme._();

  static ThemeData build(AppPalette palette, Brightness brightness) {
    final bool isLight = brightness == Brightness.light;
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: AppColors.brand,
      brightness: brightness,
    ).copyWith(
      primary: palette.brand,
      onPrimary: palette.onBrand,
      surface: palette.surface,
      onSurface: palette.textPrimary,
      outline: palette.divider,
      error: palette.danger,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.background,
      extensions: <ThemeExtension<dynamic>>[palette],
      visualDensity: VisualDensity.adaptivePlatformDensity,
      dividerTheme: DividerThemeData(
        color: palette.divider,
        thickness: 1,
        space: 1,
      ),
      iconTheme: IconThemeData(
        color: palette.textSecondary,
        size: AppSpacing.icon,
      ),
      splashFactory: InkSparkle.splashFactory,
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isLight ? palette.textPrimary : palette.surfaceAlt,
        contentTextStyle: TextStyle(
          fontSize: 13.5,
          color: isLight ? palette.surface : palette.textPrimary,
        ),
        shape: RoundedRectangleBorder(borderRadius: AppRadius.buttonBorder),
      ),
    );
  }

  static ThemeData get light => build(AppPalette.light, Brightness.light);
  static ThemeData get dark => build(AppPalette.dark, Brightness.dark);

  /// 状态栏样式：跟随当前亮度，保证刘海屏 / 状态栏图标可读。
  static SystemUiOverlayStyle overlayStyle(Brightness brightness) {
    final bool isLight = brightness == Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
      statusBarBrightness: isLight ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          isLight ? Brightness.dark : Brightness.light,
    );
  }
}
