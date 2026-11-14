import 'package:flutter/material.dart';

import '../../navigation/navigation_config.dart';
import '../colors.dart';
import '../radius.dart';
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
              final Color color =
                  selected ? palette.brand : palette.textHint;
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
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: selected
                                ? palette.brandSoft
                                : Colors.transparent,
                            borderRadius:
                                BorderRadius.circular(AppRadius.chip),
                          ),
                          child: Icon(
                            selected ? item.activeIcon : item.icon,
                            size: AppSpacing.iconLarge - 2,
                            color: color,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.overline(context).copyWith(
                            color: color,
                            fontSize: 10.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            letterSpacing: 0,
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
