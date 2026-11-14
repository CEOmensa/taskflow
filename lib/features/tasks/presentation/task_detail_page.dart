import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_state_view.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/task_item.dart';

/// 任务详情占位页：展示演示任务信息，验证详情跳转与删除确认机制。
class TaskDetailPage extends StatelessWidget {
  const TaskDetailPage({super.key, required this.args});

  final TaskDetailArgs? args;

  Future<void> _delete(BuildContext context) async {
    final bool? confirmed = await AppFeedback.confirmDelete(
      context,
      title: '任务',
      message: '演示模式下不会真的删除数据，确认继续？',
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    AppFeedback.message(context, '演示模式：任务未删除，${AppStrings.comingSoon}');
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text('任务详情', style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      body: SafeArea(
        child: args == null
            ? AppStateView(
                state: AppViewState.error,
                errorMessage: '未找到该任务的数据，请返回列表重新选择',
                onRetry: () => Navigator.of(context).pop(),
                child: const SizedBox.shrink(),
              )
            : _content(context, args!),
      ),
    );
  }

  Widget _content(BuildContext context, TaskDetailArgs args) {
    final TaskItem task = args.task;
    final TaskStatus status = task.status(args.now);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        task.title,
                        style:
                            AppTypography.sectionTitle(context).copyWith(
                          fontSize: 19,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    StatusTag(
                      label: task.categoryLabel,
                      tone: StatusTone.brand,
                    ),
                    StatusTag(
                      label: task.priorityLabel,
                      tone: task.priority == TaskPriority.high
                          ? StatusTone.danger
                          : StatusTone.warning,
                    ),
                    StatusTag(
                      label: status == TaskStatus.overdue
                          ? '已逾期'
                          : status == TaskStatus.completed
                              ? '已完成'
                              : '待完成',
                      tone: status == TaskStatus.overdue
                          ? StatusTone.danger
                          : status == TaskStatus.completed
                              ? StatusTone.success
                              : StatusTone.info,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.l),
                _infoRow(
                  context,
                  Icons.schedule_rounded,
                  '截止时间',
                  AppDateUtils.relativeLabel(task.dueAt, args.now),
                ),
                _infoRow(
                  context,
                  Icons.notes_rounded,
                  '备注',
                  task.note.isEmpty ? '暂无备注' : task.note,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          const SectionHeader(title: '操作', subtitle: '演示模式下的可用动作'),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '编辑任务',
            icon: Icons.edit_outlined,
            onPressed: () =>
                AppFeedback.comingSoon(context, feature: '任务编辑'),
          ),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '删除任务',
            icon: Icons.delete_outline_rounded,
            dangerous: true,
            onPressed: () => _delete(context),
          ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
              compact: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(
    BuildContext context,
    IconData icon,
    String label,
    String value,
  ) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 17, color: palette.brand),
          const SizedBox(width: AppSpacing.m),
          SizedBox(
            width: 58,
            child: Text(label, style: AppTypography.caption(context)),
          ),
          Expanded(
            child: Text(value, style: AppTypography.body(context)),
          ),
        ],
      ),
    );
  }
}
