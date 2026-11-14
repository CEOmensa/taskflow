import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 通用筛选标签：收集箱与任务页共用同一套视觉与点击行为。
class AppFilterChip extends StatelessWidget {
  const AppFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final String text = count == null ? label : '$label $count';
    return Semantics(
      button: true,
      selected: selected,
      label: text,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: selected ? palette.brand : palette.surface,
            borderRadius: AppRadius.buttonBorder,
            border: Border.all(
              color: selected ? palette.brand : palette.divider,
              width: 1,
            ),
          ),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.bodyStrong(context).copyWith(
              fontSize: 12.5,
              color: selected ? palette.onBrand : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
