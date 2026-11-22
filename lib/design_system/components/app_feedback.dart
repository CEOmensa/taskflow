import 'package:flutter/material.dart';

import '../../core/constants/app_strings.dart';
import 'confirm_dialog.dart';

/// 统一交互反馈：所有「尚未开放」「演示模式」提示走同一个出口，
/// 避免每个页面各写一套 SnackBar。
class AppFeedback {
  const AppFeedback._();

  static void comingSoon(BuildContext context, {String? feature}) {
    final String text = feature == null
        ? AppStrings.comingSoon
        : '$feature：${AppStrings.comingSoon}';
    message(context, text);
  }

  static void demoOnly(BuildContext context) =>
      message(context, AppStrings.demoOnly);

  /// 本地写库失败。**只在真的没写进去时调用**——这是 R1 修复后的硬约束：
  /// 「失败提示」和「成功反馈」互斥，不允许同时出现。
  static void writeFailed(BuildContext context) =>
      message(context, AppStrings.writeFailed);

  static void message(BuildContext context, String text) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 删除类操作统一确认入口。
  static Future<bool?> confirmDelete(
    BuildContext context, {
    required String title,
    String? message,
  }) {
    return ConfirmDialog.show(
      context,
      title: '删除$title？',
      message: message ?? '删除后不可恢复，请确认是否继续。',
      confirmLabel: '删除',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
  }
}
