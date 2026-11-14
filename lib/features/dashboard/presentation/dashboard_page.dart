import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/app_shell.dart';
import '../../../navigation/navigation_config.dart';
import '../mock/dashboard_mock_data.dart';
import 'widgets/course_list.dart';
import 'widgets/highlight_list.dart';
import 'widgets/overview_grid.dart';
import 'widgets/quick_actions.dart';

/// 首页：打开 App 后第一时间看清「今天要做什么」。
///
/// 信息层次：品牌/问候 → 今日概览 → 重要事项 → 今日课程 → 快捷操作。
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  void _switchTab(BuildContext context, AppTab tab) =>
      AppShellScope.maybeOf(context)?.onSwitchTab(tab);

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final DateTime now = DateTime.now();
    final DashboardSnapshot snapshot = DashboardMockData.snapshot(now);

    return AppScaffold(
      showHeader: false,
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          const SizedBox(height: AppSpacing.l),
          _buildBrandHeader(context, now, palette, snapshot),
          const SizedBox(height: AppSpacing.sectionGap),
          _buildSectionLabel(context, '今日概览', '一眼看清今天的节奏'),
          const SizedBox(height: AppSpacing.m),
          OverviewGrid(
            snapshot: snapshot,
            onOpenTasks: () => _switchTab(context, AppTab.tasks),
            onOpenCalendar: () => _switchTab(context, AppTab.calendar),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: '重要事项',
            subtitle: '即将截止 · 今日提醒 · 逾期',
            actionLabel: '查看全部',
            onAction: () => _switchTab(context, AppTab.tasks),
          ),
          const SizedBox(height: AppSpacing.m),
          HighlightList(
            highlights: snapshot.highlights.take(4).toList(),
            onTap: (_) => _switchTab(context, AppTab.tasks),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: '今日课程',
            subtitle: '${snapshot.todayCourses} 节课',
            actionLabel: '日历',
            onAction: () => _switchTab(context, AppTab.calendar),
          ),
          const SizedBox(height: AppSpacing.m),
          CourseList(
            courses: snapshot.courses,
            onTap: (_) => AppFeedback.comingSoon(context, feature: '课程详情'),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          _buildSectionLabel(context, '快捷操作', '常用入口'),
          const SizedBox(height: AppSpacing.m),
          QuickActions(
            onNewTask: () =>
                Navigator.of(context).pushNamed(AppRoutes.taskForm),
            onImport: () => _switchTab(context, AppTab.inbox),
            onCalendar: () => _switchTab(context, AppTab.calendar),
            onAssistant: () =>
                AppFeedback.comingSoon(context, feature: 'AI 助手'),
          ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
              compact: true,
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

  Widget _buildBrandHeader(
    BuildContext context,
    DateTime now,
    AppPalette palette,
    DashboardSnapshot snapshot,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: palette.brand,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.double_arrow_rounded,
                size: 20,
                color: palette.onBrand,
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    AppConfig.appName,
                    style: AppTypography.brand(context),
                  ),
                  Text(
                    '${now.year}年 ${AppDateUtils.dayLabel(now)}',
                    style: AppTypography.caption(context),
                  ),
                ],
              ),
            ),
            Semantics(
              button: true,
              label: '进入我的页面',
              child: GestureDetector(
                onTap: () => _switchTab(context, AppTab.profile),
                child: Container(
                  width: AppSpacing.avatar,
                  height: AppSpacing.avatar,
                  decoration: BoxDecoration(
                    color: palette.brandSoft,
                    borderRadius: BorderRadius.circular(AppRadius.avatar),
                  ),
                  child: Icon(
                    Icons.person_rounded,
                    size: 22,
                    color: palette.brand,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        Text(
          AppDateUtils.greeting(now),
          maxLines: 2,
          style: AppTypography.pageTitle(context).copyWith(fontSize: 22),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          '${AppConfig.appTagline} · 今天有 ${snapshot.todayPending} 项待办等着你',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.caption(context),
        ),
      ],
    );
  }

  Widget _buildSectionLabel(
    BuildContext context,
    String title,
    String subtitle,
  ) {
    return SectionHeader(title: title, subtitle: subtitle);
  }
}
