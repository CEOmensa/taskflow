import 'package:flutter/material.dart';

import 'colors.dart';

/// 字体层级规范（Typography）。
///
/// 依据《TaskFlow UI/UX 设计规范 V1.0》第 5 节：
/// - 中文字体跟随系统（Android 上 Roboto / Noto Sans CJK），不打包字体文件。
/// - 数字/英文采用系统默认 Roboto，并通过 [FontFeature.tabularFigures]
///   强制等宽数字，保证考试倒计时等数字显示对齐且锐利。
class AppTypography {
  const AppTypography._();

  /// 等宽数字特性：所有含数字的样式统一启用。
  static const List<FontFeature> _tabular = [
    FontFeature.tabularFigures(),
  ];

  /// Display — 大数据展示（如「距考试 12 天」）
  /// 32sp / Bold 700 / 行高 1.2
  static TextStyle display(BuildContext context) => TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w700,
        height: 1.2,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// Page Title — 页面大标题（如「早安」）
  /// 24sp / Bold 700 / 行高 1.3
  static TextStyle pageTitle(BuildContext context) => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.3,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// Section Title — 模块标题（如「今日待办」）
  /// 18sp / Medium 600 / 行高 1.4
  static TextStyle sectionTitle(BuildContext context) => TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        height: 1.4,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// Card Title — 任务名 / 日历事件名
  /// 16sp / Medium 500 / 行高 1.4
  static TextStyle cardTitle(BuildContext context) => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w500,
        height: 1.4,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// Body — 消息正文 / 任务详情摘要
  /// 14sp / Regular 400 / 行高 1.5
  static TextStyle body(BuildContext context) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// Caption — 时间标签 / 次要说明 / 底部导航文字
  /// 12sp / Regular 400 / 行高 1.2
  static TextStyle caption(BuildContext context) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.2,
        color: context.palette.textSecondary,
        fontFeatures: _tabular,
      );

  /// 强调正文（保留，用于加粗强调，沿用 Body 的 14sp/1.5）
  static TextStyle bodyStrong(BuildContext context) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.5,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// 眉题 / 小标签（OVERLINE）— 12sp / Medium 600 / 行高 1.2
  /// 规范未单列，映射为 Caption 的加粗变体，用于分区眉题、筛选标签。
  static TextStyle overline(BuildContext context) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        height: 1.2,
        color: context.palette.textSecondary,
        fontFeatures: _tabular,
      );

  /// 大数字（概览看板）— 32sp / Bold 700 / 行高 1.2
  /// 映射到 Display 级，等宽数字。
  static TextStyle number(BuildContext context) => display(context);

  /// 次级数字 / 时间 — 映射到 Card Title 的加粗变体，等宽数字。
  static TextStyle numberSmall(BuildContext context) => TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        height: 1.2,
        color: context.palette.textPrimary,
        fontFeatures: _tabular,
      );

  /// 品牌标识 / 启动大标题 — 映射到 Page Title 级。
  static TextStyle brand(BuildContext context) => pageTitle(context);
}
