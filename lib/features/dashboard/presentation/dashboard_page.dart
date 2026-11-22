import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/app_shell.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../quick_add/presentation/quick_add_sheet.dart';
import '../../tasks/presentation/widgets/arrangement_completion_motion.dart';
import 'recent_arrangements.dart';
import 'widgets/quick_actions_panel.dart';
import 'widgets/recent_arrangements_section.dart';
import 'widgets/today_progress_card.dart';

/// 工作台的第一屏：**概览**（V2.7 B5 重做）。
///
/// ## 数据源换了什么（B5 的核心）
///
/// B4 之前概览读 `DemoTaskStore.items` + `DemoCalendarStore.events`，再在
/// `DashboardMockData` 里拼成一份 `FocusEntry` 列表。那是三个数据源各切一块
/// 再粘起来：考试来自日历、任务来自清单、AI 建议混在里面，而且**同一条安排
/// 可能重复出现**。
///
/// B5 起概览只读一处：[ArrangementStore.confirmedArrangements]
/// （= active 且不是未确认的 AI 建议）。于是：
/// - 考试、任务、个人安排三类在概览里**平权**出现；
/// - 概览、清单、日历、消息看的是同一条记录，改一处四处同步；
/// - 不再有「按标题猜类型」「拿 TaskItem 反推考试」这类间接路径。
///
/// ## 页面结构
///
/// 1. 问候区
/// 2. 今日进度环（三类一起算）
/// 3. **近期安排**（唯一一个安排列表，五组）
/// 4. 快捷操作
///
/// 原来的「今日概览」统计条与「待处理消息」统计卡在 B5 删除：前者是四个
/// 只用于跳转筛选的数字（今日待办 / 已完成 / 今日日程 / 最近考试），
/// 后者是「未处理」类统计。它们和「近期安排」回答的是同一个问题，
/// 留着只会让首页变成长短不一的卡片拼盘。
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with TodayAwareMixin<DashboardPage>, TickerProviderStateMixin {
  /// **唯一数据源**：正式安排（active 三类，不含未确认的 AI 建议）。
  final ArrangementStore _store = ArrangementStore.instance;

  /// 完成动效：与清单页共用同一份实现（时序、曲线、撤销行为一致）。
  late final ArrangementCompletionMotion<RecentGroup> _motion;

  @override
  void initState() {
    super.initState();
    // 消息页转安排、清单页改时间、日历拖动、详情页删除，全都会写这个 store；
    // 订阅一处，概览自然跟着变。
    _store.addListener(_onStoreChanged);
    _motion = ArrangementCompletionMotion<RecentGroup>(
      vsync: this,
      store: _store,
      onFeedback: _showCompletionSnack,
    )..addListener(_onMotionChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _motion.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) {
      return;
    }
    // 别处改了完成状态时，把对不上的「停留卡片」丢掉，避免界面说假话。
    _motion.reconcile();
    setState(() {});
  }

  void _onMotionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  List<Arrangement> get _items => _store.confirmedArrangements;

  void _switchTab(AppTab tab) => AppShellScope.maybeOf(context)?.onSwitchTab(tab);

  void _openWorkbench(WorkbenchTab tab) =>
      AppShellScope.maybeOf(context)?.openWorkbench(tab);

  /// 点一条安排：进**统一**安排详情页（三类同一个页面、同一条数据）。
  ///
  /// 只传 id，不传整条记录：详情页要用打开那一刻的最新值，
  /// 传快照会让用户看到已经被别处改过的旧数据。
  void _openDetail(Arrangement arrangement) {
    Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: arrangement.id),
    );
  }

  /// 概览里勾完成：与清单页同一套动效、同一套撤销。
  ///
  /// 本页只负责算「切换前它在哪一组、第几个、后面跟着谁」，剩下交给
  /// [ArrangementCompletionMotion]——分组规则是概览自己的事（五组）。
  void _toggle(Arrangement arrangement) {
    final Map<RecentGroup, List<Arrangement>> groups =
        groupRecentArrangements(_items, now);
    RecentGroup? group;
    int index = 0;
    String? nextId;
    for (final RecentGroup candidate in RecentGroup.values) {
      final List<Arrangement> bucket = groups[candidate]!;
      final int at = bucket.indexWhere((Arrangement a) => a.id == arrangement.id);
      if (at >= 0) {
        group = candidate;
        index = at;
        nextId = at + 1 < bucket.length ? bucket[at + 1].id : null;
        break;
      }
    }
    unawaited(_motion.toggle(
      arrangement,
      // 找不到落点（理论上不会发生：卡片就是从这些分组里画出来的）
      // 时退回直接改状态，不硬塞一个假位置。
      group: group ?? RecentGroup.today,
      index: index,
      nextId: nextId,
      reduceMotion: context.reduceMotion || group == null,
    ));
  }

  /// 完成反馈：短句 + 4 秒内可撤销（撤销动作由共享动效层给）。
  void _showCompletionSnack(String message, VoidCallback? onUndo) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        // 带 action 的 SnackBar 默认 persist = true，不显式关掉会一直挂着。
        persist: false,
        action: onUndo == null
            ? null
            : SnackBarAction(label: '撤销', onPressed: onUndo),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final DateTime currentTime = now;

    final List<Arrangement> items = _items;
    // 停留中的卡片已经不符合分组条件（勾完就不再是「今天」），但它还得
    // 留在屏幕上把动画播完，所以先按 id 排掉、稍后再插回原组。
    final Map<RecentGroup, List<Arrangement>> groups = groupRecentArrangements(
      items.where((Arrangement a) => !_motion.contains(a.id)),
      currentTime,
    );
    _motion.insertGhosts(groups);

    final ({int completed, int pending, int overdue}) progress =
        todayProgress(items, currentTime);
    final bool hasAny = groups.values
        .any((List<Arrangement> bucket) => bucket.isNotEmpty);

    return AppScaffold(
      showHeader: false,
      useSafeArea: false,
      // 底部的 96 是给右下角快速添加按钮留的位置：列表最后一条不能被压住。
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: <Widget>[
          const SizedBox(height: AppSpacing.l),

          // ① 问候区
          _buildGreetingHeader(context, currentTime, palette),
          const SizedBox(height: AppSpacing.sectionGap),

          // ② 今日进度（三类一起算：考试、任务、个人安排都有「今天」）
          TodayProgressCard(
            completed: progress.completed,
            pending: progress.pending,
            overdue: progress.overdue,
            onTap: () => _openWorkbench(WorkbenchTab.checklist),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ③ 近期安排：唯一一个安排列表，三类混排、五组
          SectionHeader(
            title: '近期安排',
            subtitle: hasAny ? '先处理逾期，再看今天' : '现在没有要赶的安排',
            actionLabel: '全部安排',
            onAction: () => _openWorkbench(WorkbenchTab.checklist),
          ),
          const SizedBox(height: AppSpacing.m),
          RecentArrangementsSection(
            groups: groups,
            motion: _motion,
            now: currentTime,
            onTap: _openDetail,
            onToggle: _toggle,
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ④ 快捷操作
          const SectionHeader(title: '快捷操作', subtitle: '常用动作一步到位'),
          const SizedBox(height: AppSpacing.m),
          // 四项对齐策划案 2.1：添加任务 / 添加考试 / 个人安排 / 导入消息。
          // 前三个直接带着类型打开同一个面板（不用进去再点一次胶囊），
          // 第四个跳到消息页——那里才有导入入口。
          QuickActionsPanel(
            actions: <QuickAction>[
              QuickAction(
                icon: Icons.add_task_rounded,
                label: '添加任务',
                onTap: () => openQuickAdd(context),
              ),
              QuickAction(
                icon: Icons.quiz_outlined,
                label: '添加考试',
                onTap: () => openQuickAdd(context, kind: QuickAddKind.exam),
              ),
              QuickAction(
                icon: Icons.calendar_month_outlined,
                label: '个人安排',
                onTap: () => openQuickAdd(context, kind: QuickAddKind.personal),
              ),
              QuickAction(
                icon: Icons.mark_email_unread_outlined,
                label: '导入消息',
                onTap: () => _openWorkbench(WorkbenchTab.messages),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Center(
            child: Text(
              'TaskFlow Offline ${AppConfig.version} · ${AppConfig.demoHint}',
              textAlign: TextAlign.center,
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGreetingHeader(
    BuildContext context,
    DateTime currentTime,
    AppPalette palette,
  ) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 左侧大标题「早安，文硕」+ 下方小字日期
              Text(
                AppDateUtils.greeting(currentTime),
                maxLines: 2,
                style: AppTypography.pageTitle(context),
              ),
              const SizedBox(height: 4),
              Text(
                '${currentTime.year}年 ${AppDateUtils.dayLabel(currentTime)}',
                style: AppTypography.caption(context),
              ),
            ],
          ),
        ),
        // 右侧头像（我的页面快捷入口）
        Semantics(
          button: true,
          label: '进入我的页面',
          child: InkResponse(
            onTap: () => _switchTab(AppTab.profile),
            radius: 30,
            child: Container(
              width: AppSpacing.avatar + 8,
              height: AppSpacing.avatar + 8,
              decoration: BoxDecoration(
                color: palette.brandSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.person_rounded,
                size: 22,
                color: palette.brandInk,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
