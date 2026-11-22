import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';

/// 宫格里的一格。
class DataManageCell {
  const DataManageCell({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;

  /// 右上角的小字（条数或状态）。诚实原则：没有数据就写「—」，不编数字。
  final String value;

  final VoidCallback onTap;
}

/// 「我的」页面第二块：**数据管理宫格**（策划案 2.4 / 一）。
///
/// 四格分别是：任务 / 消息 / 日程 / 清理演示数据。
/// 前三格显示的是**当前演示数据里的真实条数**（读的是同一份单例，
/// 与工作台、消息页完全一致），点进去跳到对应位置；
/// 第四格是真的能用的——把演示数据恢复成初始状态，并给出可撤销提示。
///
/// 注意这里**没有**「导出 / 备份 / 恢复」：项目二只做了本地加密库，
/// 没有可导出的加密包（密钥在 Keystore 里，导出的库换机也解不开）。
/// 放一排点了只会弹「敬请期待」的按钮，比不放更糟。
class DataManageGrid extends StatelessWidget {
  const DataManageGrid({super.key, required this.cells});

  final List<DataManageCell> cells;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.s),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          const double gap = AppSpacing.s;
          final double cellWidth = (constraints.maxWidth - gap) / 2;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final DataManageCell cell in cells)
                SizedBox(
                  width: cellWidth,
                  child: _CellTile(cell: cell),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CellTile extends StatelessWidget {
  const _CellTile({required this.cell});

  final DataManageCell cell;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      label: '${cell.label}，${cell.value}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: cell.onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(cell.icon, size: 18, color: palette.brandInk),
                    const Spacer(),
                    Text(
                      cell.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context).copyWith(
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.s),
                Text(
                  cell.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
