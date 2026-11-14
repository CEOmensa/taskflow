import 'package:flutter/material.dart';

/// 全局圆角令牌。
class AppRadius {
  const AppRadius._();

  static const double card = 18;
  static const double button = 14;
  static const double input = 14;
  static const double tag = 8;
  static const double sheet = 24;
  static const double chip = 10;
  static const double avatar = 14;

  static BorderRadius get cardBorder => BorderRadius.circular(card);
  static BorderRadius get buttonBorder => BorderRadius.circular(button);
  static BorderRadius get inputBorder => BorderRadius.circular(input);
  static BorderRadius get tagBorder => BorderRadius.circular(tag);
  static BorderRadius get sheetBorder => const BorderRadius.vertical(
        top: Radius.circular(sheet),
      );
}
