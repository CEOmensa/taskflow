import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 通用筛选标签：收集箱与任务页共用同一套视觉与点击行为。
///
/// 交互：使用 [InkWell]，点击有水波纹（规范第 15 节要求所有可点击控件
/// 提供一致反馈）；水波纹由内部的透明 [Material] 承载，绘制在底色之上，
/// 因此既保留了 150ms 底色渐变，也看得见波纹。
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
      child: AnimatedContainer(
        duration: context.reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 150),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: selected ? palette.brandFill : palette.surface,
          borderRadius: AppRadius.buttonBorder,
          border: Border.all(
            color: selected ? palette.brandFill : palette.divider,
            width: 1,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.buttonBorder,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.m,
                vertical: AppSpacing.s,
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
        ),
      ),
    );
  }
}
