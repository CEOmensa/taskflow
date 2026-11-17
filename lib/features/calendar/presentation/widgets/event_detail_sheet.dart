import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_feedback.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../navigation/navigation_config.dart';
import '../../../../shared/models/calendar_event.dart';
import '../../../../shared/models/task_item.dart';
import '../../../tasks/data/demo_task_store.dart';

/// 事件详情面板（日历与概览共用同一份）。
///
/// 为什么抽出来：概览页的「今日学习安排」和日历的「事件列表」点开的是同一件事，
/// 两处各写一个面板，迟早出现「这边有查看任务、那边没有」。
///
/// 面板里有四个动作，对应验收清单 4.2「今日学习安排」的四条要求：
/// 1. **查看关联任务** —— 任务派生的事件才有，直接进任务详情；
/// 2. **启动专注** —— 项目一没有计时器，明确标注「后续版本」，不假装在计时；
/// 3. **标记执行结果** —— 任务事件真的会改 [DemoTaskStore]（勾完成 / 取消）；
///    考试与个人安排不是待办，不给这个按钮，也不解释成「已完成」；
/// 4. **查看原文备注** —— 备注与地点都在面板里，不用再点一次。
Future<void> showEventDetailSheet(
  BuildContext context,
  CalendarEvent event,
) {
  final AppPalette palette = context.palette;
  final TaskItem? task = event.sourceTaskId == null
      ? null
      : DemoTaskStore.instance.byId(event.sourceTaskId!);

  return AppBottomSheet.show<void>(
    context,
    title: event.title,
    subtitle: '${event.dateLabel} · ${event.type.label}',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _detailRow(context, Icons.schedule_rounded, '时间', event.timeRange),
        _detailRow(
          context,
          Icons.place_outlined,
          '地点',
          event.location.isEmpty ? '未填写（演示数据没有地点）' : event.location,
        ),
        _detailRow(
          context,
          Icons.notes_rounded,
          '备注',
          event.note.isEmpty ? '无' : event.note,
        ),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            StatusTag(label: event.type.label, tone: toneOfEventType(event.type)),
            if (event.isCompleted)
              const StatusTag(label: '已完成', tone: StatusTone.success),
            if (event.isAiSuggested)
              const StatusTag(label: 'AI 建议 · 待确认', tone: StatusTone.study),
          ],
        ),
        const SizedBox(height: AppSpacing.l),

        // ① 查看关联任务（只有任务派生的事件才有）
        if (task != null) ...<Widget>[
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).maybePop();
              Navigator.of(context).pushNamed(
                AppRoutes.taskDetail,
                arguments: TaskDetailArgs(task: task),
              );
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: const Text('查看关联任务'),
          ),
          const SizedBox(height: AppSpacing.s),
        ],

        // ② 标记执行结果：只有任务能勾，且真的写回演示数据
        if (task != null)
          OutlinedButton.icon(
            onPressed: () {
              DemoTaskStore.instance.toggle(task.id);
              Navigator.of(context).maybePop();
              AppFeedback.message(
                context,
                task.isCompleted ? '已取消完成' : '已标记完成（演示数据）',
              );
            },
            icon: Icon(
              task.isCompleted
                  ? Icons.undo_rounded
                  : Icons.check_circle_outline_rounded,
              size: 17,
            ),
            label: Text(task.isCompleted ? '取消完成' : '标记完成'),
          ),

        // ③ 启动专注：没有计时器，如实说没有
        if (task != null) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          OutlinedButton.icon(
            onPressed: () => AppFeedback.comingSoon(
              context,
              feature: '专注计时',
            ),
            icon: const Icon(Icons.timer_outlined, size: 17),
            label: const Text('启动专注（后续版本）'),
          ),
        ],

        const SizedBox(height: AppSpacing.m),
        Text(
          // 考试与个人安排没有「执行结果」这个概念：到点去考、到点去开会，
          // 没有「完成」可言。所以这里只说清楚它们为什么没有那些按钮。
          task == null
              ? '${AppStrings.demoOnly}「${event.type.label}」不是待办，'
                  '因此没有「标记完成」——它只需要你按时到场。'
              : AppStrings.demoOnly,
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
      ],
    ),
  );
}

/// 事件类型 → 标签色调（日历、概览、详情三处共用）。
StatusTone toneOfEventType(EventType type) {
  switch (type) {
    case EventType.exam:
      return StatusTone.exam;
    case EventType.task:
      return StatusTone.brand;
    case EventType.personal:
      return StatusTone.personal;
    case EventType.study:
      return StatusTone.study;
  }
}

Widget _detailRow(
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
          width: 44,
          child: Text(label, style: AppTypography.caption(context)),
        ),
        Expanded(
          child: Text(value, style: AppTypography.body(context)),
        ),
      ],
    ),
  );
}
