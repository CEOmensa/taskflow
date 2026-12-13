import 'package:flutter/material.dart';

import '../app/app_config.dart';
import '../design_system/components/placeholder_page.dart';
import '../features/ai_local/presentation/ai_model_page.dart';
import '../features/inbox/presentation/import_message_page.dart';
import '../features/inbox/presentation/processed_messages_page.dart';
import '../features/about/presentation/open_source_licenses_page.dart';
import '../features/notifications/presentation/notification_settings_page.dart';
import '../features/profile/presentation/settings_pages.dart';
import '../features/recycle/presentation/recycle_bin_page.dart';
import '../features/tasks/presentation/arrangement_detail_page.dart';
import 'app_shell.dart';
import 'navigation_config.dart';

/// 统一路由表（Navigator 1.0）。
///
/// 项目规模小、路由数量少，命名路由 + 参数对象足够清晰可维护；
/// 后续模块增多时可平滑替换为 go_router，路由常量保持不变。
class AppNavigation {
  const AppNavigation._();

  static Route<dynamic>? onGenerateRoute(RouteSettings settings) {
    switch (settings.name) {
      case AppRoutes.shell:
        return _page<void>(const AppShell(), settings);

      case AppRoutes.placeholder:
        final PlaceholderArgs? args = settings.arguments is PlaceholderArgs
            ? settings.arguments! as PlaceholderArgs
            : null;
        return _page<void>(
          PlaceholderPage(
            title: args?.title ?? '功能占位',
            description: args?.description ?? AppConfig.placeholderMessage,
            icon: args?.icon ?? Icons.hourglass_top_rounded,
          ),
          settings,
        );

      case AppRoutes.taskDetail:
        // 项目二收口：旧「任务详情」路由统一改投安排详情页。
        // 旧页只有 TaskItem 快照，没有类型维度、也没有图片附件区；
        // 这里按稳定 ID 转发，保证 AI 助手等残留入口看到的是同一套详情。
        // 同时兼容两种参数对象，避免以后有人传错类型就掉进空白页。
        final String? id;
        if (settings.arguments is TaskDetailArgs) {
          id = (settings.arguments! as TaskDetailArgs).task.id;
        } else if (settings.arguments is ArrangementDetailArgs) {
          id = (settings.arguments! as ArrangementDetailArgs).id;
        } else {
          id = null;
        }
        return _page<Object?>(
          ArrangementDetailPage(
            args: id == null ? null : ArrangementDetailArgs(id: id),
          ),
          settings,
        );

      case AppRoutes.arrangementDetail:
        final ArrangementDetailArgs? args =
            settings.arguments is ArrangementDetailArgs
                ? settings.arguments! as ArrangementDetailArgs
                : null;
        return _page<Object?>(
          ArrangementDetailPage(args: args),
          settings,
        );

      case AppRoutes.importMessage:
        return _page<Object?>(const ImportMessagePage(), settings);

      case AppRoutes.processedMessages:
        return _page<Object?>(const ProcessedMessagesPage(), settings);

      case AppRoutes.recycleBin:
        return _page<Object?>(const RecycleBinPage(), settings);

      case AppRoutes.aiModel:
        // v2.19：本地模型管理。模型状态是进程级单例，从「我的」进和从
        // 助手页的错误提示进，看到的是同一份状态。
        return _page<Object?>(const AiModelPage(), settings);

      case AppRoutes.themeSettings:
        return _page<Object?>(const ThemeSettingsPage(), settings);

      case AppRoutes.about:
        return _page<void>(const AboutPage(), settings);

      case AppRoutes.openSourceLicenses:
        // llama.cpp 是 MIT：许可要求声明随副本一起分发。这一页就是
        // APK 里那份声明，不是给开发者看的 README。
        return _page<void>(const OpenSourceLicensesPage(), settings);

      case AppRoutes.notificationSettings:
        return _page<Object?>(
          const NotificationSettingsPage(),
          settings,
        );

      default:
        return null;
    }
  }

  static Route<dynamic>? onUnknownRoute(RouteSettings settings) {
    return _page<void>(
      PlaceholderPage(
        title: '页面不存在',
        description: '未找到路由：${settings.name ?? '未知'}',
        icon: Icons.error_outline_rounded,
      ),
      settings,
    );
  }

  static Route<T> _page<T>(Widget page, RouteSettings settings) =>
      MaterialPageRoute<T>(
        builder: (BuildContext context) => page,
        settings: settings,
      );
}
