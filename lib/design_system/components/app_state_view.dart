import 'package:flutter/material.dart';

import 'state_views.dart';

/// 页面状态枚举：正常 / 空 / 加载 / 错误。
enum AppViewState { normal, empty, loading, error }

/// 统一状态容器。
///
/// 项目一没有真实异步数据源，因此页面只在「无结果」时使用 empty；
/// loading / error 分支已实现，供后续 data 层接入时直接切换，
/// 不伪装成正在加载或假装能重试真实数据。
class AppStateView extends StatelessWidget {
  const AppStateView({
    super.key,
    required this.state,
    required this.child,
    this.emptyTitle = '暂无内容',
    this.emptyMessage,
    this.emptyActionLabel,
    this.onEmptyAction,
    this.loadingMessage = '正在加载…',
    this.errorMessage = '数据加载失败',
    this.onRetry,
  });

  final AppViewState state;
  final Widget child;
  final String emptyTitle;
  final String? emptyMessage;
  final String? emptyActionLabel;
  final VoidCallback? onEmptyAction;
  final String loadingMessage;
  final String errorMessage;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    switch (state) {
      case AppViewState.normal:
        return child;
      case AppViewState.empty:
        return EmptyState(
          title: emptyTitle,
          message: emptyMessage,
          actionLabel: emptyActionLabel,
          onAction: onEmptyAction,
          compact: true,
        );
      case AppViewState.loading:
        return LoadingView(message: loadingMessage);
      case AppViewState.error:
        return ErrorView(message: errorMessage, onRetry: onRetry);
    }
  }
}
