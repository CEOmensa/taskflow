import 'package:flutter/material.dart';

import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'progress_ring.dart';

/// AI 回复卡片外壳。
///
/// 策划案 6.3-C：AI 不能只是「一堆文字」，回复里的业务结果要用结构化卡片
/// 呈现。这里统一封装外壳（图标 + 标题 + 内容区 + 底部操作），各业务卡片
/// 只在内容区里不一样——这样字号、内边距、圆角不会各写一套。
///
/// 设计约束（策划案 6.3-D 安全确认视觉体系）：
/// - 一级操作（查询 / 分析）：只读卡片，不出现主按钮；
/// - 二级操作（创建任务）：蓝色主按钮 + 次级「调整」；
/// - 三级操作（批量、清空、删除）：红色按钮 + 影响说明。
///
/// v3.1.2 起 AI 助手不再提供任何「确认后批量修改」的卡片：四张快捷卡片
/// 都是只读查询，卡片上没有能改数据的按钮。
class AiResponseCard extends StatelessWidget {
  const AiResponseCard({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
    this.accent,
    this.footer,
    this.dangerous = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;
  final Widget? trailing;
  final Color? accent;
  final Widget? footer;
  final bool dangerous;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color color = dangerous
        ? palette.dangerInk
        : (accent ?? palette.brandInk);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(
          color: dangerous ? palette.danger.withValues(alpha: 0.45) : palette.divider,
        ),
      ),
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dangerous ? palette.dangerSoft : palette.brandSoft,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(icon, size: 17, color: color),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.cardTitle(context)
                          .copyWith(fontSize: 14.5, fontWeight: FontWeight.w600),
                    ),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: AppTypography.caption(context)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: AppSpacing.s),
                trailing!,
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          child,
          if (footer != null) ...<Widget>[
            const SizedBox(height: AppSpacing.m),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// 当前任务状态卡片：完成比例 / 逾期数量 / 待办数量 + 一句结论。
///
/// 所有数字由调用方从真实数据算好传进来，卡片不自己编数。
///
/// ## 标题为什么可配
///
/// 它曾经固定叫「效率分析」，而调用方传进来的数字是「全部任务的当前
/// 完成情况」——应用没有记录完成时间，算不出「本周完成了多少」。标题和
/// 数字对不上，等于把完成率冒充成本周效率。现在标题与 [rangeLabel] 都由
/// 调用方写清口径（例如「当前任务状态」+「本周范围 · 不是本周效率」）。
class AiAnalysisCard extends StatelessWidget {
  const AiAnalysisCard({
    super.key,
    required this.completed,
    required this.total,
    required this.overdue,
    required this.pending,
    required this.conclusion,
    this.rangeLabel = '当前状态 · 全部任务',
    this.title = '当前任务状态',
  });

  final int completed;
  final int total;
  final int overdue;
  final int pending;
  final String conclusion;
  final String rangeLabel;
  final String title;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final double ratio = total == 0 ? 0 : completed / total;
    return AiResponseCard(
      icon: Icons.insights_rounded,
      title: title,
      subtitle: rangeLabel,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          ProgressRing(
            value: ratio,
            size: 86,
            strokeWidth: 8,
            color: palette.successInk,
            semanticLabel: '完成率',
            center: Text(
              total == 0 ? '—' : '${(ratio * 100).round()}%',
              style: AppTypography.numberSmall(context).copyWith(fontSize: 18),
            ),
          ),
          const SizedBox(width: AppSpacing.l),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _metric(context, '已完成', '$completed/$total', palette.successInk),
                _metric(context, '待完成', '$pending', palette.brandInk),
                _metric(
                  context,
                  '已逾期',
                  '$overdue',
                  overdue > 0 ? palette.dangerInk : palette.textSecondary,
                ),
              ],
            ),
          ),
        ],
      ),
      footer: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.m),
        decoration: BoxDecoration(
          color: palette.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(
          conclusion,
          style: AppTypography.body(context).copyWith(fontSize: 13, height: 1.5),
        ),
      ),
    );
  }

  Widget _metric(BuildContext context, String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label, style: AppTypography.caption(context))),
          Text(
            value,
            style: AppTypography.numberSmall(context)
                .copyWith(fontSize: 15, color: color),
          ),
        ],
      ),
    );
  }
}
