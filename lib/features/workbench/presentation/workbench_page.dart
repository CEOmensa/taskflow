import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/segmented_control.dart';
import '../../../design_system/spacing.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../inbox/presentation/inbox_page.dart' show InboxPage, inboxBatchMode;
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../tasks/presentation/tasks_page.dart'
    show TasksPage, checklistBatchMode;
import 'widgets/keep_alive_page.dart';

/// 工作台：两个功能的容器（V2.10 起）。
///
/// 为什么把「清单 / 消息」放进同一个页面而不是留在底部导航：
/// - 底部导航只该放**平级的四个大区**，清单和消息是工作台内部视角；
/// - 两个 Tab 共用一份数据，放一起切换更快，也不必每切一次都重建页面。
///
/// **V2.10：独立的「概览」子页取消，默认进入「清单」。**
/// 概览独有的「今日进度」已经搬到清单页顶部（紧凑样式，复用同一套
/// [todayProgress] 口径）；「近期安排」与清单重复，「快捷操作」与全局添加
/// 按钮 / 清单的「添加安排」重复，问候和头像则由「我的」承担。现在打开
/// 工作台第一眼就是能直接勾选、编辑、搜索的安排列表。
///
/// **V2.7 B9：第二个 Tab 从「任务」改名为「清单」。**
/// 只改显示与语义，不改行为：仍然是 [TasksPage]。改名是因为 B4 起清单里
/// 三类平权（考试 / 任务 / 个人安排同屏），叫「任务」会让人以为考试和个人
/// 安排不在里面。**「任务」仍然是一类安排的类型名**，类型胶囊、卡片标签、
/// 详情页照旧写「任务」——这两件事别混。
///
/// **V2.5 起支持左右滑动切换**（真机反馈第 2 条）：
/// - 用 [PageView] 承载两页，左滑去消息、右滑回清单，首尾由 PageView
///   天然止住，不循环；
/// - 每页包一层 [KeepAlivePage]，切走不销毁——搜索词、筛选、滚动位置
///   都留在原处；
/// - 顶部胶囊与 `onPageChanged` 双向同步：手指滑完顶部立刻跟着变，
///   点胶囊则让页面滑过去。
///
/// **手势冲突是这里最需要小心的地方**：消息卡的左右滑（转为任务 / 删除）、
/// 清单卡的左滑删除都包在 [SwipeConfirmCard] 里，子级手势在竞技场里优先，
/// 所以滑卡片只会动卡片，不会把工作台翻页。这一点有专门的测试守着。
///
/// 状态类公开（`WorkbenchPageState`），是为了让外壳能在点「待处理消息」
/// 这类入口时直接指定 Tab，而不必再引一套状态管理库。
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
  /// 默认页 = 清单（枚举第 0 个）。用户打开工作台先看到可操作的列表。
  int _index = 0;

  final PageController _pageController = PageController();

  WorkbenchTab get currentTab => WorkbenchTab.values[_index];

  @override
  void initState() {
    super.initState();
    // 两个内部页各自有批量操作条（清单的批量完成/删除、消息的批量删除），
    // 批量条固定在页面底部，右下角的全局快速添加按钮必须给它让位。
    //
    // 批量状态在子页里（TasksPage / InboxPage），通知器是模块级单例，
    // 所以本页要**分别**监听两个：少监听一个，那一页的 FAB 就不会让位。
    checklistBatchMode.addListener(_onBatchModeChanged);
    inboxBatchMode.addListener(_onBatchModeChanged);
  }

  void _onBatchModeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    checklistBatchMode.removeListener(_onBatchModeChanged);
    inboxBatchMode.removeListener(_onBatchModeChanged);
    _pageController.dispose();
    super.dispose();
  }

  /// 切到指定 Tab。
  ///
  /// [messageFilter] 是 V2.6 及以前「带着筛选条件跳进消息页」的遗留参数。
  /// V2.7 B3 起消息页只有「待处理 + 已处理汇总卡」两层，没有筛选 Chip 了，
  /// 这个参数**不再影响界面**；保留签名是为了不动「我的」与外壳两处的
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
    // 工作台不在前台（从「我的 → 数据管理」跳过来）时不能播动画：
    // 那一刻外层 [TickerMode] 还是关的，动画的 tick 不推进，
    // 页面会卡在原处——用户看到的是「点了、也切到工作台了，但还停在清单」。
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

  /// 处理 Android 返回键：在消息页先回清单。
  /// 返回 true 表示这次返回已被消费。
  ///
  /// 清单是工作台的第一页（也是默认页），回到清单之外没有「更上一层」，
  /// 所以返回 false，交回外壳按原有逻辑处理（切回工作台 / 退出应用）。
  bool handleBack() {
    if (_index == 0) {
      return false;
    }
    openTab(WorkbenchTab.checklist);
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
                          child: const TasksPage(embedded: true),
                        ),
                      ),
                      KeepAlivePage(
                        child: TickerMode(
                          enabled: _index == 1,
                          child: const InboxPage(embedded: true),
                        ),
                      ),
                    ],
                  ),
                  // 快速添加：两个 Tab 都在同一个位置，符合「全局动作」的定位。
                  // 项目三：清单进入批量模式时隐藏，给底部批量操作条让位
                  // （指令第六节 7：不遮挡 FAB / 批量条 / 末卡）。
                  // 消息页的批量删除同理：批量条固定在底部，FAB 让位。
                  if (!((_index == 0 && checklistBatchMode.value) ||
                      (_index == 1 && inboxBatchMode.value)))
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
