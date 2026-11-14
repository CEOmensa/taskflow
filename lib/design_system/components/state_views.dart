import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_buttons.dart';

/// 空数据状态：统一图标容器 + 标题 + 说明 + 可选操作。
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
              width: compact ? 56 : 72,
              height: compact ? 56 : 72,
              decoration: BoxDecoration(
                color: palette.brandSoft,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: Icon(
                icon,
                size: compact ? 26 : 32,
                color: palette.brand,
              ),
            ),
            SizedBox(height: compact ? AppSpacing.m : AppSpacing.l),
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTypography.cardTitle(context).copyWith(fontSize: 15),
            ),
            if (message != null) ...<Widget>[
              const SizedBox(height: AppSpacing.s),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: AppTypography.caption(context),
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

/// 加载状态。项目一没有真实异步数据，但后续数据层接入时可直接使用。
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.message = '正在加载…'});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: AppSpacing.m),
          Text(message, style: AppTypography.caption(context)),
        ],
      ),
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
