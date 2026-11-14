import 'package:flutter/material.dart';

/// TaskFlow 原始色值表。
///
/// 设计方向：现代简约 + 高级效率工具 + 轻量科技感。
/// 品牌主色为深蓝紫，避免大面积渐变、发光与玻璃拟态。
/// 注意：页面与组件 **不直接引用** 这里的值，一律通过 [AppPalette] 取色，
/// 这样浅色 / 深色主题可以统一切换。
class AppColors {
  const AppColors._();

  // ---- 品牌 ----
  static const Color brand = Color(0xFF3D3A8C);
  static const Color brandDeep = Color(0xFF2A2765);
  static const Color brandAccent = Color(0xFF6C63FF);
  static const Color brandLight = Color(0xFF8C87FF);
  static const Color brandSoftLight = Color(0xFFEFEEFA);
  static const Color brandSoftDark = Color(0xFF2C2950);
  static const Color onBrand = Color(0xFFFFFFFF);

  // ---- 浅色基底 ----
  static const Color backgroundLight = Color(0xFFF5F6FA);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceAltLight = Color(0xFFF0F1F7);
  static const Color surfaceMutedLight = Color(0xFFFAFBFD);
  static const Color dividerLight = Color(0xFFE6E8F0);
  static const Color textPrimaryLight = Color(0xFF1A1C27);
  static const Color textSecondaryLight = Color(0xFF666B7C);
  static const Color textHintLight = Color(0xFF9AA0B0);

  // ---- 深色基底 ----
  static const Color backgroundDark = Color(0xFF12141C);
  static const Color surfaceDark = Color(0xFF1C1F2A);
  static const Color surfaceAltDark = Color(0xFF242836);
  static const Color surfaceMutedDark = Color(0xFF181B25);
  static const Color dividerDark = Color(0xFF303544);
  static const Color textPrimaryDark = Color(0xFFF2F3F8);
  static const Color textSecondaryDark = Color(0xFFA5AABE);
  static const Color textHintDark = Color(0xFF71788E);

  // ---- 语义状态色 ----
  static const Color success = Color(0xFF17A673);
  static const Color successSoft = Color(0xFFE6F6EF);
  static const Color successSoftDark = Color(0xFF18382C);
  static const Color warning = Color(0xFFF59E0B);
  static const Color warningSoft = Color(0xFFFEF3E2);
  static const Color warningSoftDark = Color(0xFF3A2E17);
  static const Color danger = Color(0xFFE5484D);
  static const Color dangerSoft = Color(0xFFFDECEC);
  static const Color dangerSoftDark = Color(0xFF3B2226);
  static const Color info = Color(0xFF2F6FED);
  static const Color infoSoft = Color(0xFFE9F0FE);
  static const Color infoSoftDark = Color(0xFF1D2A44);
  static const Color exam = Color(0xFF8B5CF6);
  static const Color examSoft = Color(0xFFF1ECFE);
  static const Color examSoftDark = Color(0xFF2C2447);

  // ---- 阴影 ----
  static const Color shadowLight = Color(0x141A2A4A);
  static const Color shadowDark = Color(0x33000000);
}

/// 主题色板：注入 `ThemeData.extensions` 的全局设计令牌。
///
/// 组件统一通过 [AppPaletteContext.palette] 读取，保证修改一处即可全 App 生效。
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brand,
    required this.brandDeep,
    required this.brandAccent,
    required this.brandSoft,
    required this.onBrand,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceMuted,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textHint,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.info,
    required this.infoSoft,
    required this.exam,
    required this.examSoft,
    required this.shadow,
  });

  final Color brand;
  final Color brandDeep;
  final Color brandAccent;
  final Color brandSoft;
  final Color onBrand;
  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color surfaceMuted;
  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color textHint;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color info;
  final Color infoSoft;
  final Color exam;
  final Color examSoft;
  final Color shadow;

  static const AppPalette light = AppPalette(
    brand: AppColors.brand,
    brandDeep: AppColors.brandDeep,
    brandAccent: AppColors.brandAccent,
    brandSoft: AppColors.brandSoftLight,
    onBrand: AppColors.onBrand,
    background: AppColors.backgroundLight,
    surface: AppColors.surfaceLight,
    surfaceAlt: AppColors.surfaceAltLight,
    surfaceMuted: AppColors.surfaceMutedLight,
    divider: AppColors.dividerLight,
    textPrimary: AppColors.textPrimaryLight,
    textSecondary: AppColors.textSecondaryLight,
    textHint: AppColors.textHintLight,
    success: AppColors.success,
    successSoft: AppColors.successSoft,
    warning: AppColors.warning,
    warningSoft: AppColors.warningSoft,
    danger: AppColors.danger,
    dangerSoft: AppColors.dangerSoft,
    info: AppColors.info,
    infoSoft: AppColors.infoSoft,
    exam: AppColors.exam,
    examSoft: AppColors.examSoft,
    shadow: AppColors.shadowLight,
  );

  static const AppPalette dark = AppPalette(
    brand: AppColors.brandLight,
    brandDeep: AppColors.brandLight,
    brandAccent: AppColors.brandLight,
    brandSoft: AppColors.brandSoftDark,
    onBrand: AppColors.backgroundDark,
    background: AppColors.backgroundDark,
    surface: AppColors.surfaceDark,
    surfaceAlt: AppColors.surfaceAltDark,
    surfaceMuted: AppColors.surfaceMutedDark,
    divider: AppColors.dividerDark,
    textPrimary: AppColors.textPrimaryDark,
    textSecondary: AppColors.textSecondaryDark,
    textHint: AppColors.textHintDark,
    success: AppColors.success,
    successSoft: AppColors.successSoftDark,
    warning: AppColors.warning,
    warningSoft: AppColors.warningSoftDark,
    danger: AppColors.danger,
    dangerSoft: AppColors.dangerSoftDark,
    info: AppColors.info,
    infoSoft: AppColors.infoSoftDark,
    exam: AppColors.exam,
    examSoft: AppColors.examSoftDark,
    shadow: AppColors.shadowDark,
  );

  @override
  AppPalette copyWith({
    Color? brand,
    Color? brandDeep,
    Color? brandAccent,
    Color? brandSoft,
    Color? onBrand,
    Color? background,
    Color? surface,
    Color? surfaceAlt,
    Color? surfaceMuted,
    Color? divider,
    Color? textPrimary,
    Color? textSecondary,
    Color? textHint,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? info,
    Color? infoSoft,
    Color? exam,
    Color? examSoft,
    Color? shadow,
  }) {
    return AppPalette(
      brand: brand ?? this.brand,
      brandDeep: brandDeep ?? this.brandDeep,
      brandAccent: brandAccent ?? this.brandAccent,
      brandSoft: brandSoft ?? this.brandSoft,
      onBrand: onBrand ?? this.onBrand,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      divider: divider ?? this.divider,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textHint: textHint ?? this.textHint,
      success: success ?? this.success,
      successSoft: successSoft ?? this.successSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      info: info ?? this.info,
      infoSoft: infoSoft ?? this.infoSoft,
      exam: exam ?? this.exam,
      examSoft: examSoft ?? this.examSoft,
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) {
      return this;
    }
    Color blend(Color a, Color b) => Color.lerp(a, b, t) ?? a;
    return AppPalette(
      brand: blend(brand, other.brand),
      brandDeep: blend(brandDeep, other.brandDeep),
      brandAccent: blend(brandAccent, other.brandAccent),
      brandSoft: blend(brandSoft, other.brandSoft),
      onBrand: blend(onBrand, other.onBrand),
      background: blend(background, other.background),
      surface: blend(surface, other.surface),
      surfaceAlt: blend(surfaceAlt, other.surfaceAlt),
      surfaceMuted: blend(surfaceMuted, other.surfaceMuted),
      divider: blend(divider, other.divider),
      textPrimary: blend(textPrimary, other.textPrimary),
      textSecondary: blend(textSecondary, other.textSecondary),
      textHint: blend(textHint, other.textHint),
      success: blend(success, other.success),
      successSoft: blend(successSoft, other.successSoft),
      warning: blend(warning, other.warning),
      warningSoft: blend(warningSoft, other.warningSoft),
      danger: blend(danger, other.danger),
      dangerSoft: blend(dangerSoft, other.dangerSoft),
      info: blend(info, other.info),
      infoSoft: blend(infoSoft, other.infoSoft),
      exam: blend(exam, other.exam),
      examSoft: blend(examSoft, other.examSoft),
      shadow: blend(shadow, other.shadow),
    );
  }
}

/// 便捷取色：`context.palette.surface`。
extension AppPaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.light;
}
