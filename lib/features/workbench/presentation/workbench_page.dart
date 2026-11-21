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
import 'widgets/keep_alive_page.dart';

/// 工作台：三大功能的容器（策划案 2.1）。
///
/// 为什么把「概览 / 清单 / 消息」放进同一个页面而不是留在底部导航：
/// - 底部导航只该放**平级的四个大区**，清单和消息是工作台内部视角；
/// - 三个 Tab 共用一份演示数据，放一起切换更快，也不必每切一次都
///   重建一个页面。
///
/// **V2.7 B9：第二个 Tab 从「任务」改名为「清单」。**
/// 只改显示与语义，不改行为：仍然是 [TasksPage]，仍然在第 1 页。
/// 改名是因为 B4 起清单里三类平权（考试 / 任务 / 个人安排同屏），
/// 叫「任务」会让人以为考试和个人安排不在里面。**「任务」仍然是一类安排的
/// 类型名**，类型胶囊、卡片标签、详情页照旧写「任务」——这两件事别混。
///
/// **V2.5 起支持左右滑动切换**（真机反馈第 2 条）：
/// - 用 [PageView] 承载三页，左滑去右边、右滑回左边，首尾由 PageView
///   天然止住，不循环；
/// - 每页包一层 [KeepAlivePage]，切走不销毁——搜索词、筛选、滚动位置
///   都留在原处；
/// - 顶部胶囊与 `onPageChanged` 双向同步：手指滑完顶部立刻跟着变，
///   点胶囊则让页面滑过去。
///
/// **手势冲突是这里最需要小心的地方**：消息卡的左右滑（转为任务 / 删除）、
/// 任务卡的左滑删除都包在 [SwipeConfirmCard] 里，子级手势在竞技场里优先，
/// 所以滑卡片只会动卡片，不会把工作台翻页。这一点有专门的测试守着。
///
/// 状态类公开（`WorkbenchPageState`），是为了让外壳能在点「待处理消息」
/// 这类入口时直接指定 Tab 与筛选条件，而不必再引一套状态管理库。
class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({super.key});

  /// 点顶部胶囊时的滑动时长。
  ///
  /// 220ms 与收集箱卡片回弹同档：够看清是「滑过去」而不是「闪一下」，
  /// 又不至于让用户等。系统开启「减少动画」时直接跳页，不播这段位移。
  static const Duration tabSlideDuration = Duration(milliseconds: 220);

  @override
  WorkbenchPageState createState() => WorkbenchPageState();
}

class WorkbenchPageState extends State<WorkbenchPage> {
  int _index = 0;

  final PageController _pageController = PageController();

  WorkbenchTab get currentTab => WorkbenchTab.values[_index];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// 切到指定 Tab。
  ///
  /// [messageFilter] 是 V2.6 及以前「带着筛选条件跳进消息页」的遗留参数。
  /// V2.7 B3 起消息页只有「待处理 + 已处理汇总卡」两层，没有筛选 Chip 了，
  /// 这个参数**不再影响界面**；保留签名是为了不动概览、我的、外壳三处的
  /// 调用点（它们的入口语义在 B5 / B8 一起收口）。
  void openTab(WorkbenchTab tab, {InboxFilter? messageFilter}) {
    final int target = tab.index;
    if (_index == target) {
      return;
    }
    setState(() => _index = target);

    // 首帧之前 controller 还没 attach，此时只能先记下目标；
    // PageView 建好后会自动落在 initialPage（0），所以补一次跳转。
    if (!_pageController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(target);
        }
      });
      return;
    }
    // 工作台不在前台（从「我的 → 数据管理」或概览的统计格跳过来）时
    // 不能播动画：那一刻外层 [TickerMode] 还是关的，动画的 tick 不推进，
    // 页面会卡在原处——用户看到的是「点了、也切到工作台了，但还停在概览」。
    // 这种情况直接跳页，用户切过来时就已经在目标页上。
    if (context.reduceMotion || !TickerMode.valuesOf(context).enabled) {
      _pageController.jumpToPage(target);
      return;
    }
    _pageController.animateToPage(
      target,
      duration: WorkbenchPage.tabSlideDuration,
      curve: Curves.easeOutCubic,
    );
  }

  /// 手指滑完一页：把顶部选中态同步到**实际所在页**。
  ///
  /// 不做「忽略程序化跳转期间的中间页」这种优化：那会让「顶部」与
  /// 「用户看到的页面」在极短时间内不一致，而一致性比少闪一下重要。
  void _onPageChanged(int index) {
    if (_index == index) {
      return;
    }
    setState(() => _index = index);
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
                  PageView(
                    controller: _pageController,
                    onPageChanged: _onPageChanged,
                    children: <Widget>[
                      KeepAlivePage(
                        child: TickerMode(
                          enabled: _index == 0,
                          child: const DashboardPage(),
                        ),
                      ),
                      KeepAlivePage(
                        child: TickerMode(
                          enabled: _index == 1,
                          child: const TasksPage(embedded: true),
                        ),
                      ),
                      KeepAlivePage(
                        child: TickerMode(
                          enabled: _index == 2,
                          child: const InboxPage(embedded: true),
                        ),
                      ),
                    ],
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
