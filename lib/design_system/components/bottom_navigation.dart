import 'package:flutter/material.dart';

import '../../navigation/navigation_config.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';

/// 全 App 唯一的底部导航栏，由 AppShell 挂载。
///
/// SafeArea(top: false) 让内容避开 Android 系统手势区域，
/// 避免底部导航与手势条冲突。
class AppBottomNavigation extends StatelessWidget {
  const AppBottomNavigation({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider, width: 1)),
      ),
      child: SafeArea(
        top: false,
        maintainBottomViewPadding: true,
        child: SizedBox(
          height: AppSpacing.bottomNavHeight,
          child: Row(
            children: List<Widget>.generate(AppTabs.items.length, (int index) {
              final AppTabItem item = AppTabs.items[index];
              final bool selected = index == currentIndex;
              // 选中态用 brandInk 而非 brand：深色主题下 #3B82F6 写在
              // #1E293B 上只有 3.29:1，12sp 的文字不达标。
              final Color color = selected
                  ? palette.brandInk
                  : palette.textSecondary;
              return Expanded(
                child: Semantics(
                  selected: selected,
                  button: true,
                  label: item.label,
                  child: InkWell(
                    onTap: () => onTap(index),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        // 规范第 8 节：图标由线性无缝切换为面性，不做胶囊底、
                        // 不做过度放大跳跃动画，保持沉稳。
                        Icon(
                          selected ? item.activeIcon : item.icon,
                          size: AppSpacing.iconLarge,
                          color: color,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption(context).copyWith(
                            color: color,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}
