import 'package:flutter/material.dart';

import '../../shared/models/task_item.dart';
import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_buttons.dart';
import 'progress_ring.dart';
import 'status_tag.dart';

/// AI 回复卡片。
///
/// 策划案 6.3-C：AI 不能只是「一堆文字」，回复里的业务结果要用结构化卡片
/// 呈现。这里统一封装外壳（图标 + 标题 + 内容区 + 底部操作），四种业务卡片
/// 只在内容区里不一样——这样字号、内边距、圆角不会各写一套。
///
/// 设计约束（策划案 6.3-D 安全确认视觉体系）：
/// - 一级操作（查询 / 分析）：只读卡片，不出现主按钮；
/// - 二级操作（创建任务、调整计划）：蓝色主按钮 + 次级「调整」；
/// - 三级操作（批量、清空、删除）：红色按钮 + 影响说明。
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

/// 任务查询卡片：一条任务一行，右侧「查看」。
///
/// 只展示传入的数据，不自己查列表——统计口径必须来自同一份演示数据源，
/// 否则 AI 卡片里的数字和任务页对不上。
class AiTaskQueryCard extends StatelessWidget {
  const AiTaskQueryCard({
    super.key,
    required this.tasks,
    this.onOpen,
    this.title = '任务查询',
    this.subtitle,
  });

  final List<TaskItem> tasks;
  final ValueChanged<TaskItem>? onOpen;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AiResponseCard(
      icon: Icons.checklist_rounded,
      title: title,
      subtitle: subtitle ?? '共 ${tasks.length} 项 · 来自本地演示数据',
      child: Column(
        children: <Widget>[
          for (int i = 0; i < tasks.length; i++) ...<Widget>[
            if (i > 0) Divider(height: AppSpacing.l, color: palette.divider),
            _TaskRow(task: tasks[i], onOpen: onOpen),
          ],
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task, this.onOpen});

  final TaskItem task;
  final ValueChanged<TaskItem>? onOpen;

  StatusTone _tone(TaskStatus status) {
    switch (status) {
      case TaskStatus.completed:
        return StatusTone.success;
      case TaskStatus.overdue:
        return StatusTone.danger;
      case TaskStatus.pending:
        return StatusTone.info;
    }
  }

  String _statusLabel(TaskStatus status) {
    switch (status) {
      case TaskStatus.completed:
        return '已完成';
      case TaskStatus.overdue:
        return '已逾期';
      case TaskStatus.pending:
        return '待完成';
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final TaskStatus status = task.status(DateTime.now());
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                task.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.body(context).copyWith(
                  fontWeight: FontWeight.w500,
                  decoration: task.isCompleted
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                  color: task.isCompleted ? palette.textHint : palette.textPrimary,
                ),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: <Widget>[
                  StatusTag(label: _statusLabel(status), tone: _tone(status)),
                  if (task.hasDue)
                    StatusTag(label: task.dueLabel, tone: StatusTone.neutral),
                ],
              ),
            ],
          ),
        ),
        if (onOpen != null)
          TextButton(
            onPressed: () => onOpen!(task),
            style: TextButton.styleFrom(
              foregroundColor: palette.brandInk,
              minimumSize: const Size(52, 36),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: AppTypography.bodyStrong(context).copyWith(fontSize: 12.5),
            ),
            child: const Text('查看'),
          ),
      ],
    );
  }
}

/// AI 安排建议卡片（B7 第十一节）。
///
/// 显示的是一段**待确认的安排**，**不是第四种类型**：确认时用户要选
/// 考试 / 任务 / 个人安排之一，写进中央 Store。类名与 `AiCardKind.studyPlan`
/// 保留是为了过渡期兼容（内部命名，不出现在界面上）。
///
/// 未确认时显示「待确认安排」标签与主按钮；确认后按钮变成不可点的「已确认」，
/// 避免同一条建议被重复写入。
class AiStudyPlanCard extends StatelessWidget {
  const AiStudyPlanCard({
    super.key,
    required this.dateLabel,
    required this.timeRange,
    required this.content,
    required this.durationLabel,
    this.conflictLabel,
    this.confirmed = false,
    this.onConfirm,
    this.onAdjust,
  });

  final String dateLabel;
  final String timeRange;
  final String content;
  final String durationLabel;

  /// 冲突说明。null 表示没有冲突；非空时按「警告」呈现，但**不阻止确认**——
  /// 真实冲突算法属于后续项目，这里只做提示。
  final String? conflictLabel;
  final bool confirmed;
  final VoidCallback? onConfirm;
  final VoidCallback? onAdjust;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AiResponseCard(
      icon: Icons.event_available_rounded,
      title: 'AI 安排建议',
      subtitle: '$dateLabel · $timeRange',
      trailing: StatusTag(
        label: confirmed ? '已确认' : '待确认安排',
        tone: confirmed ? StatusTone.success : StatusTone.warning,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(content, style: AppTypography.body(context)),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              StatusTag(
                label: '预计 $durationLabel',
                tone: StatusTone.neutral,
                icon: Icons.timer_outlined,
              ),
              if (conflictLabel != null)
                StatusTag(
                  label: conflictLabel!,
                  tone: StatusTone.warning,
                  icon: Icons.error_outline_rounded,
                )
              else
                StatusTag(
                  label: '无时间冲突',
                  tone: StatusTone.success,
                  icon: Icons.check_circle_outline_rounded,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: <Widget>[
              Expanded(
                child: PrimaryButton(
                  label: confirmed ? '已加入清单' : '确认并设置安排',
                  height: AppSpacing.smallButtonHeight,
                  onPressed: confirmed ? null : onConfirm,
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: SecondaryButton(
                  label: '调整',
                  height: AppSpacing.smallButtonHeight,
                  onPressed: onAdjust,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '确认后会打开统一安排设置：选择考试 / 任务 / 个人安排，'
            '核对时间后写入清单（退出应用后不保存）。'
            '冲突检测与自动排期属于后续项目，这里只做提示。',
            style: AppTypography.caption(context).copyWith(color: palette.textHint),
          ),
        ],
      ),
    );
  }
}

/// 数据分析卡片：完成比例 / 逾期数量 / 待办数量 + 一句结论。
///
/// 所有数字由调用方从共享数据算好传进来，卡片不自己编数。
class AiAnalysisCard extends StatelessWidget {
  const AiAnalysisCard({
    super.key,
    required this.completed,
    required this.total,
    required this.overdue,
    required this.pending,
    required this.conclusion,
    this.rangeLabel = '全部任务',
  });

  final int completed;
  final int total;
  final int overdue;
  final int pending;
  final String conclusion;
  final String rangeLabel;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final double ratio = total == 0 ? 0 : completed / total;
    return AiResponseCard(
      icon: Icons.insights_rounded,
      title: '效率分析',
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

/// 操作确认卡片（三级操作：批量、删除、清空）。
///
/// 演示阶段**不真正执行批量操作**：确认后给出明确提示，不会假装改过数据。
/// 这也是策划案 6.3-D 的要求——影响越大，越要说清楚到底发生了什么。
class AiActionConfirmCard extends StatelessWidget {
  const AiActionConfirmCard({
    super.key,
    required this.operation,
    required this.impact,
    required this.description,
    this.onConfirm,
    this.onCancel,
    this.confirmed = false,
  });

  final String operation;
  final String impact;
  final String description;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;
  final bool confirmed;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AiResponseCard(
      icon: Icons.warning_amber_rounded,
      title: operation,
      subtitle: '需要你确认后才会执行',
      dangerous: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(description, style: AppTypography.body(context).copyWith(fontSize: 13.5)),
          const SizedBox(height: AppSpacing.m),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.m),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.info_outline_rounded,
                    size: 16, color: palette.onDangerSoft),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    impact,
                    style: AppTypography.caption(context)
                        .copyWith(color: palette.onDangerSoft, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: <Widget>[
              Expanded(
                child: PrimaryButton(
                  label: confirmed ? '已取消执行' : '确认执行',
                  height: AppSpacing.smallButtonHeight,
                  dangerous: true,
                  onPressed: confirmed ? null : onConfirm,
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: SecondaryButton(
                  label: '取消',
                  height: AppSpacing.smallButtonHeight,
                  onPressed: confirmed ? null : onCancel,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '演示模式：本阶段只演示确认流程，不会真正修改或删除任何数据。',
            style: AppTypography.caption(context).copyWith(color: palette.textHint),
          ),
        ],
      ),
    );
  }
}
