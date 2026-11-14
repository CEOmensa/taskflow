import 'package:flutter/material.dart';

import 'colors.dart';

/// 字体层级规范。
///
/// 不指定 fontFamily：Android 平台的默认字体栈会自动回退到系统中文字体
/// （Roboto / Noto Sans CJK），既保证中文显示，也无需打包字体文件。
/// 所有层级都带显式行高，避免系统字体缩放时行距被压扁。
class AppTypography {
  const AppTypography._();

  /// 品牌标识 / 启动大标题
  static TextStyle brand(BuildContext context) => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        height: 1.25,
        color: context.palette.textPrimary,
      );

  /// 页面主标题
  static TextStyle pageTitle(BuildContext context) => TextStyle(
        fontSize: 25,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        height: 1.25,
        color: context.palette.textPrimary,
      );

  /// 模块标题
  static TextStyle sectionTitle(BuildContext context) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        height: 1.35,
        color: context.palette.textPrimary,
      );

  /// 卡片标题
  static TextStyle cardTitle(BuildContext context) => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.4,
        color: context.palette.textPrimary,
      );

  /// 正文
  static TextStyle body(BuildContext context) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: context.palette.textPrimary,
      );

  /// 强调正文
  static TextStyle bodyStrong(BuildContext context) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.5,
        color: context.palette.textPrimary,
      );

  /// 辅助说明
  static TextStyle caption(BuildContext context) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: context.palette.textSecondary,
      );

  /// 小标签 / 分区眉题
  static TextStyle overline(BuildContext context) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.6,
        height: 1.3,
        color: context.palette.textHint,
      );

  /// 时间与数字（概览大数字）
  static TextStyle number(BuildContext context) => TextStyle(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        height: 1.1,
        letterSpacing: -0.5,
        color: context.palette.textPrimary,
      );

  /// 次级数字 / 时间
  static TextStyle numberSmall(BuildContext context) => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        height: 1.2,
        color: context.palette.textPrimary,
      );
}
