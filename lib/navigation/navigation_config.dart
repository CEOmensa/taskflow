import 'package:flutter/material.dart';

import '../core/constants/app_strings.dart';
import '../shared/models/task_item.dart';

/// 底部导航四个一级栏目（策划案第六章）。
///
/// 枚举顺序 == IndexedStack 子页顺序，不得随意调整。
/// 原来的「任务」「收集箱」不是一级菜单，而是工作台内部的 Tab——
/// 它们和「概览」曾经是同一件事的三个视角，拆成三个底部入口只会让导航栏拥挤、
/// 也让「打开应用先看今天」这件事变得不明确。V2.10 把概览并入清单后，
/// 工作台内部只剩「清单 / 消息」两个视角。
enum AppTab { workbench, calendar, aiAssistant, profile }

/// 工作台内部的两个 Tab（V2.10 起）。
///
/// **V2.10：独立的「概览」子页取消，只留「清单」「消息」。**
/// 概览里真正不可替代的只有「今日进度」，它已经挪到清单页顶部；「近期安排」
/// 本来就是清单的第二份列表，「快捷操作」与全局添加按钮 / 清单的添加入口
/// 重复，问候与头像属于展示和「我的」页入口。于是工作台从三页收敛成两页，
/// 默认进入清单——用户打开应用第一眼看到的是能直接操作的安排列表，
/// 而不是一个只能点进去的摘要页。
///
/// **第二个入口叫「清单」，不叫「任务」（V2.7 B9）。**
/// 清单页从 B4 起就是三类平权（考试 / 任务 / 个人安排同屏），把它叫「任务」
/// 会让用户以为考试不在里面；而「任务」本身仍然是一类安排的**类型名**，
/// 这个词在类型胶囊、类型标签、详情页里照旧使用。
///
/// 枚举名是 `checklist`：留着一个叫 tasks 的枚举值去渲染「清单」，
/// 下次改文案的人一定会把它改回去。
enum WorkbenchTab {
  checklist('清单'),
  messages('消息');

  const WorkbenchTab(this.label);

  final String label;
}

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
      tab: AppTab.workbench,
      label: AppStrings.workbench,
      icon: Icons.dashboard_outlined,
      activeIcon: Icons.dashboard_rounded,
    ),
    AppTabItem(
      tab: AppTab.calendar,
      label: AppStrings.calendar,
      icon: Icons.event_note_outlined,
      activeIcon: Icons.event_note_rounded,
    ),
    AppTabItem(
      tab: AppTab.aiAssistant,
      label: AppStrings.aiAssistant,
      // 选中态刻意用 `auto_awesome`（实心）而不是 `..._rounded`：
      // AI 页面里的助手头像也用 `auto_awesome_rounded`，两者同字形会让
      // `find.byIcon` 在测试与用户眼里都分不清「这是导航还是消息头像」。
      icon: Icons.auto_awesome_outlined,
      activeIcon: Icons.auto_awesome,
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
  static const String taskDetail = '/tasks/detail';
  static const String arrangementDetail = '/arrangements/detail';
  static const String importMessage = '/inbox/import';
  static const String processedMessages = '/inbox/processed';
  static const String themeSettings = '/settings/theme';
  static const String about = '/settings/about';

  /// 通知监听设置（项目五）。
  static const String notificationSettings = '/settings/notifications';
  static const String aiModel = '/ai/model';

  /// 开源许可与第三方声明（llama.cpp 的 MIT 要求应用内可见）。
  static const String openSourceLicenses = '/settings/licenses';
  static const String recycleBin = '/profile/recycle';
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

/// 路由参数：旧「任务详情」入口（**兼容用，V2.9.7 起不再单独渲染**）
///
/// 项目二收口后 `AppRoutes.taskDetail` 会按 `task.id` 转发到
/// `ArrangementDetailPage`，所以这份快照只用于取稳定 ID，不再用于画页面：
/// 三类安排的类型、时间、来源与图片附件一律按 ID 回中央 Store 取最新值。
/// 新入口请直接用 [ArrangementDetailArgs]，不要再构造这个参数类。
/// 这里的 [task] 快照只用来取稳定 ID；时间与状态一律由
/// [ArrangementDetailPage] 按当前时刻从 Store 重新计算。
class TaskDetailArgs {
  const TaskDetailArgs({required this.task});

  final TaskItem task;
}

/// 路由参数：安排详情页（B4，三类通用）。
///
/// 只传 id，不传整条记录：页面自己去中央 Store 取最新值。
/// 传快照会带来一个已知的坑——安排被删掉后页面还在拿旧副本画，
/// 用户看到一条「已经不存在」的安排，点删除才发现没反应。
class ArrangementDetailArgs {
  const ArrangementDetailArgs({required this.id});

  final String id;
}
