import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_theme.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';

/// 五个主页面共用的页面骨架。
///
/// 重要：这里 **不创建 Scaffold、也不创建底部导航**。
/// 整个 App 只有一个 Scaffold 和一个底部导航（由 AppShell 提供），
/// 主页面以 IndexedStack 子页形式挂进去，因此不会出现重复导航栏、
/// 嵌套 Scaffold 导致的键盘 / SnackBar 冲突。
///
/// 骨架负责：状态栏样式、SafeArea（刘海屏 / 系统栏）、统一标题区、
/// 宽屏限宽居中、以及把剩余空间交给页面自己的可滚动 body。
class AppScaffold extends StatelessWidget {
  const AppScaffold({
    super.key,
    required this.body,
    this.title,
    this.subtitle,
    this.trailing,
    this.showHeader = true,
    this.useSafeArea = true,
    this.dismissKeyboardOnTap = true,
    this.horizontalPadding = AppSpacing.page,
  });

  final Widget body;
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final bool showHeader;
  final bool useSafeArea;

  /// 点击空白区域收起键盘（规范第 21 节）。
  ///
  /// 用 translucent 的 [GestureDetector] 兜底：点在按钮 / 卡片上时，
  /// 内层的点击手势优先赢得竞技场，不会误触收起；只有点在真正的空白处
  /// 才会收起键盘。
  final bool dismissKeyboardOnTap;

  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Widget content = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth > AppSpacing.maxContentWidth
            ? AppSpacing.maxContentWidth
            : constraints.maxWidth;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (showHeader && title != null) ...<Widget>[
                    const SizedBox(height: AppSpacing.l),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                title!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.pageTitle(context),
                              ),
                              if (subtitle != null) ...<Widget>[
                                const SizedBox(height: 3),
                                Text(
                                  subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.caption(context),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (trailing != null) ...<Widget>[
                          const SizedBox(width: AppSpacing.s),
                          trailing!,
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                  ],
                  Expanded(child: body),
                ],
              ),
            ),
          ),
        );
      },
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.overlayStyle(Theme.of(context).brightness),
      child: ColoredBox(
        color: palette.background,
        child: useSafeArea
            ? SafeArea(bottom: false, child: _withKeyboardDismiss(context, content))
            : _withKeyboardDismiss(context, content),
      ),
    );
  }

  Widget _withKeyboardDismiss(BuildContext context, Widget child) {
    if (!dismissKeyboardOnTap) {
      return child;
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: child,
    );
  }
}
