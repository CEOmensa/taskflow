import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../typography.dart';

/// 标签语义色调。业务枚举应先映射到色调，组件本身不认识业务概念。
enum StatusTone { brand, success, warning, danger, info, exam, neutral }

/// 通用状态标签（状态 / 分类 / 优先级共用一套视觉语言）。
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
  final bool compact;

  (Color, Color) _colors(AppPalette palette) {
    switch (tone) {
      case StatusTone.brand:
        return (palette.brand, palette.brandSoft);
      case StatusTone.success:
        return (palette.success, palette.successSoft);
      case StatusTone.warning:
        return (palette.warning, palette.warningSoft);
      case StatusTone.danger:
        return (palette.danger, palette.dangerSoft);
      case StatusTone.info:
        return (palette.info, palette.infoSoft);
      case StatusTone.exam:
        return (palette.exam, palette.examSoft);
      case StatusTone.neutral:
        return (palette.textSecondary, palette.surfaceAlt);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (Color foreground, Color background) = _colors(context.palette);
    final double fontSize = compact ? 10.5 : 11.5;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 9,
        vertical: compact ? 3 : 4,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: AppRadius.tagBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: fontSize + 1, color: foreground),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.overline(context).copyWith(
              color: foreground,
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}
