import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 标签语义色调。业务枚举应先映射到色调，组件本身不认识业务概念。
enum StatusTone {
  brand,
  success,
  warning,
  danger,
  info,
  exam,
  personal,
  study,
  neutral,
}

/// 通用状态标签（状态 / 分类 / 优先级共用一套视觉语言）。
///
/// 对比度约定（规范第 4 / 14 节 + WCAG AA）：
/// - 前景色统一取语义色的 `on*Soft`，不直接用 `success`/`warning` 这类填充色，
///   否则黄色标签在浅底上只有 1.7:1，肉眼都发虚。
/// - 高度基准 24dp，但用 [ConstrainedBox] 限制下限而非写死高度，
///   系统字体放大到 1.35 倍甚至更大时标签能跟着长高，不裁字。
/// - 圆角统一 6dp（[AppRadius.tagBorder]），依据 TF-01 UI/UX V2.0 第六章；
///   V1.0 的 8dp 已在 docs/design_decisions.md 决策 23 记明变更。
class StatusTag extends StatelessWidget {
  const StatusTag({
    super.key,
    required this.label,
    this.tone = StatusTone.neutral,
    this.icon,
    this.compact = false,
  });

  final String label;
  final StatusTone tone;
  final IconData? icon;

  /// 保留参数以兼容既有调用；高度自适应后不再影响视觉高度。
  final bool compact;

  (Color, Color) _colors(AppPalette palette) {
    switch (tone) {
      case StatusTone.brand:
        return (palette.onBrandSoft, palette.brandSoft);
      case StatusTone.success:
        return (palette.onSuccessSoft, palette.successSoft);
      case StatusTone.warning:
        return (palette.onWarningSoft, palette.warningSoft);
      case StatusTone.danger:
        return (palette.onDangerSoft, palette.dangerSoft);
      case StatusTone.info:
        return (palette.onInfoSoft, palette.infoSoft);
      case StatusTone.exam:
        return (palette.onExamSoft, palette.examSoft);
      case StatusTone.personal:
        return (palette.onPersonalSoft, palette.personalSoft);
      case StatusTone.study:
        return (palette.onStudySoft, palette.studySoft);
      case StatusTone.neutral:
        return (palette.onNeutralSoft, palette.neutralSoft);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (Color foreground, Color background) = _colors(context.palette);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.s,
          vertical: 2,
        ),
        decoration: BoxDecoration(
          color: background,
          borderRadius: AppRadius.tagBorder,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(icon, size: 14, color: foreground),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.caption(context).copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
