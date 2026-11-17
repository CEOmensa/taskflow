import 'package:flutter/material.dart';

import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';

/// 胶囊式分段控件（Segmented Control）。
///
/// 策划案 2.1-A：工作台顶部用「白色圆角胶囊」表示选中项，外层为浅灰蓝底，
/// 切换时用轻量滑动动画。这里把它做成通用组件，日历视图切换、AI 历史筛选
/// 都可以复用同一套视觉。
///
/// 为什么不用 Material 的 [SegmentedButton]：
/// - [SegmentedButton] 自带勾选图标与分割线，和「滑动胶囊」不是同一种语言；
/// - 本项目要求所有控件共用圆角 / 间距 / 颜色 Token，重写比改样式更可控。
///
/// 无障碍：每个分段都是一个 `Semantics(button, selected)`，读屏能播报当前项，
/// 而不是只靠颜色表达选中。
class AppSegmentedControl extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.height = 40,
    this.duration = const Duration(milliseconds: 220),
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final double height;

  /// 指示器滑动时长。策划案要求 150–250ms：再短就看不出位移方向，
  /// 再长会让人觉得手指和界面之间隔了一层。
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final int safeIndex = selectedIndex.clamp(0, labels.length - 1);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double itemWidth = constraints.maxWidth / labels.length;
        return Container(
          height: height,
          decoration: BoxDecoration(
            // 浅色用中性浅灰蓝，深色用比卡片深一档的色阶：
            // 都不是纯黑/纯白，胶囊才有「凹槽」的层次感。
            color: dark ? palette.neutralSoft : palette.surfaceAlt,
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(
              color: dark ? palette.divider : palette.divider.withValues(alpha: 0.6),
            ),
          ),
          child: Stack(
            children: <Widget>[
              // 滑动胶囊：位置随时间参数插值，切换时是一条平移动画，
              // 而不是两个色块瞬间互换。
              AnimatedPositioned(
                duration: duration,
                curve: Curves.easeOutCubic,
                left: itemWidth * safeIndex,
                top: 0,
                bottom: 0,
                width: itemWidth,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dark ? palette.brandSoft : palette.surface,
                      borderRadius: BorderRadius.circular((height - 6) / 2),
                      boxShadow: dark
                          ? null
                          : <BoxShadow>[
                              BoxShadow(
                                color: palette.shadow,
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                    ),
                  ),
                ),
              ),
              Row(
                children: <Widget>[
                  for (int i = 0; i < labels.length; i++)
                    Expanded(
                      child: _Segment(
                        label: labels[i],
                        selected: i == safeIndex,
                        height: height,
                        onTap: () {
                          if (i != safeIndex) {
                            onChanged(i);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.height,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    // 选中态文字用 brandInk：深色下才是够亮的品牌色，直接写 brand 会糊在底上。
    final Color color =
        selected ? (dark ? palette.onBrandSoft : palette.brandInk) : palette.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(height / 2),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTypography.bodyStrong(context).copyWith(
                fontSize: 13.5,
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
