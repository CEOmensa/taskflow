import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design_system/colors.dart';
import '../design_system/components/bottom_navigation.dart';
import '../features/calendar/presentation/calendar_page.dart';
import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/inbox/presentation/inbox_page.dart';
import '../features/profile/presentation/profile_page.dart';
import '../features/tasks/presentation/tasks_page.dart';
import 'navigation_config.dart';

/// 让主页面可以请求「切换到底部导航的第 N 栏」，
/// 而不必把 Shell 的 State 层层传下去，也不需要第三方状态管理。
class AppShellScope extends InheritedWidget {
  const AppShellScope({
    super.key,
    required this.currentTab,
    required this.onSwitchTab,
    required super.child,
  });

  final AppTab currentTab;
  final ValueChanged<AppTab> onSwitchTab;

  static AppShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppShellScope>();

  @override
  bool updateShouldNotify(AppShellScope oldWidget) =>
      oldWidget.currentTab != currentTab;
}

/// 主页面容器：唯一 Scaffold + 唯一底部导航。
///
/// - [IndexedStack] 让五个页面切换后仍保留各自的滚动位置与筛选状态。
/// - [PopScope] 实现 Android 返回习惯：非首页先回首页，首页再按则退出应用。
/// - 子页面（详情 / 表单 / 设置）由 Navigator 压栈覆盖，不带底部导航。
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.initialTab = AppTab.dashboard});

  final AppTab initialTab;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late AppTab _current = widget.initialTab;

  void _switchTab(AppTab tab) {
    if (_current == tab) {
      return;
    }
    setState(() => _current = tab);
  }

  Future<void> _handleBack(bool didPop) async {
    if (didPop) {
      return;
    }
    if (_current != AppTab.dashboard) {
      _switchTab(AppTab.dashboard);
      return;
    }
    final NavigatorState? navigator = AppNavigator.rootKey.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
    } else {
      await SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) =>
          _handleBack(didPop),
      child: AppShellScope(
        currentTab: _current,
        onSwitchTab: _switchTab,
        child: Scaffold(
          backgroundColor: context.palette.background,
          body: IndexedStack(
            index: _current.index,
            children: const <Widget>[
              DashboardPage(),
              CalendarPage(),
              InboxPage(),
              TasksPage(),
              ProfilePage(),
            ],
          ),
          bottomNavigationBar: AppBottomNavigation(
            currentIndex: _current.index,
            onTap: (int index) => _switchTab(AppTabs.fromIndex(index)),
          ),
        ),
      ),
    );
  }
}
