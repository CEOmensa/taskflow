import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/design_system/colors.dart';
import 'package:taskflow/design_system/radius.dart';
import 'package:taskflow/design_system/spacing.dart';

/// TF-01 UI/UX V2.0 设计令牌验收。
///
/// 这份测试守的是策划案里**写死的数值**，防止后续「顺手改一下」把规范改掉：
/// - 主色 #2563EB；
/// - Background #F8FAFC / Surface #FFFFFF；
/// - 圆角：大卡片 16 / 普通卡片 12 / 按钮 12 / 输入框 12 / 标签 6；
/// - 间距走 4dp 网格；
/// - 深色主题禁用阴影。
///
/// 与 `contrast_test.dart` 分工：那边算对比度，这边核对「值是策划案要的那个」。
void main() {
  group('颜色令牌', () {
    test('主色是 #2563EB', () async {
      expect(AppColors.primaryLight, const Color(0xFF2563EB));
      // 实心按钮底必须是能放白字的那一档。
      expect(AppColors.brandFill, const Color(0xFF2563EB));
    });

    test('背景 / 卡片底与策划案一致', () async {
      expect(AppColors.backgroundLight, const Color(0xFFF8FAFC));
      expect(AppColors.surfaceLight, const Color(0xFFFFFFFF));
    });

    test('信息色与主色不再撞色（info 已让位给 Sky）', () async {
      expect(AppColors.infoLight, isNot(AppColors.primaryLight),
          reason: '「信息」和「品牌」同色值等于没有语义');
      expect(AppColors.infoLight, const Color(0xFF0284C7));
    });

  });

  group('圆角令牌', () {
    test('大卡片 16 / 普通卡片 12 / 按钮 12 / 输入框 12 / 标签 6', () async {
      expect(AppRadius.card, 16);
      expect(AppRadius.cardSmall, 12);
      expect(AppRadius.button, 12);
      expect(AppRadius.input, 12);
      expect(AppRadius.tag, 6);
    });
  });

  group('间距令牌', () {
    test('全部落在 4dp 网格上', () async {
      const List<double> tokens = <double>[
        AppSpacing.xs,
        AppSpacing.s,
        AppSpacing.m,
        AppSpacing.l,
        AppSpacing.xl,
        AppSpacing.xxl,
        AppSpacing.xxxl,
        AppSpacing.cardPadding,
        AppSpacing.cardGap,
        AppSpacing.sectionGap,
        AppSpacing.itemGap,
      ];
      for (final double value in tokens) {
        expect(value % 4, 0, reason: '$value 不在 4dp 网格上');
      }
    });
  });

  group('阴影策略', () {
    test('深色调色板不提供投影色（靠色阶分层）', () async {
      // 浅色有阴影色，深色用透明 —— 深底上的投影等于糊一层脏灰。
      expect(AppPalette.light.shadow.a, greaterThan(0));
      expect(AppPalette.dark.shadow.a, 0);
    });
  });
}
