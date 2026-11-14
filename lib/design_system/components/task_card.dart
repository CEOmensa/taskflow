import 'package:flutter/material.dart';

import '../../core/utils/date_utils.dart';
import '../../shared/models/task_item.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_card.dart';
import 'status_tag.dart';

/// 任务卡片：只负责展示任务信息与把点击/勾选动作交给页面，
/// 不读写数据库，也不决定业务规则。
class TaskCard extends StatelessWidget {
  const TaskCard({
    super.key,
    required this.task,
    required this.now,
    this.onTap,
    this.onToggle,
  });

  final TaskItem task;
  final DateTime now;
  final VoidCallback? onTap;
  final VoidCallback? onToggle;

  StatusTone _priorityTone() {
    switch (task.priority) {
      case TaskPriority.high:
        return StatusTone.danger;
      case TaskPriority.medium:
        return StatusTone.warning;
      case TaskPriority.low:
        return StatusTone.neutral;
    }
  }

  (StatusTone, String) _statusStyle(TaskStatus status) {
    switch (status) {
      case TaskStatus.pending:
        return (StatusTone.info, '待完成');
      case TaskStatus.completed:
        return (StatusTone.success, '已完成');
      case TaskStatus.overdue:
        return (StatusTone.danger, '已逾期');
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final TaskStatus status = task.status(now);
    final (StatusTone statusTone, String statusLabel) =
        _statusStyle(status);

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Semantics(
            button: true,
            label: task.isCompleted ? '标记为未完成' : '标记为已完成',
            child: GestureDetector(
              onTap: onToggle,
              child: Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: task.isCompleted ? palette.success : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: task.isCompleted ? palette.success : palette.divider,
                    width: 1.6,
                  ),
                ),
                child: task.isCompleted
                    ? Icon(Icons.check_rounded,
                        size: 15, color: palette.onBrand)
                    : null,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  task.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context).copyWith(
                    decoration: task.isCompleted
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                    color: task.isCompleted
                        ? palette.textHint
                        : palette.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.s),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.xs,
                  children: <Widget>[
                    StatusTag(
                        label: task.categoryLabel,
                        tone: StatusTone.brand,
                        compact: true),
                    StatusTag(
                        label: task.priorityLabel,
                        tone: _priorityTone(),
                        compact: true),
                    StatusTag(
                        label: statusLabel,
                        tone: statusTone,
                        compact: true),
                  ],
                ),
                const SizedBox(height: AppSpacing.s),
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.schedule_rounded,
                      size: 14,
                      color: status == TaskStatus.overdue
                          ? palette.danger
                          : palette.textHint,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        AppDateUtils.relativeLabel(task.dueAt, now),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption(context).copyWith(
                          color: status == TaskStatus.overdue
                              ? palette.danger
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
