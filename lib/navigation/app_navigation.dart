import 'package:flutter/material.dart';

import '../app/app_config.dart';
import '../design_system/components/placeholder_page.dart';
import '../features/inbox/presentation/import_message_page.dart';
import '../features/inbox/presentation/processed_messages_page.dart';
import '../features/profile/presentation/settings_pages.dart';
import '../features/recycle/presentation/recycle_bin_page.dart';
import '../features/tasks/presentation/arrangement_detail_page.dart';
import '../features/tasks/presentation/task_detail_page.dart';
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
        final TaskDetailArgs? args = settings.arguments is TaskDetailArgs
            ? settings.arguments! as TaskDetailArgs
            : null;
        return _page<Object?>(
          TaskDetailPage(args: args),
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

      case AppRoutes.themeSettings:
        return _page<Object?>(const ThemeSettingsPage(), settings);

      case AppRoutes.about:
        return _page<void>(const AboutPage(), settings);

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
