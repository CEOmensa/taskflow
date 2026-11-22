import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/design_system/colors.dart';

/// 对比度验收（WCAG 2.1）。
///
/// 这份测试是本轮「标签对比度只有 1.7:1」问题的回归防线：
/// 任何一次调色如果让某个文字/底色组合跌破 4.5:1，测试会直接失败，
/// 并打印出具体组合与计算值，而不是靠肉眼在真机上看。
///
/// - 普通文字（≤18.66px 或非粗体）要求 **4.5:1**；
/// - 大字与图形控件要求 **3:1**。
double _channel(double v) =>
    v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color color) =>
    0.2126 * _channel(color.r) +
    0.7152 * _channel(color.g) +
    0.0722 * _channel(color.b);

double contrastRatio(Color a, Color b) {
  final double la = _luminance(a);
  final double lb = _luminance(b);
  final double hi = math.max(la, lb);
  final double lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

String _hex(Color c) {
  String two(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${two(c.r)}${two(c.g)}${two(c.b)}'.toUpperCase();
}

void main() {
  group('对比度 · 浅色主题', () {
    const AppPalette p = AppPalette.light;

    final Map<String, (Color, Color)> pairs = <String, (Color, Color)>{
      '品牌标签 文字/底色': (p.onBrandSoft, p.brandSoft),
      '成功标签 文字/底色': (p.onSuccessSoft, p.successSoft),
      '警告标签 文字/底色': (p.onWarningSoft, p.warningSoft),
      '错误标签 文字/底色': (p.onDangerSoft, p.dangerSoft),
      '信息标签 文字/底色': (p.onInfoSoft, p.infoSoft),
      '考试标签 文字/底色': (p.onExamSoft, p.examSoft),
      '中性标签 文字/底色': (p.onNeutralSoft, p.neutralSoft),
      '主按钮 白字/实心底': (p.onBrand, p.brandFill),
      '危险按钮 白字/实心底': (p.onBrand, p.dangerFill),
      '品牌文字/卡片': (p.brandInk, p.surface),
      '品牌文字/品牌浅底': (p.brandInk, p.brandSoft),
      '成功文字/卡片': (p.successInk, p.surface),
      '警告文字/卡片': (p.warningInk, p.surface),
      '错误文字/卡片': (p.dangerInk, p.surface),
      '信息文字/卡片': (p.infoInk, p.surface),
      '考试文字/卡片': (p.examInk, p.surface),
      '主文字/背景': (p.textPrimary, p.background),
      '次要文字/卡片': (p.textSecondary, p.surface),
      '提示文字/卡片': (p.textHint, p.surface),
    };

    pairs.forEach((String name, (Color, Color) pair) {
      test(name, () async {
        final double ratio = contrastRatio(pair.$1, pair.$2);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason: '$name：${_hex(pair.$1)} on ${_hex(pair.$2)} '
              '= ${ratio.toStringAsFixed(2)}:1，低于 WCAG AA 4.5:1',
        );
      });
    });
  });

  group('对比度 · 深色主题', () {
    const AppPalette p = AppPalette.dark;

    final Map<String, (Color, Color)> pairs = <String, (Color, Color)>{
      '品牌标签 文字/底色': (p.onBrandSoft, p.brandSoft),
      '成功标签 文字/底色': (p.onSuccessSoft, p.successSoft),
      '警告标签 文字/底色': (p.onWarningSoft, p.warningSoft),
      '错误标签 文字/底色': (p.onDangerSoft, p.dangerSoft),
      '信息标签 文字/底色': (p.onInfoSoft, p.infoSoft),
      '考试标签 文字/底色': (p.onExamSoft, p.examSoft),
      '中性标签 文字/底色': (p.onNeutralSoft, p.neutralSoft),
      '主按钮 白字/实心底': (p.onBrand, p.brandFill),
      '危险按钮 白字/实心底': (p.onBrand, p.dangerFill),
      '品牌文字/卡片': (p.brandInk, p.surface),
      '品牌文字/品牌浅底': (p.brandInk, p.brandSoft),
      '成功文字/卡片': (p.successInk, p.surface),
      '警告文字/卡片': (p.warningInk, p.surface),
      '错误文字/卡片': (p.dangerInk, p.surface),
      '信息文字/卡片': (p.infoInk, p.surface),
      '考试文字/卡片': (p.examInk, p.surface),
      '主文字/背景': (p.textPrimary, p.background),
      '次要文字/卡片': (p.textSecondary, p.surface),
      '提示文字/卡片': (p.textHint, p.surface),
    };

    pairs.forEach((String name, (Color, Color) pair) {
      test(name, () async {
        final double ratio = contrastRatio(pair.$1, pair.$2);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason: '$name：${_hex(pair.$1)} on ${_hex(pair.$2)} '
              '= ${ratio.toStringAsFixed(2)}:1，低于 WCAG AA 4.5:1',
        );
      });
    });
  });

  test('图形控件（色条 / 图标）对底色的对比度不低于 3:1', () async {
    for (final AppPalette p in <AppPalette>[AppPalette.light, AppPalette.dark]) {
      // 优先级色条、事件圆点、勾选圆环统一取 *Ink 前景色，
      // 因此它们作为「需要被看见的图形」也能达到 3:1。
      final Map<String, (Color, Color)> shapes = <String, (Color, Color)>{
        '成功图形/卡片': (p.successInk, p.surface),
        '错误图形/卡片': (p.dangerInk, p.surface),
        '警告图形/卡片': (p.warningInk, p.surface),
        '信息图形/卡片': (p.infoInk, p.surface),
        '考试图形/卡片': (p.examInk, p.surface),
        '品牌图形/卡片': (p.brandInk, p.surface),
        '勾选圆/卡片': (p.successInk, p.surface),
      };
      shapes.forEach((String name, (Color, Color) pair) {
        final double ratio = contrastRatio(pair.$1, pair.$2);
        expect(ratio, greaterThanOrEqualTo(3.0),
            reason: '$name = ${ratio.toStringAsFixed(2)}:1，低于 3:1');
      });
    }
  });

  test('对比度公式自检（黑白应为 21:1）', () async {
    expect(contrastRatio(Colors.black, Colors.white),
        closeTo(21.0, 0.01));
  });
}
