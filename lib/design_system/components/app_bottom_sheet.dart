import 'dart:ui' show FlutterView;

import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 统一底部弹出面板。
///
/// `isScrollControlled` + viewInsets 处理：弹起键盘时内容不会被遮住。
class AppBottomSheet extends StatelessWidget {
  const AppBottomSheet({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    required Widget child,
    String? subtitle,
  }) {
    // 面板高度上限：屏幕高度减掉状态栏，再留 12dp 呼吸位。
    //
    // 为什么必须给上限：内容一旦长到接近整屏（V2.3 加了「备注」和几行口径说明
    // 之后就长到了），`isScrollControlled` 会让它一直顶到屏幕最上面，
    // 标题被状态栏压住——实机截图里「添加任务」直接钻进状态栏里。
    // 有了上限，内容超出就在面板内部滚动，标题永远在状态栏下面。
    //
    // 状态栏高度从 `View.padding` 取：调用方的 context 往往在 SafeArea 里，
    // 那里 `MediaQuery.padding` 已经被消费成 0，连 `viewPadding` 也可能被
    // 上游 `removePadding` 一并抹掉；只有原始 View 的 padding 是准的。
    final MediaQueryData? media = MediaQuery.maybeOf(context);
    final FlutterView? view = View.maybeOf(context);
    final double topInset = view == null || view.devicePixelRatio == 0
        ? 0
        : view.padding.top / view.devicePixelRatio;
    final double? maxHeight =
        media == null ? null : media.size.height - topInset - 12;
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      constraints: maxHeight == null
          ? null
          : BoxConstraints(maxHeight: maxHeight),
      builder: (BuildContext sheetContext) => AppBottomSheet(
        title: title,
        subtitle: subtitle,
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadius.sheetBorder,
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.xl,
            AppSpacing.s,
            AppSpacing.xl,
            AppSpacing.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.divider,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.l),
              Text(title, style: AppTypography.sectionTitle(context)),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: AppSpacing.xs),
                Text(subtitle!, style: AppTypography.caption(context)),
              ],
              const SizedBox(height: AppSpacing.l),
              Flexible(
                child: SingleChildScrollView(child: child),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
