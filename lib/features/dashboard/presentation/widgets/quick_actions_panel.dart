import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';

/// 单条快捷操作。
class QuickAction {
  const QuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// 概览页第六部分：**快捷操作**（策划案 2.1 / 三）。
///
/// 为什么用图标宫格而不是一排文字按钮：这里的四个动作用户一天要按很多次，
/// 图标 + 两字标签的识别速度比长按钮快；同时它是页面的收尾，
/// 视觉上要比上面的内容卡轻，所以用无边框的浅色块而不是四张卡片。
///
/// 字号放大到一定程度会自动从 4 列变 2 列——4 列时中文标签在 320dp 屏上
/// 已经是极限，1.35 倍字体必然溢出。
class QuickActionsPanel extends StatelessWidget {
  const QuickActionsPanel({super.key, required this.actions});

  final List<QuickAction> actions;

  @override
  Widget build(BuildContext context) {
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final int columns = textScale > 1.2 ? 2 : 4;

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.s,
        vertical: AppSpacing.m,
      ),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final double gap = AppSpacing.s;
          final double itemWidth =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (final QuickAction action in actions)
                SizedBox(
                  width: itemWidth,
                  child: _QuickActionButton(action: action),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _QuickActionButton extends StatelessWidget {
  const _QuickActionButton({required this.action});

  final QuickAction action;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      label: action.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: action.onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.m),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: palette.brandSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(action.icon, size: 20, color: palette.brandInk),
                ),
                const SizedBox(height: AppSpacing.s),
                Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
