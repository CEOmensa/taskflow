import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_buttons.dart';

/// 空数据状态：统一图标容器 + 标题 + 说明 + 可选操作。
///
/// 依据《设计规范》第 16 节：居中一张浅色 120×120 图标，主标题 16sp，
/// 辅助文字 14sp。
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? AppSpacing.l : AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: compact ? 72 : 120,
              height: compact ? 72 : 120,
              decoration: BoxDecoration(
                color: palette.brandSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: compact ? 32 : 56,
                color: palette.brand,
              ),
            ),
            SizedBox(height: compact ? AppSpacing.m : AppSpacing.l),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTypography.cardTitle(context),
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: AppSpacing.s),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppTypography.body(context).copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...<Widget>[
              const SizedBox(height: AppSpacing.l),
              SizedBox(
                width: 180,
                child: SecondaryButton(
                  label: actionLabel!,
                  onPressed: onAction,
                  height: AppSpacing.smallButtonHeight,
                  icon: Icons.refresh_rounded,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 加载状态：骨架屏（Skeleton）闪烁动画，禁止全屏居中转圈（规范第 16 节）。
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.lines = 3});

  final int lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: List<Widget>.generate(lines, (int i) {
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.m),
          child: _SkeletonBlock(height: i == 0 ? 24 : 14),
        );
      }),
    );
  }
}

/// 单个骨架块：灰底 + 呼吸闪烁。
class _SkeletonBlock extends StatefulWidget {
  const _SkeletonBlock({required this.height});

  final double height;

  @override
  State<_SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<_SkeletonBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
    value: 0.5,
  );

  bool _animating = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统开启「减少动画」时不呼吸闪烁，只显示静态灰块（规范第 21 节）。
    final bool reduce = context.reduceMotion;
    if (reduce && _animating) {
      _controller.stop();
      _animating = false;
    } else if (!reduce && !_animating) {
      _controller.repeat(reverse: true);
      _animating = true;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    if (context.reduceMotion) {
      return Container(
        height: widget.height,
        decoration: BoxDecoration(
          color: palette.divider,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        final Color color =
            Color.lerp(palette.divider, palette.surfaceAlt, _controller.value)!;
        return Container(
          height: widget.height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        );
      },
    );
  }
}

/// 错误状态：支持重试回调。
class ErrorView extends StatelessWidget {
  const ErrorView({
    super.key,
    required this.message,
    this.onRetry,
  });

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline_rounded,
      title: '出了点问题',
      message: message,
      actionLabel: onRetry == null ? null : '重试',
      onAction: onRetry,
    );
  }
}
