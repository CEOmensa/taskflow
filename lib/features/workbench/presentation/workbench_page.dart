import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/segmented_control.dart';
import '../../../design_system/spacing.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../dashboard/presentation/dashboard_page.dart';
import '../../inbox/presentation/inbox_page.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../tasks/presentation/tasks_page.dart';

/// 工作台：三大功能的容器（策划案 2.1）。
///
/// 为什么把「概览 / 任务 / 消息」放进同一个页面而不是留在底部导航：
/// - 底部导航只该放**平级的四个大区**，任务和消息是工作台内部视角；
/// - 三个 Tab 共用一份演示数据，放一起切换更快，也不必每切一次都
///   重建一个页面；
/// - [IndexedStack] 保留各自的滚动位置、筛选条件、搜索词——切回来还在原处。
///
/// 状态类公开（`WorkbenchPageState`），是为了让外壳能在点「待处理消息」
/// 这类入口时直接指定 Tab 与筛选条件，而不必再引一套状态管理库。
class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({super.key});

  @override
  WorkbenchPageState createState() => WorkbenchPageState();
}

class WorkbenchPageState extends State<WorkbenchPage>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  /// 消息 Tab 的筛选条件。
  ///
  /// 提到这一层是因为「概览 → 待处理消息 → 消息 Tab」需要**带着筛选条件**
  /// 跳过去（策划案 2.1-B-4）。筛选本身仍然由消息页读写，这里只是持有它，
  /// 保证跨 Tab 传参不需要重建页面、也不会丢状态。
  final ValueNotifier<InboxFilter> _messageFilter =
      ValueNotifier<InboxFilter>(InboxFilter.all);

  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );

  WorkbenchTab get currentTab => WorkbenchTab.values[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.reduceMotion && _fade.isAnimating) {
      _fade.value = 1;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _messageFilter.dispose();
    super.dispose();
  }

  /// 切到指定 Tab；[messageFilter] 非空时同时改消息筛选条件。
  void openTab(WorkbenchTab tab, {InboxFilter? messageFilter}) {
    if (messageFilter != null) {
      _messageFilter.value = messageFilter;
    }
    if (_index == tab.index) {
      // 已经在这个 Tab：筛选条件可能变了，也要重建一次。
      if (messageFilter != null) {
        setState(() {});
      }
      return;
    }
    setState(() => _index = tab.index);
    if (context.reduceMotion) {
      _fade.value = 1;
    } else {
      _fade.forward(from: 0);
    }
  }

  /// 处理 Android 返回键：工作台内部非「概览」时先回概览。
  /// 返回 true 表示这次返回已被消费。
  bool handleBack() {
    if (_index == 0) {
      return false;
    }
    openTab(WorkbenchTab.overview);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ColoredBox(
      color: palette.background,
      child: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.page,
                AppSpacing.s,
                AppSpacing.page,
                AppSpacing.m,
              ),
              child: AppSegmentedControl(
                labels: <String>[
                  for (final WorkbenchTab tab in WorkbenchTab.values) tab.label,
                ],
                selectedIndex: _index,
                onChanged: (int index) => openTab(WorkbenchTab.values[index]),
              ),
            ),
            Expanded(
              child: Stack(
                children: <Widget>[
                  FadeTransition(
                    opacity: Tween<double>(begin: 0.88, end: 1).animate(
                      CurvedAnimation(parent: _fade, curve: Curves.easeOut),
                    ),
                    child: IndexedStack(
                      index: _index,
                      children: <Widget>[
                        TickerMode(
                          enabled: _index == 0,
                          child: const DashboardPage(),
                        ),
                        TickerMode(
                          enabled: _index == 1,
                          child: const TasksPage(embedded: true),
                        ),
                        TickerMode(
                          enabled: _index == 2,
                          child: InboxPage(
                            embedded: true,
                            filterNotifier: _messageFilter,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // 快速添加：三个 Tab 都在同一个位置，符合「全局动作」的定位。
                  const Positioned(
                    right: AppSpacing.page,
                    bottom: AppSpacing.xl,
                    child: QuickAddFab(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
