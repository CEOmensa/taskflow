import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design_system/colors.dart';
import '../design_system/radius.dart';
import '../design_system/spacing.dart';

/// 全局主题构建器。
///
/// 依据《TaskFlow UI/UX 设计规范 V1.0》：
/// - 第 4 节：颜色全部走 `ColorScheme`，页面用 `Theme.of(context).colorScheme` 语义化调用。
/// - 第 5 节：字体走 `TextTheme`。
/// - 第 6 节：阴影浅色 Y4/Blur12/黑4%，深色完全禁用。
/// - 第 15 节：Ripple 用 10% 透明度水波纹。
/// - 第 15 节：页面切换用 `FadeUpwardsPageTransitionsBuilder`。
/// - 第 18 节：深色禁用阴影，靠 1px 边框 + 表面色阶区分层级。
/// - 第 19 节：弹窗 300ms easeOutCubic 淡入轻微放大。
class AppTheme {
  const AppTheme._();

  /// 依据亮度与色板构建 ColorScheme（颜色精确取自规范第 4 节，非 fromSeed 近似）。
  static ColorScheme _scheme(Brightness brightness) {
    final bool light = brightness == Brightness.light;
    return ColorScheme(
      brightness: brightness,
      primary: light ? AppColors.primaryLight : AppColors.primaryDark,
      onPrimary: AppColors.onPrimary,
      primaryContainer:
          light ? AppColors.primaryContainerLight : AppColors.primaryContainerDark,
      onPrimaryContainer: light
          ? AppColors.onPrimaryContainerLight
          : AppColors.onPrimaryContainerDark,
      secondary:
          light ? AppColors.primaryLight : AppColors.primaryDark,
      onSecondary: AppColors.onPrimary,
      secondaryContainer:
          light ? AppColors.primaryContainerLight : AppColors.primaryContainerDark,
      onSecondaryContainer: light
          ? AppColors.onPrimaryContainerLight
          : AppColors.onPrimaryContainerDark,
      error: light ? AppColors.errorLight : AppColors.errorDark,
      onError: AppColors.onPrimary,
      surface: light ? AppColors.surfaceLight : AppColors.surfaceDark,
      onSurface: light ? AppColors.textPrimaryLight : AppColors.textPrimaryDark,
      surfaceContainerHighest:
          light ? AppColors.primaryContainerLight : AppColors.primaryContainerDark,
      onSurfaceVariant:
          light ? AppColors.textSecondaryLight : AppColors.textSecondaryDark,
      outline: light ? AppColors.dividerLight : AppColors.dividerDark,
      outlineVariant:
          light ? AppColors.dividerLight : AppColors.dividerDark,
    );
  }

  /// 依据亮度构建 TextTheme（字号/字重/行高精确取自规范第 5 节）。
  static TextTheme _textTheme(Brightness brightness) {
    final Color primary =
        brightness == Brightness.light ? AppColors.textPrimaryLight : AppColors.textPrimaryDark;
    final Color secondary = brightness == Brightness.light
        ? AppColors.textSecondaryLight
        : AppColors.textSecondaryDark;
    return TextTheme(
      displayLarge: TextStyle(
          fontSize: 32, fontWeight: FontWeight.w700, height: 1.2, color: primary),
      headlineMedium: TextStyle(
          fontSize: 24, fontWeight: FontWeight.w700, height: 1.3, color: primary),
      titleLarge: TextStyle(
          fontSize: 18, fontWeight: FontWeight.w600, height: 1.4, color: primary),
      titleMedium: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w500, height: 1.4, color: primary),
      bodyMedium: TextStyle(
          fontSize: 14, fontWeight: FontWeight.w400, height: 1.5, color: primary),
      bodySmall: TextStyle(
          fontSize: 12, fontWeight: FontWeight.w400, height: 1.2, color: secondary),
      labelSmall: TextStyle(
          fontSize: 12, fontWeight: FontWeight.w600, height: 1.2, color: secondary),
    );
  }

  /// 阴影：浅色 Y4/Blur12/黑4%；深色透明（禁用）。
  static List<BoxShadow> shadows(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return const <BoxShadow>[];
    }
    return const <BoxShadow>[
      BoxShadow(
        color: AppColors.shadowLight,
        blurRadius: 12,
        offset: Offset(0, 4),
      ),
    ];
  }

  static ThemeData build(Brightness brightness) {
    final bool light = brightness == Brightness.light;
    final ColorScheme scheme = _scheme(brightness);
    final Color background =
        light ? AppColors.backgroundLight : AppColors.backgroundDark;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      extensions: <ThemeExtension<dynamic>>[
        light ? AppPalette.light : AppPalette.dark,
      ],
      visualDensity: VisualDensity.adaptivePlatformDensity,

      // ---- 第 5 节：字体走 TextTheme ----
      textTheme: _textTheme(brightness),

      // ---- 分割线 ----
      dividerTheme: DividerThemeData(
        color: scheme.outline,
        thickness: 1,
        space: 1,
      ),

      // ---- 图标 ----
      iconTheme: IconThemeData(
        color: scheme.onSurfaceVariant,
        size: AppSpacing.icon,
      ),

      // ---- 第 15 节：10% 透明度 Ripple，禁用 Android 深色波纹 ----
      splashFactory: InkRipple.splashFactory,
      splashColor: scheme.primary.withValues(alpha: 0.10),
      highlightColor: scheme.primary.withValues(alpha: 0.05),

      // ---- 第 15 节：子页面从下往上轻微位移 + 渐变显示 ----
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.fuchsia: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        },
      ),

      // ---- 第 19 节：弹窗视觉 ----
      // 转场动效（300ms / easeOutCubic / 淡入 + 轻微放大）由
      // ConfirmDialog.show() 用 showGeneralDialog 实现，不在这里配置：
      // dialogTheme 无法单独控制转场曲线。
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.lgBorder),
      ),

      // ---- 底部操作面板 ----
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.sheetBorder,
        ),
      ),

      // ---- SnackBar ----
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: light ? AppColors.textPrimaryLight : scheme.surfaceContainerHighest,
        contentTextStyle: TextStyle(
          fontSize: 14,
          color: light ? AppColors.surfaceLight : scheme.onSurface,
        ),
        shape: RoundedRectangleBorder(borderRadius: AppRadius.mdBorder),
      ),
    );
  }

  static ThemeData get light => build(Brightness.light);
  static ThemeData get dark => build(Brightness.dark);

  /// 状态栏样式：跟随当前亮度，保证刘海屏 / 状态栏图标可读。
  static SystemUiOverlayStyle overlayStyle(Brightness brightness) {
    final bool light = brightness == Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
      statusBarBrightness: light ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness:
          light ? Brightness.dark : Brightness.light,
    );
  }
}
