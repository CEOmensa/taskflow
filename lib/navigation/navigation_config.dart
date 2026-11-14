import 'package:flutter/material.dart';

import '../core/constants/app_strings.dart';
import '../shared/models/task_item.dart';

/// 底部导航五个栏目。枚举顺序 == IndexedStack 子页顺序，不得随意调整。
enum AppTab { dashboard, calendar, inbox, tasks, profile }

class AppTabItem {
  const AppTabItem({
    required this.tab,
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final AppTab tab;
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

class AppTabs {
  const AppTabs._();

  static const List<AppTabItem> items = <AppTabItem>[
    AppTabItem(
      tab: AppTab.dashboard,
      label: AppStrings.dashboard,
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
    ),
    AppTabItem(
      tab: AppTab.calendar,
      label: AppStrings.calendar,
      icon: Icons.event_note_outlined,
      activeIcon: Icons.event_note_rounded,
    ),
    AppTabItem(
      tab: AppTab.inbox,
      label: AppStrings.inbox,
      icon: Icons.inbox_outlined,
      activeIcon: Icons.inbox_rounded,
    ),
    AppTabItem(
      tab: AppTab.tasks,
      label: AppStrings.tasks,
      icon: Icons.assignment_outlined,
      activeIcon: Icons.assignment_rounded,
    ),
    AppTabItem(
      tab: AppTab.profile,
      label: AppStrings.profile,
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
    ),
  ];

  static AppTab fromIndex(int index) => items[index.clamp(0, items.length - 1)].tab;
}

/// 命名路由常量：所有子页面跳转统一走这里，避免散落的条件判断。
class AppRoutes {
  const AppRoutes._();

  static const String shell = '/';
  static const String placeholder = '/placeholder';
  static const String taskForm = '/tasks/form';
  static const String taskDetail = '/tasks/detail';
  static const String importMessage = '/inbox/import';
  static const String themeSettings = '/settings/theme';
  static const String about = '/settings/about';
}

/// 全局 Navigator key。放在配置层，避免 AppShell 与路由表互相 import。
class AppNavigator {
  const AppNavigator._();

  static final GlobalKey<NavigatorState> rootKey =
      GlobalKey<NavigatorState>();
}

/// 路由参数：占位页
class PlaceholderArgs {
  const PlaceholderArgs({
    required this.title,
    this.description,
    this.icon,
  });

  final String title;
  final String? description;
  final IconData? icon;
}

/// 路由参数：任务详情占位页
class TaskDetailArgs {
  const TaskDetailArgs({required this.task, required this.now});

  final TaskItem task;
  final DateTime now;
}
