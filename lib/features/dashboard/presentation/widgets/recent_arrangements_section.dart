import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/arrangement_group_header.dart';
import '../../../../design_system/components/state_views.dart';
import '../../../../design_system/spacing.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../tasks/presentation/widgets/arrangement_card.dart';
import '../../../tasks/presentation/widgets/arrangement_completion_motion.dart';
import '../recent_arrangements.dart';

/// 概览页的「近期安排」：一个列表装下考试、任务、个人安排。
///
/// ## 为什么是「一个列表」而不是三块
///
/// 用户要看的是「我接下来该干什么」，不是「我的考试有哪几场」。拆成
/// 三个抽屉之后，他得把三张单子在心里拼起来才知道今天到底忙不忙。
///
/// ## 与清单页的关系
///
/// - **同一张卡片**（[ArrangementCard]）：类型标签、时间文案、来源行、
///   完成圆圈完全一致，用户在两个页面之间不用重新建立映射；
/// - **同一套完成动效**（[ArrangementCompletionMotion]）：停留 → 收起 →
///   展开的时序一致，撤销行为一致；
/// - **不同的分组**：概览五组（急/今天/以后/无期限/已完成），清单六组。
///
/// ## 它不做的事
///
/// 不左滑删除（删除入口在详情页）、不做类型筛选、不显示未确认的 AI 建议
/// —— 后者由数据源 [ArrangementStore.confirmedArrangements] 保证，
/// 组件这层再过滤一次就等于有两个口径。
class RecentArrangementsSection extends StatelessWidget {
  const RecentArrangementsSection({
    super.key,
    required this.groups,
    required this.motion,
    required this.now,
    required this.onTap,
    required this.onToggle,
  });

  final Map<RecentGroup, List<Arrangement>> groups;
  final ArrangementCompletionMotion<RecentGroup> motion;
  final DateTime now;

  /// 点整张卡：进统一安排详情页。
  final ValueChanged<Arrangement> onTap;

  /// 点完成圆圈：由页面算好锚点后交给共享动效层。
  final ValueChanged<Arrangement> onToggle;

  bool get _isEmpty =>
      groups.values.every((List<Arrangement> bucket) => bucket.isEmpty);

  @override
  Widget build(BuildContext context) {
    if (_isEmpty) {
      // 只给一个统一空状态：三类各给一个空状态，等于什么都没说。
      return const AppCard(
        child: EmptyState(
          compact: true,
          icon: Icons.event_available_outlined,
          title: '近期没有安排',
          message: '在清单里添加考试、任务或个人安排，这里会立刻出现',
        ),
      );
    }

    final List<Widget> children = <Widget>[];
    for (final RecentGroup group in RecentGroup.values) {
      final List<Arrangement> bucket = groups[group]!;
      if (bucket.isEmpty) {
        // 空组整段不出现：空着的小标题只会让人找「是不是漏了」。
        continue;
      }
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: AppSpacing.l));
      }
      children.add(
        ArrangementGroupHeader(
          label: recentGroupLabel(group, bucket),
          color: arrangementGroupColor(context.palette, _toneOf(group)),
          count: bucket.length,
        ),
      );
      for (final Arrangement arrangement in bucket) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.itemGap),
            child: motion.wrap(
              ArrangementCard(
                arrangement: arrangement,
                now: now,
                onTap: () => onTap(arrangement),
                onToggle: () => onToggle(arrangement),
              ),
              arrangement.id,
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  static ArrangementGroupTone _toneOf(RecentGroup group) {
    switch (group) {
      case RecentGroup.overdue:
        return ArrangementGroupTone.overdue;
      case RecentGroup.today:
        return ArrangementGroupTone.today;
      case RecentGroup.upcoming:
        return ArrangementGroupTone.soon;
      case RecentGroup.noDue:
        return ArrangementGroupTone.neutral;
      case RecentGroup.completed:
        return ArrangementGroupTone.completed;
    }
  }
}
