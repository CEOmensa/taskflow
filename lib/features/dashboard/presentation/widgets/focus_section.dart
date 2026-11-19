import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/state_views.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/focus_entry.dart';

/// 概览页的「重点与今日安排」。
///
/// ## 为什么是这一种形态
///
/// 合并前这里是三块：「重要事项」横向大卡、「今日学习安排」横向大卡、
/// 「今日待办」竖向大卡。三块一共占掉近两屏，而它们回答的是同一个问题——
/// 「我现在该干什么」。卡片越大、越少，用户越得滑着找。
///
/// 现在是一张卡里的一串紧凑行：**一行一件事**，标题、时间、状态、入口各就各位，
/// 组内用「已逾期 / 今日 / 即将到来」三个轻量小标题分段。分组不做折叠、
/// 不做筛选——逾期那组空着时整段就不出现，不会留一个「0 项」的占位。
///
/// 组件只负责画和回调：分组、去重、排序全在 `DashboardMockData` 里算好，
/// 页面把 `onTap` / `onToggle` 接到数据源上。这样「一条只出现一次」这类规则
/// 有唯一的实现位置，不会被两个组件各写一遍。
class FocusSection extends StatelessWidget {
  const FocusSection({
    super.key,
    required this.entries,
    required this.onTap,
    required this.onToggle,
  });

  final List<FocusEntry> entries;

  /// 点整行：任务进详情页，事件打开详情面板（由页面决定）。
  final ValueChanged<FocusEntry> onTap;

  /// 点前面的圆环：切换完成状态。只有 [FocusEntry.canToggle] 为真的行有它。
  final ValueChanged<FocusEntry> onToggle;

  /// 状态 → 标签色调。
  ///
  /// 任务的四种状态沿用任务卡的颜色（逾期红 / 今日截止黄 / 待完成蓝 / 完成绿），
  /// 事件的三类沿用日历的类型色（考试橙 / 个人绿 / 学习紫）。同一件事在
  /// 概览和原页面颜色一致，用户不用重新建立映射。
  static StatusTone toneOf(FocusStatus status) {
    switch (status) {
      case FocusStatus.overdue:
        return StatusTone.danger;
      case FocusStatus.dueToday:
        return StatusTone.warning;
      case FocusStatus.pending:
        return StatusTone.info;
      case FocusStatus.exam:
        return StatusTone.exam;
      case FocusStatus.personal:
        return StatusTone.personal;
      case FocusStatus.study:
      case FocusStatus.studyPending:
        return StatusTone.study;
    }
  }

  /// 非任务行前面的小圆点取色（任务行那个位置是勾选圆环）。
  static Color _dotColor(FocusStatus status, AppPalette palette) {
    switch (status) {
      case FocusStatus.exam:
        return palette.examInk;
      case FocusStatus.personal:
        return palette.personalInk;
      case FocusStatus.study:
      case FocusStatus.studyPending:
        return palette.studyInk;
      case FocusStatus.overdue:
        return palette.dangerInk;
      case FocusStatus.dueToday:
        return palette.warningInk;
      case FocusStatus.pending:
        return palette.brandInk;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return const AppCard(
        child: EmptyState(
          compact: true,
          icon: Icons.event_available_outlined,
          title: '眼下没有要赶的事',
          message: '逾期任务、今天的安排和未来三天的日程会自动出现在这里',
        ),
      );
    }

    final List<Widget> children = <Widget>[];
    for (final FocusGroup group in FocusGroup.values) {
      final List<FocusEntry> rows = entries
          .where((FocusEntry e) => e.group == group)
          .toList(growable: false);
      if (rows.isEmpty) {
        // 这一组没有内容就整段不出现：空着的小标题只会让人找「是不是漏了」。
        continue;
      }
      if (children.isNotEmpty) {
        children.add(const _GroupDivider());
      }
      children.add(_groupHeader(context, group, rows.length));
      for (final FocusEntry entry in rows) {
        children.add(_row(context, entry));
      }
    }

    return AppCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.l,
        AppSpacing.s,
        AppSpacing.m,
        AppSpacing.s,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _groupHeader(BuildContext context, FocusGroup group, int count) {
    final AppPalette palette = context.palette;
    final Color color = switch (group) {
      FocusGroup.overdue => palette.dangerInk,
      FocusGroup.today => palette.brandInk,
      FocusGroup.soon => palette.textHint,
    };
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.xs,
        top: AppSpacing.s,
        bottom: AppSpacing.xs,
      ),
      child: Text(
        // 「已逾期（2）」：括号里的数字只属于这一组，不与顶部统计条重复。
        '${group.label}（$count）',
        style: AppTypography.overline(context).copyWith(
          letterSpacing: 0,
          color: color,
        ),
      ),
    );
  }

  Widget _row(BuildContext context, FocusEntry entry) {
    final AppPalette palette = context.palette;

    return InkWell(
      onTap: () => onTap(entry),
      borderRadius: BorderRadius.circular(AppSpacing.s),
      child: ConstrainedBox(
        // 48dp 是触控目标下限（WCAG 2.5.5）：行本身要紧凑，但不能小到点不中。
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: <Widget>[
              // 左侧固定 24dp：任务画勾选圆环，事件画类型圆点。
              // 两种情况占同宽，标题才能在同一条竖线上对齐。
              SizedBox(
                width: 24,
                child: Center(
                  child: entry.canToggle
                      ? _FocusCheck(onTap: () => onToggle(entry))
                      : _statusDot(entry, palette),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      // 两行而不是一行：一行时「高等数学第 3 章随堂测验」会被
                      // 状态标签挤成「高等数学第 3 章随…」，而这一块的首要信息
                      // 就是「这件事叫什么」。只有标题真的长时行才会变高。
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyStrong(context).copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.timeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context).copyWith(
                        color: entry.group == FocusGroup.overdue
                            ? palette.dangerInk
                            : palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              // 标签可压缩：320dp + 1.35 倍字体下「学习计划 · 待确认」会被截断，
              // 截成「学习计划 · 待…」也比整行溢出报红好。
              Flexible(
                child: StatusTag(
                  label: entry.status.label,
                  tone: toneOf(entry.status),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: palette.textHint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusDot(FocusEntry entry, AppPalette palette) {
    return Semantics(
      label: entry.status.label,
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: _dotColor(entry.status, palette),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _GroupDivider extends StatelessWidget {
  const _GroupDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Container(height: 1, color: context.palette.divider),
    );
  }
}

/// 紧凑行里的勾选圆环（视觉 22dp，点击区靠外层 24dp 槽位 + 行的 48dp 高度）。
///
/// 只画**空心圈**：这一行出现在板块里时一定是未完成的（已完成的不进板块），
/// 所以根本不存在「勾上之后的样子」——点了之后整行离开列表，底部提示条给出
/// 「已标记完成 · 演示数据不保存」和 4 秒撤销。
///
/// 也因此不做任务卡那种 200ms 弹跳/填色动画：动画还没播完，行就已经被移除，
/// 用户只会看到一次闪动。
class _FocusCheck extends StatelessWidget {
  const _FocusCheck({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      label: '标记为已完成',
      child: InkResponse(
        onTap: onTap,
        radius: 20,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: palette.divider, width: 1.6),
          ),
        ),
      ),
    );
  }
}
