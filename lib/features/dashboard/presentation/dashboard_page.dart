import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/app_shell.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/focus_entry.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/data/demo_calendar_store.dart';
import '../../calendar/presentation/widgets/event_detail_sheet.dart';
import '../../inbox/data/demo_inbox_store.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../quick_add/presentation/quick_add_sheet.dart';
import '../../tasks/data/demo_task_store.dart';
import '../mock/dashboard_mock_data.dart';
import 'widgets/focus_section.dart';
import 'widgets/inbox_stat_card.dart';
import 'widgets/overview_grid.dart';
import 'widgets/quick_actions_panel.dart';
import 'widgets/today_progress_card.dart';

/// 工作台的第一屏：**概览**（策划案 2.1 / 三）。
///
/// 信息层次（从上到下）：
/// 1. 问候区
/// 2. 今日任务进度环
/// 3. 今日概览统计条
/// 4. 待处理消息统计
/// 5. **重点与今日安排**（V2.5 起由「重要事项 + 今日学习安排 + 今日待办」
///    三块合并而成）
/// 6. 快捷操作
///
/// V2.5 合并的理由：那三块回答的是同一个问题——「我现在该干什么」，
/// 却各占一屏、各有一套筛选。同一条任务会在「重要事项」和「今日待办」里
/// 各出现一次，任务和它派生出的日历事件也会各出现一次。合并后一条只出现
/// 一次，内部按「已逾期 → 今日 → 即将到来」分段。
///
/// 保留「今日概览」统计条：它给的是**原始计数**（几项待办、几天后考试），
/// 进度环给的是比例，两者不可互相替代。
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with TodayAwareMixin<DashboardPage> {
  /// 概览、任务页、日历共用同一份演示任务（[DemoTaskStore]）。
  /// 任何一处增删勾选，这里必须跟着刷新，否则两页数据互相矛盾。
  final DemoTaskStore _store = DemoTaskStore.instance;

  /// 消息统计与消息页共用同一份（[DemoInboxStore]）。
  final DemoInboxStore _inbox = DemoInboxStore.instance;

  /// 日历事件（考试 / 个人安排 / 学习计划 + 任务派生）。
  ///
  /// 首页也要订阅它：在快捷操作里加一场考试后，如果只订阅任务数据源，
  /// 「今日学习安排」还停在加之前的样子——用户会以为没添加成功。
  final DemoCalendarStore _calendar = DemoCalendarStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    _inbox.addListener(_onStoreChanged);
    _calendar.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _inbox.removeListener(_onStoreChanged);
    _calendar.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _switchTab(AppTab tab) => AppShellScope.maybeOf(context)?.onSwitchTab(tab);

  /// 切到工作台内部的某个 Tab（任务 / 消息）。
  ///
  /// 任务页与消息页不再是底部导航的独立栏目，所以「查看全部」这类入口
  /// 必须显式指定工作台的子 Tab，而不是简单换一个底部栏目。
  void _openWorkbench(WorkbenchTab tab, {InboxFilter? messageFilter}) =>
      AppShellScope.maybeOf(context)
          ?.openWorkbench(tab, messageFilter: messageFilter);

  /// 打开一条任务的详情页。
  ///
  /// 首页原来点「重要事项」和「今日待办」都只是切到任务 Tab，然后让用户
  /// 自己在整张列表里找那一条——列表一长，这等于没导航。现在直接进详情，
  /// 与任务页点卡片是**同一个页面、同一份数据源**。
  void _openTaskDetail(TaskItem task) {
    Navigator.of(context).pushNamed(
      AppRoutes.taskDetail,
      arguments: TaskDetailArgs(task: task),
    );
  }

  /// 点「重点与今日安排」的一行。
  ///
  /// 任务进详情页；考试 / 个人安排 / 学习计划打开事件详情面板（与日历页
  /// 点事件是同一个面板）。
  void _openFocusEntry(FocusEntry entry) {
    final String? taskId = entry.taskId;
    if (taskId != null) {
      final TaskItem? task = _store.byId(taskId);
      if (task != null) {
        _openTaskDetail(task);
        return;
      }
    }
    final String? eventId = entry.eventId;
    if (eventId != null) {
      final CalendarEvent? event = _calendar.eventById(eventId);
      if (event != null) {
        showEventDetailSheet(context, event);
        return;
      }
    }
    // 兜底：这一条在点之前被删掉了。退回任务列表，
    // 至少给个反馈，而不是「点了没反应」。
    _openWorkbench(WorkbenchTab.tasks);
  }

  /// 概览页也能勾选：勾选圆环已经画在行上了，点了没反应比没有更糟。
  ///
  /// 完成后这一行会**立刻从板块消失**（已完成的任务不进「重点与今日安排」），
  /// 所以下方必须同时给一条带「撤销」的提示——行没了却什么都不说，
  /// 用户会怀疑自己点掉了什么。
  void _toggleTask(String taskId) {
    _store.toggle(taskId);
    final TaskItem? latest = _store.byId(taskId);
    AppFeedback.message(
      context,
      latest != null && latest.isCompleted ? '已标记完成 · 演示数据不保存' : '已恢复为待完成',
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final DateTime currentTime = now;
    final DashboardSnapshot snapshot =
        DashboardMockData.snapshot(currentTime, _store.items);

    // 逾期条数：与任务页的「逾期」口径一致。只数今天这批任务里的过期项
    // （进度环说的是「今天的任务里有几项已经过了截止时间」）。
    final int overdueCount = snapshot.todayTasks
        .where((TaskItem t) => t.status(currentTime) == TaskStatus.overdue)
        .length;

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

          // ② 今日任务进度环
          TodayProgressCard(
            completed: snapshot.todayCompleted,
            pending: snapshot.todayPending,
            overdue: overdueCount,
            onTap: () => _openWorkbench(WorkbenchTab.tasks),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // 统计条：与进度环同一份聚合结果，给的是原始计数。
          const SectionHeader(
            title: '今日概览',
            subtitle: '一眼看清今天的节奏',
          ),
          const SizedBox(height: AppSpacing.m),
          OverviewGrid(
            snapshot: snapshot,
            onOpenTasks: () => _openWorkbench(WorkbenchTab.tasks),
            onOpenCalendar: () => _switchTab(AppTab.calendar),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ③ 重点与今日安排（V2.5：三块合并成一块）
          SectionHeader(
            title: '重点与今日安排',
            subtitle: snapshot.focusEntries.isEmpty
                ? '现在没有要赶的安排'
                : '先处理逾期，再看今天',
            actionLabel: '全部任务',
            onAction: () => _openWorkbench(WorkbenchTab.tasks),
          ),
          const SizedBox(height: AppSpacing.m),
          FocusSection(
            entries: snapshot.focusEntries,
            onTap: _openFocusEntry,
            onToggle: (FocusEntry entry) {
              final String? taskId = entry.taskId;
              if (taskId != null) {
                _toggleTask(taskId);
              }
            },
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ④ 待处理消息统计 → 跳消息 Tab 并自动应用「未处理」筛选
          InboxStatCard(
            pending: _inbox.countOf(InboxFilter.pending),
            review: _inbox.countOf(InboxFilter.review),
            analyzing: _inbox.countOf(InboxFilter.analyzing),
            duplicate: _inbox.countOf(InboxFilter.duplicate),
            converted: _inbox.countOf(InboxFilter.converted),
            onOpenFilter: (InboxFilter filter) => _openWorkbench(
              WorkbenchTab.messages,
              messageFilter: filter,
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ⑤ 快捷操作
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
                onTap: () => _openWorkbench(
                  WorkbenchTab.messages,
                  messageFilter: InboxFilter.pending,
                ),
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
