import 'package:flutter/material.dart';

/// 全局圆角令牌（Border Radius）。
///
/// 依据《TF-01 UI/UX V2.0》第六章：
/// - Radius.tag = 6dp：标签（StatusTag）、复选框。
/// - Radius.sm = 8dp：胶囊内的次级圆角（筛选 chip、头像）。
/// - Radius.md = 12dp：按钮（PrimaryButton）、输入框、普通卡片。
/// - Radius.lg = 16dp：标准卡片（AppCard）、底部操作面板（BottomSheet）。
///
/// V1.0 时标签是 8dp，V2.0 收紧到 6dp：标签是「信息附件」，
/// 圆角比卡片还大反而抢主体；6dp 与 16dp 的卡片并置时层次更清楚。
class AppRadius {
  const AppRadius._();

  /// 小圆角（筛选 chip / 头像）
  static const double sm = 8;
  /// 标签圆角（StatusTag / 复选框），V2.0 规范值
  static const double tagRadius = 6;
  /// 中圆角（按钮 / 输入框）
  static const double md = 12;
  /// 大圆角（标准卡片 / 底部操作面板）
  static const double lg = 16;

  // ---- 语义别名（向后兼容旧字段名）----
  static const double card = lg;
  static const double cardSmall = md;
  static const double button = md;
  static const double input = md;
  static const double tag = tagRadius;
  static const double chip = sm;
  static const double avatar = sm;
  static const double sheet = 24; // BottomSheet 顶部左右 24dp（规范第 14 节）

  static BorderRadius get smBorder => BorderRadius.circular(sm);
  static BorderRadius get mdBorder => BorderRadius.circular(md);
  static BorderRadius get lgBorder => BorderRadius.circular(lg);

  static BorderRadius get cardBorder => BorderRadius.circular(card);
  static BorderRadius get buttonBorder => BorderRadius.circular(button);
  static BorderRadius get inputBorder => BorderRadius.circular(input);
  static BorderRadius get tagBorder => BorderRadius.circular(tag);
  static BorderRadius get sheetBorder => const BorderRadius.vertical(
        top: Radius.circular(sheet),
      );
}
