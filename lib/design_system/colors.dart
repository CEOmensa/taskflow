import 'package:flutter/material.dart';

/// TaskFlow 品牌色彩系统 (Color Tokens)。
///
/// 依据《TaskFlow Offline 1.0 UI/UX 视觉与交互设计规范 V1.0》第 4 节，
/// 采用**主色 #2563EB（Blue 600）**的「克制、清晰、可信」配色（TF-01 UI/UX V2.0）。
///
/// 与 V1.0 的差别：原先的 Indigo `#4F46E5` 偏紫，和「考试」用的紫放在一起时光是
/// 靠色相很难分辨；换成蓝之后，品牌色与考试紫、成功绿、警告琥珀都拉开了距离。
/// 由此带来一个连锁改动：`info` 原来就是 Blue 600（与新的品牌色完全相同），
/// 必须让位，改用 Sky（`#0284C7`），否则「信息」和「品牌」在视觉上无法区分。
///
/// ## 角色拆分（重要）
///
/// 同一个语义色在不同位置承担的职责不同，对比度要求也不同。
/// 早期版本把「填充色」直接当「文字色」用，导致黄色/绿色标签在浅紫底上
/// 只有 1.7:1 ~ 2.1:1，远低于 WCAG AA 的 4.5:1。因此这里显式拆成四类角色：
///
/// | 角色 | 后缀 | 用途 | 对比度目标 |
/// | --- | --- | --- | --- |
/// | 填充 | 无后缀（如 `success`） | 色条、图标、滑动底色、实心块 | 非文本 3:1 |
/// | 实心底 | `brandFill` | 主按钮 / 选中态背景（其上为白字） | 白字 4.5:1 |
/// | 前景文字 | `xxxInk` | 直接写在 Surface/Background 上的彩色文字 | 4.5:1 |
/// | 标签 | `xxxSoft` + `onXxxSoft` | 标签底色 + 标签文字 | 4.5:1 |
///
/// 所有 `on*Soft` 与 `*Ink` 的取值都由 `test/contrast_test.dart` 用
/// WCAG 相对亮度公式实际计算并断言 ≥ 4.5:1，不靠肉眼判断。
class AppColors {
  const AppColors._();

  // ==================== Primary（Blue #2563EB） ====================

  /// 品牌主色：用于图标、装饰、非文本强调。
  /// 策划案指定主色 #2563EB。浅色主题用它，深色主题提亮到 Blue 500，
  /// 否则深底上的蓝色会显得发灰、不像「品牌色」。
  static const Color primaryLight = Color(0xFF2563EB); // Blue 600
  static const Color primaryDark = Color(0xFF3B82F6); // Blue 500

  /// 实心填充底：主按钮、选中筛选标签。
  ///
  /// 深浅两个主题共用 Blue 600：白色文字在 `#3B82F6` 上只有 3.68:1，
  /// 不达标；`#2563EB` 上是 5.17:1，是这一档里最浅还能放白字的蓝。
  static const Color brandFill = Color(0xFF2563EB);

  /// 危险操作实心底：白字在 `#EF4444` 上只有 3.76:1，`#DC2626` 是 4.83:1。
  static const Color dangerFill = Color(0xFFDC2626);

  /// 可读前景：写在背景/卡片上的品牌色文字与图标。
  static const Color brandInkLight = Color(0xFF1D4ED8); // Blue 700
  static const Color brandInkDark = Color(0xFF93C5FD); // Blue 300

  static const Color onPrimary = Color(0xFFFFFFFF);

  // ==================== 品牌标签（Blue） ====================

  static const Color brandSoftLight = Color(0xFFDBEAFE); // Blue 100
  static const Color brandSoftDark = Color(0xFF1E3A8A); // Blue 900
  static const Color onBrandSoftLight = Color(0xFF1E40AF); // Blue 800
  static const Color onBrandSoftDark = Color(0xFFBFDBFE); // Blue 200
  /// 兼容旧字段名：Primary Container 与品牌标签底色是同一组色值。
  static const Color primaryContainerLight = brandSoftLight;
  static const Color primaryContainerDark = brandSoftDark;
  static const Color onPrimaryContainerLight = Color(0xFF172554); // Blue 950
  static const Color onPrimaryContainerDark = Color(0xFFDBEAFE); // Blue 100

  // ==================== Background / Surface（Slate） ====================

  static const Color backgroundLight = Color(0xFFF8FAFC); // Slate 50
  static const Color backgroundDark = Color(0xFF0F172A); // Slate 900
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceDark = Color(0xFF1E293B); // Slate 800

  // ==================== Text（Slate） ====================

  static const Color textPrimaryLight = Color(0xFF0F172A); // Slate 900
  static const Color textPrimaryDark = Color(0xFFF8FAFC); // Slate 50
  static const Color textSecondaryLight = Color(0xFF64748B); // Slate 500
  static const Color textSecondaryDark = Color(0xFF94A3B8); // Slate 400

  static const Color dividerLight = Color(0xFFE2E8F0); // Slate 200
  static const Color dividerDark = Color(0xFF334155); // Slate 700

  // ==================== Success（Emerald） ====================

  static const Color successLight = Color(0xFF10B981); // Emerald 500
  static const Color successDark = Color(0xFF10B981);
  static const Color successInkLight = Color(0xFF047857); // Emerald 700
  static const Color successInkDark = Color(0xFF6EE7B7); // Emerald 300
  static const Color successSoftLight = Color(0xFFD1FAE5); // Emerald 100
  static const Color successSoftDark = Color(0xFF064E3B); // Emerald 900
  static const Color onSuccessSoftLight = Color(0xFF065F46); // Emerald 800
  static const Color onSuccessSoftDark = Color(0xFFA7F3D0); // Emerald 200

  // ==================== Warning / 考试提醒（Amber） ====================

  static const Color warningLight = Color(0xFFF59E0B); // Amber 500
  static const Color warningDark = Color(0xFFF59E0B);
  static const Color warningInkLight = Color(0xFFB45309); // Amber 700
  static const Color warningInkDark = Color(0xFFFCD34D); // Amber 300
  static const Color warningSoftLight = Color(0xFFFEF3C7); // Amber 100
  static const Color warningSoftDark = Color(0xFF78350F); // Amber 900
  static const Color onWarningSoftLight = Color(0xFF92400E); // Amber 800
  static const Color onWarningSoftDark = Color(0xFFFDE68A); // Amber 200

  // ==================== Error / 逾期（Red） ====================

  static const Color errorLight = Color(0xFFEF4444); // Red 500
  static const Color errorDark = Color(0xFFEF4444);
  static const Color errorInkLight = Color(0xFFB91C1C); // Red 700
  static const Color errorInkDark = Color(0xFFFCA5A5); // Red 300
  static const Color errorSoftLight = Color(0xFFFEE2E2); // Red 100
  static const Color errorSoftDark = Color(0xFF7F1D1D); // Red 900
  static const Color onErrorSoftLight = Color(0xFF991B1B); // Red 800
  static const Color onErrorSoftDark = Color(0xFFFECACA); // Red 200

  // ==================== Info（Blue） ====================

  // 主色变成 Blue 之后，「信息」不能再是 Blue —— 两个语义色同色值等于没有语义。
  // 改用 Sky：与主色同属冷色家族、能并排出现，但色相明确不同。
  static const Color infoLight = Color(0xFF0284C7); // Sky 600
  static const Color infoDark = Color(0xFF38BDF8); // Sky 400
  static const Color infoInkLight = Color(0xFF0369A1); // Sky 700
  static const Color infoInkDark = Color(0xFF7DD3FC); // Sky 300
  static const Color infoSoftLight = Color(0xFFE0F2FE); // Sky 100
  static const Color infoSoftDark = Color(0xFF0C4A6E); // Sky 900
  static const Color onInfoSoftLight = Color(0xFF075985); // Sky 800
  static const Color onInfoSoftDark = Color(0xFFBAE6FD); // Sky 200

  // ==================== Exam（Orange，策划案指定） ====================

  /// 考试：**橙色**（TF-01 UI/UX V2.0 明确要求）。
  ///
  /// V1.0 ~ V2.0 初版一直是 Violet（紫），验收时被指出「与策划案不符」。
  /// 改橙之后还有一个额外好处：紫色被让给了「学习计划」，四类事件
  /// （橙=考试、蓝=任务、绿=个人安排、紫=学习计划）色相互相拉开。
  ///
  /// 与 `warning`（Amber `#B45309`）的关系：两者都属暖色，但考试橙偏红
  /// （色相约 21°）、警告琥珀偏黄（约 38°），且**永远同时带文字标签**，
  /// 不靠颜色单独区分。见 `docs/design_decisions.md` 决策 27。
  static const Color examLight = Color(0xFFEA580C); // Orange 600
  static const Color examDark = Color(0xFFFB923C); // Orange 400
  static const Color examInkLight = Color(0xFFC2410C); // Orange 700
  static const Color examInkDark = Color(0xFFFDBA74); // Orange 300
  static const Color examSoftLight = Color(0xFFFFEDD5); // Orange 100
  static const Color examSoftDark = Color(0xFF7C2D12); // Orange 900
  static const Color onExamSoftLight = Color(0xFF9A3412); // Orange 800
  static const Color onExamSoftDark = Color(0xFFFED7AA); // Orange 200

  // ==================== Personal（Emerald，个人安排） ====================

  /// 个人安排：绿色。策划案要求「个人安排」单独成类并保留绿色。
  ///
  /// 与 `success` 同色族但**不是同一个语义**：`success` 表示「完成 / 成功」，
  /// 这里表示「这是个人事务」。分成两组常量是为了以后调色时不会互相牵连。
  static const Color personalLight = Color(0xFF059669); // Emerald 600
  static const Color personalDark = Color(0xFF34D399); // Emerald 400
  static const Color personalInkLight = Color(0xFF047857); // Emerald 700
  static const Color personalInkDark = Color(0xFF6EE7B7); // Emerald 300
  static const Color personalSoftLight = Color(0xFFD1FAE5); // Emerald 100
  static const Color personalSoftDark = Color(0xFF064E3B); // Emerald 900
  static const Color onPersonalSoftLight = Color(0xFF065F46); // Emerald 800
  static const Color onPersonalSoftDark = Color(0xFFA7F3D0); // Emerald 200

  // ==================== Study（Violet，学习计划） ====================

  /// 学习计划：紫色。承接原先考试的 Violet 色值。
  ///
  /// 四类里唯一「由 AI 生成、需要用户确认」的类型，紫色在视觉上介于
  /// 「任务蓝」与「个人绿」之间，符合它「AI 建议的待办」的身份。
  static const Color studyLight = Color(0xFF7C3AED); // Violet 600
  static const Color studyDark = Color(0xFFA78BFA); // Violet 400
  static const Color studyInkLight = Color(0xFF6D28D9); // Violet 700
  static const Color studyInkDark = Color(0xFFC4B5FD); // Violet 300
  static const Color studySoftLight = Color(0xFFEDE9FE); // Violet 100
  static const Color studySoftDark = Color(0xFF4C1D95); // Violet 900
  static const Color onStudySoftLight = Color(0xFF5B21B6); // Violet 800
  static const Color onStudySoftDark = Color(0xFFDDD6FE); // Violet 200

  // ==================== Neutral 标签（Slate） ====================

  static const Color neutralSoftLight = Color(0xFFF1F5F9); // Slate 100
  static const Color neutralSoftDark = Color(0xFF334155); // Slate 700
  static const Color onNeutralSoftLight = Color(0xFF334155); // Slate 700
  static const Color onNeutralSoftDark = Color(0xFFE2E8F0); // Slate 200

  // ==================== 阴影 ====================

  /// 浅色：Black 4%（Y=4 / Blur=12 柔和投影）
  static const Color shadowLight = Color(0x0A000000);

  /// 深色：规范要求完全禁用阴影
  static const Color shadowDark = Color(0x00000000);
}

/// 主题色板：注入 `ThemeData.extensions` 的全局设计令牌。
///
/// [ColorScheme] 负责 Flutter 标准颜色角色（primary / surface / error …），
/// [AppPalette] 负责项目特有的语义角色（成功 / 警告 / 考试 / 标签对）。
/// 两者主色指向同一色值，不维护互相独立、容易漂移的两套色值。
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.brand,
    required this.brandDeep,
    required this.brandAccent,
    required this.brandFill,
    required this.brandInk,
    required this.brandSoft,
    required this.onBrandSoft,
    required this.onBrand,
    required this.dangerFill,
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceMuted,
    required this.divider,
    required this.textPrimary,
    required this.textSecondary,
    required this.textHint,
    required this.success,
    required this.successInk,
    required this.successSoft,
    required this.onSuccessSoft,
    required this.warning,
    required this.warningInk,
    required this.warningSoft,
    required this.onWarningSoft,
    required this.danger,
    required this.dangerInk,
    required this.dangerSoft,
    required this.onDangerSoft,
    required this.info,
    required this.infoInk,
    required this.infoSoft,
    required this.onInfoSoft,
    required this.exam,
    required this.examInk,
    required this.examSoft,
    required this.onExamSoft,
    required this.personal,
    required this.personalInk,
    required this.personalSoft,
    required this.onPersonalSoft,
    required this.study,
    required this.studyInk,
    required this.studySoft,
    required this.onStudySoft,
    required this.neutralSoft,
    required this.onNeutralSoft,
    required this.shadow,
  });

  /// 品牌主色（装饰 / 图标 / 非文本强调）。
  final Color brand;
  final Color brandDeep;
  final Color brandAccent;

  /// 实心填充底（主按钮 / 选中态），其上使用 [onBrand] 白字。
  final Color brandFill;

  /// 品牌色可读前景（写在背景或卡片上的彩色文字）。
  final Color brandInk;

  /// 品牌标签底色。
  final Color brandSoft;

  /// 品牌标签文字色（用于 [brandSoft] 之上）。
  final Color onBrandSoft;

  final Color onBrand;

  /// 危险操作实心底（其上为白字）。
  final Color dangerFill;

  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color surfaceMuted;
  final Color divider;
  final Color textPrimary;
  final Color textSecondary;
  final Color textHint;

  final Color success;

  /// 成功色可读前景。
  final Color successInk;
  final Color successSoft;
  final Color onSuccessSoft;

  final Color warning;
  final Color warningInk;
  final Color warningSoft;
  final Color onWarningSoft;

  final Color danger;
  final Color dangerInk;
  final Color dangerSoft;
  final Color onDangerSoft;

  final Color info;
  final Color infoInk;
  final Color infoSoft;
  final Color onInfoSoft;

  /// 考试（橙）。
  final Color exam;
  final Color examInk;
  final Color examSoft;
  final Color onExamSoft;

  /// 个人安排（绿）。
  final Color personal;
  final Color personalInk;
  final Color personalSoft;
  final Color onPersonalSoft;

  /// 学习计划（紫）。
  final Color study;
  final Color studyInk;
  final Color studySoft;
  final Color onStudySoft;

  final Color neutralSoft;
  final Color onNeutralSoft;

  final Color shadow;

  static const AppPalette light = AppPalette(
    brand: AppColors.primaryLight,
    brandDeep: AppColors.primaryLight,
    brandAccent: AppColors.primaryLight,
    brandFill: AppColors.brandFill,
    brandInk: AppColors.brandInkLight,
    brandSoft: AppColors.brandSoftLight,
    onBrandSoft: AppColors.onBrandSoftLight,
    onBrand: AppColors.onPrimary,
    dangerFill: AppColors.dangerFill,
    background: AppColors.backgroundLight,
    surface: AppColors.surfaceLight,
    surfaceAlt: AppColors.backgroundLight,
    surfaceMuted: AppColors.backgroundLight,
    divider: AppColors.dividerLight,
    textPrimary: AppColors.textPrimaryLight,
    textSecondary: AppColors.textSecondaryLight,
    textHint: AppColors.textSecondaryLight,
    success: AppColors.successLight,
    successInk: AppColors.successInkLight,
    successSoft: AppColors.successSoftLight,
    onSuccessSoft: AppColors.onSuccessSoftLight,
    warning: AppColors.warningLight,
    warningInk: AppColors.warningInkLight,
    warningSoft: AppColors.warningSoftLight,
    onWarningSoft: AppColors.onWarningSoftLight,
    danger: AppColors.errorLight,
    dangerInk: AppColors.errorInkLight,
    dangerSoft: AppColors.errorSoftLight,
    onDangerSoft: AppColors.onErrorSoftLight,
    info: AppColors.infoLight,
    infoInk: AppColors.infoInkLight,
    infoSoft: AppColors.infoSoftLight,
    onInfoSoft: AppColors.onInfoSoftLight,
    exam: AppColors.examLight,
    examInk: AppColors.examInkLight,
    examSoft: AppColors.examSoftLight,
    onExamSoft: AppColors.onExamSoftLight,
    personal: AppColors.personalLight,
    personalInk: AppColors.personalInkLight,
    personalSoft: AppColors.personalSoftLight,
    onPersonalSoft: AppColors.onPersonalSoftLight,
    study: AppColors.studyLight,
    studyInk: AppColors.studyInkLight,
    studySoft: AppColors.studySoftLight,
    onStudySoft: AppColors.onStudySoftLight,
    neutralSoft: AppColors.neutralSoftLight,
    onNeutralSoft: AppColors.onNeutralSoftLight,
    shadow: AppColors.shadowLight,
  );

  static const AppPalette dark = AppPalette(
    brand: AppColors.primaryDark,
    brandDeep: AppColors.primaryDark,
    brandAccent: AppColors.primaryDark,
    brandFill: AppColors.brandFill,
    brandInk: AppColors.brandInkDark,
    brandSoft: AppColors.brandSoftDark,
    onBrandSoft: AppColors.onBrandSoftDark,
    onBrand: AppColors.onPrimary,
    dangerFill: AppColors.dangerFill,
    background: AppColors.backgroundDark,
    surface: AppColors.surfaceDark,
    surfaceAlt: AppColors.surfaceDark,
    surfaceMuted: AppColors.backgroundDark,
    divider: AppColors.dividerDark,
    textPrimary: AppColors.textPrimaryDark,
    textSecondary: AppColors.textSecondaryDark,
    textHint: AppColors.textSecondaryDark,
    success: AppColors.successDark,
    successInk: AppColors.successInkDark,
    successSoft: AppColors.successSoftDark,
    onSuccessSoft: AppColors.onSuccessSoftDark,
    warning: AppColors.warningDark,
    warningInk: AppColors.warningInkDark,
    warningSoft: AppColors.warningSoftDark,
    onWarningSoft: AppColors.onWarningSoftDark,
    danger: AppColors.errorDark,
    dangerInk: AppColors.errorInkDark,
    dangerSoft: AppColors.errorSoftDark,
    onDangerSoft: AppColors.onErrorSoftDark,
    info: AppColors.infoDark,
    infoInk: AppColors.infoInkDark,
    infoSoft: AppColors.infoSoftDark,
    onInfoSoft: AppColors.onInfoSoftDark,
    exam: AppColors.examDark,
    examInk: AppColors.examInkDark,
    examSoft: AppColors.examSoftDark,
    onExamSoft: AppColors.onExamSoftDark,
    personal: AppColors.personalDark,
    personalInk: AppColors.personalInkDark,
    personalSoft: AppColors.personalSoftDark,
    onPersonalSoft: AppColors.onPersonalSoftDark,
    study: AppColors.studyDark,
    studyInk: AppColors.studyInkDark,
    studySoft: AppColors.studySoftDark,
    onStudySoft: AppColors.onStudySoftDark,
    neutralSoft: AppColors.neutralSoftDark,
    onNeutralSoft: AppColors.onNeutralSoftDark,
    shadow: AppColors.shadowDark,
  );

  @override
  AppPalette copyWith({
    Color? brand,
    Color? brandDeep,
    Color? brandAccent,
    Color? brandFill,
    Color? brandInk,
    Color? brandSoft,
    Color? onBrandSoft,
    Color? onBrand,
    Color? dangerFill,
    Color? background,
    Color? surface,
    Color? surfaceAlt,
    Color? surfaceMuted,
    Color? divider,
    Color? textPrimary,
    Color? textSecondary,
    Color? textHint,
    Color? success,
    Color? successInk,
    Color? successSoft,
    Color? onSuccessSoft,
    Color? warning,
    Color? warningInk,
    Color? warningSoft,
    Color? onWarningSoft,
    Color? danger,
    Color? dangerInk,
    Color? dangerSoft,
    Color? onDangerSoft,
    Color? info,
    Color? infoInk,
    Color? infoSoft,
    Color? onInfoSoft,
    Color? exam,
    Color? examInk,
    Color? examSoft,
    Color? onExamSoft,
    Color? personal,
    Color? personalInk,
    Color? personalSoft,
    Color? onPersonalSoft,
    Color? study,
    Color? studyInk,
    Color? studySoft,
    Color? onStudySoft,
    Color? neutralSoft,
    Color? onNeutralSoft,
    Color? shadow,
  }) {
    return AppPalette(
      brand: brand ?? this.brand,
      brandDeep: brandDeep ?? this.brandDeep,
      brandAccent: brandAccent ?? this.brandAccent,
      brandFill: brandFill ?? this.brandFill,
      brandInk: brandInk ?? this.brandInk,
      brandSoft: brandSoft ?? this.brandSoft,
      onBrandSoft: onBrandSoft ?? this.onBrandSoft,
      onBrand: onBrand ?? this.onBrand,
      dangerFill: dangerFill ?? this.dangerFill,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      surfaceMuted: surfaceMuted ?? this.surfaceMuted,
      divider: divider ?? this.divider,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textHint: textHint ?? this.textHint,
      success: success ?? this.success,
      successInk: successInk ?? this.successInk,
      successSoft: successSoft ?? this.successSoft,
      onSuccessSoft: onSuccessSoft ?? this.onSuccessSoft,
      warning: warning ?? this.warning,
      warningInk: warningInk ?? this.warningInk,
      warningSoft: warningSoft ?? this.warningSoft,
      onWarningSoft: onWarningSoft ?? this.onWarningSoft,
      danger: danger ?? this.danger,
      dangerInk: dangerInk ?? this.dangerInk,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      onDangerSoft: onDangerSoft ?? this.onDangerSoft,
      info: info ?? this.info,
      infoInk: infoInk ?? this.infoInk,
      infoSoft: infoSoft ?? this.infoSoft,
      onInfoSoft: onInfoSoft ?? this.onInfoSoft,
      exam: exam ?? this.exam,
      examInk: examInk ?? this.examInk,
      examSoft: examSoft ?? this.examSoft,
      onExamSoft: onExamSoft ?? this.onExamSoft,
      personal: personal ?? this.personal,
      personalInk: personalInk ?? this.personalInk,
      personalSoft: personalSoft ?? this.personalSoft,
      onPersonalSoft: onPersonalSoft ?? this.onPersonalSoft,
      study: study ?? this.study,
      studyInk: studyInk ?? this.studyInk,
      studySoft: studySoft ?? this.studySoft,
      onStudySoft: onStudySoft ?? this.onStudySoft,
      neutralSoft: neutralSoft ?? this.neutralSoft,
      onNeutralSoft: onNeutralSoft ?? this.onNeutralSoft,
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
      brandFill: blend(brandFill, other.brandFill),
      brandInk: blend(brandInk, other.brandInk),
      brandSoft: blend(brandSoft, other.brandSoft),
      onBrandSoft: blend(onBrandSoft, other.onBrandSoft),
      onBrand: blend(onBrand, other.onBrand),
      dangerFill: blend(dangerFill, other.dangerFill),
      background: blend(background, other.background),
      surface: blend(surface, other.surface),
      surfaceAlt: blend(surfaceAlt, other.surfaceAlt),
      surfaceMuted: blend(surfaceMuted, other.surfaceMuted),
      divider: blend(divider, other.divider),
      textPrimary: blend(textPrimary, other.textPrimary),
      textSecondary: blend(textSecondary, other.textSecondary),
      textHint: blend(textHint, other.textHint),
      success: blend(success, other.success),
      successInk: blend(successInk, other.successInk),
      successSoft: blend(successSoft, other.successSoft),
      onSuccessSoft: blend(onSuccessSoft, other.onSuccessSoft),
      warning: blend(warning, other.warning),
      warningInk: blend(warningInk, other.warningInk),
      warningSoft: blend(warningSoft, other.warningSoft),
      onWarningSoft: blend(onWarningSoft, other.onWarningSoft),
      danger: blend(danger, other.danger),
      dangerInk: blend(dangerInk, other.dangerInk),
      dangerSoft: blend(dangerSoft, other.dangerSoft),
      onDangerSoft: blend(onDangerSoft, other.onDangerSoft),
      info: blend(info, other.info),
      infoInk: blend(infoInk, other.infoInk),
      infoSoft: blend(infoSoft, other.infoSoft),
      onInfoSoft: blend(onInfoSoft, other.onInfoSoft),
      exam: blend(exam, other.exam),
      examInk: blend(examInk, other.examInk),
      examSoft: blend(examSoft, other.examSoft),
      onExamSoft: blend(onExamSoft, other.onExamSoft),
      personal: blend(personal, other.personal),
      personalInk: blend(personalInk, other.personalInk),
      personalSoft: blend(personalSoft, other.personalSoft),
      onPersonalSoft: blend(onPersonalSoft, other.onPersonalSoft),
      study: blend(study, other.study),
      studyInk: blend(studyInk, other.studyInk),
      studySoft: blend(studySoft, other.studySoft),
      onStudySoft: blend(onStudySoft, other.onStudySoft),
      neutralSoft: blend(neutralSoft, other.neutralSoft),
      onNeutralSoft: blend(onNeutralSoft, other.onNeutralSoft),
      shadow: blend(shadow, other.shadow),
    );
  }
}

/// 便捷取色：`context.palette.brand`。
extension AppPaletteContext on BuildContext {
  AppPalette get palette =>
      Theme.of(this).extension<AppPalette>() ?? AppPalette.light;

  /// 是否开启“减少动画”系统偏好（无障碍设置）。
  bool get reduceMotion => MediaQuery.maybeDisableAnimationsOf(this) ?? false;
}
