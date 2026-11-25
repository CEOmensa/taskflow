import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design_system/colors.dart';
import '../design_system/components/bottom_navigation.dart';
import '../features/ai_assistant/presentation/ai_assistant_page.dart';
import '../features/calendar/presentation/calendar_page.dart';
import '../features/profile/presentation/profile_page.dart';
import '../features/workbench/presentation/workbench_page.dart';
import '../shared/models/inbox_filter.dart';
import 'navigation_config.dart';

/// 让主页面可以请求「切到底部导航的第 N 栏」或「切到工作台内部的某个 Tab」，
/// 而不必把 Shell 的 State 层层传下去，也不需要第三方状态管理。
class AppShellScope extends InheritedWidget {
  const AppShellScope({
    super.key,
    required this.currentTab,
    required this.onSwitchTab,
    required this.openWorkbench,
    required super.child,
  });

  final AppTab currentTab;
  final ValueChanged<AppTab> onSwitchTab;

  /// 打开工作台并切到指定子 Tab；[messageFilter] 用于「待处理消息」这类
  /// 需要同时带上筛选条件的入口。
  final void Function(WorkbenchTab tab, {InboxFilter? messageFilter})
      openWorkbench;

  static AppShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppShellScope>();

  @override
  bool updateShouldNotify(AppShellScope oldWidget) =>
      oldWidget.currentTab != currentTab;
}

/// 主页面容器：唯一 Scaffold + 唯一底部导航。
///
/// - 四个一级栏目：工作台 / 日历 / AI 助手 / 我的（策划案第六章）。
///   工作台内部再分「清单 / 消息」两个 Tab（V2.10 合并概览后）。
/// - [IndexedStack] 让四个页面切换后仍保留各自的滚动位置、筛选条件、
///   搜索词与日历选中日期——这是"切回来还在原处"的实现基础。
/// - 切换时叠加一层 240ms 的「水平位移 + 淡入」过渡：位移方向跟随目标栏位
///   （往右边的栏目切 → 内容从右侧滑入，往左边切 → 从左侧滑入），
///   与规范第 19 节「共享轴」指向一致——**方向本身在表达层级关系**。
/// - 为什么不是完整的共享轴（旧页左移出 + 新页右移入）：那需要两页同时在场，
///   只能放弃 [IndexedStack]，代价是每个页面的状态在切换后全部丢失。
///   项目一的交互约定是"切回来还在原处"，优先级高于转场的完整度。
/// - [PopScope] 实现 Android 返回习惯：非工作台先回工作台，工作台内消息页
///   先回清单，最后才退出应用。清单是工作台的第一页，回到这里之后由外层
///   导航继续处理。
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.initialTab = AppTab.workbench});

  final AppTab initialTab;

  /// 底部栏目切换的过渡时长。
  ///
  /// 160ms 在 60Hz 屏幕上只有约 10 帧，配上 14dp 的位移，用户常常"没看见
  /// 页面换过"；240ms 约 14 帧，足够感知位移方向，又不会让人等。
  /// 公开成常量是为了让验收脚本与测试引用同一契约，而不是各处硬编码。
  static const Duration tabTransitionDuration = Duration(milliseconds: 240);

  /// 进入侧位移的起始距离（dp）。
  static const double tabEnterOffset = 14;

  /// 淡入区间下限。
  static const double tabMinOpacity = 0.90;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  late AppTab _current = widget.initialTab;

  /// 工作台需要接收「切到某个子 Tab」的指令，因此保留它的 State Key。
  final GlobalKey<WorkbenchPageState> _workbenchKey =
      GlobalKey<WorkbenchPageState>();

  /// 本次转场的进入方向：+1 = 从右侧滑入，-1 = 从左侧滑入。
  double _enterDx = 1;

  /// 0 → 1 的转场进度；不做无限循环，pumpAndSettle 可以正常收敛。
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: AppShell.tabTransitionDuration,
    value: 1,
  );

  late final CurvedAnimation _progress = CurvedAnimation(
    parent: _transition,
    curve: Curves.easeOutCubic,
  );

  late final Animation<double> _opacity = Tween<double>(
    begin: AppShell.tabMinOpacity,
    end: 1,
  ).animate(_progress);

  late final List<Widget> _pages = <Widget>[
    WorkbenchPage(key: _workbenchKey),
    const CalendarPage(),
    const AiAssistantPage(),
    const ProfilePage(),
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统在过渡播放到一半时打开「减少动画」（设置里直接切，不必杀进程）：
    // 立刻收敛到终态，而不是把剩下的一百多毫秒播完。
    if (context.reduceMotion && _transition.isAnimating) {
      _transition.value = 1;
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _transition.dispose();
    super.dispose();
  }

  void _switchTab(AppTab tab) {
    if (_current == tab) {
      return;
    }
    final double dir = tab.index > _current.index ? 1 : -1;
    // _enterDx 必须和 _current 在同一帧更新：AnimatedBuilder 每帧都读它，
    // 若在 setState 外面先改，动画途中会渲染出"新方向 + 旧页面"的一帧。
    setState(() {
      _enterDx = dir;
      _current = tab;
    });
    if (context.reduceMotion) {
      _transition.value = 1;
      return;
    }
    // from: 0 会先停掉正在跑的动画再复位，所以快速连点只是"从起点重新入场"。
    _transition.forward(from: 0);
  }

  /// 打开工作台的指定子 Tab。
  ///
  /// 先切底部栏目、再切子 Tab：IndexedStack 会一直保留工作台的状态，
  /// 所以 `currentState` 立刻可用，不需要等一帧。
  void _openWorkbench(WorkbenchTab tab, {InboxFilter? messageFilter}) {
    if (_current != AppTab.workbench) {
      _switchTab(AppTab.workbench);
    }
    _workbenchKey.currentState?.openTab(tab, messageFilter: messageFilter);
  }

  Future<void> _handleBack(bool didPop) async {
    if (didPop) {
      return;
    }
    if (_current != AppTab.workbench) {
      _switchTab(AppTab.workbench);
      return;
    }
    if (_workbenchKey.currentState?.handleBack() ?? false) {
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
        openWorkbench: _openWorkbench,
        child: Scaffold(
          backgroundColor: context.palette.background,
          // 淡入放在最外层、用 FadeTransition 而不是在 AnimatedBuilder 里
          // 构造 Opacity：动画帧只更新 RenderObject 的不透明度，不重建 widget。
          body: FadeTransition(
            opacity: _opacity,
            child: AnimatedBuilder(
              animation: _progress,
              builder: (BuildContext context, Widget? child) {
                final double remaining = 1 - _progress.value;
                return Transform.translate(
                  offset:
                      Offset(_enterDx * AppShell.tabEnterOffset * remaining, 0),
                  child: child,
                );
              },
              // child 缓存住：动画帧不重建 IndexedStack，也不重建页面。
              child: IndexedStack(
                index: _current.index,
                children: <Widget>[
                  for (int i = 0; i < _pages.length; i++)
                    // 非当前页禁用 Ticker，避免隐藏页的动画空转耗电，
                    // 也让 pumpAndSettle 在测试中可收敛。
                    TickerMode(
                      enabled: i == _current.index,
                      child: _pages[i],
                    ),
                ],
              ),
            ),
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
