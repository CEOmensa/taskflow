import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_feedback.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../navigation/navigation_config.dart';
import '../../../../shared/data/arrangement_store.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/calendar_event.dart';

/// 事件详情面板（日历与概览共用同一份）。
///
/// B4 起它不再只服务任务：日历上的事件与清单里的安排**是同一条记录**，
/// 三类都能在这里查看、标记完成，并跳进统一的安排详情页。
///
/// 定位记录的方式是 `sourceTaskId ?? id`：
/// - 任务派生事件的 id 形如 `task-<安排id>`，而 `sourceTaskId` 就是原 id；
/// - 考试 / 个人安排的 id 本身就是记录 id。
Future<void> showEventDetailSheet(
  BuildContext context,
  CalendarEvent event,
) {
  final AppPalette palette = context.palette;
  final Arrangement? arrangement =
      ArrangementStore.instance.byId(event.sourceTaskId ?? event.id);
  final bool actionable = arrangement != null && arrangement.isActive;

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

        if (actionable) ...<Widget>[
          // ① 查看关联安排：三类都有同一个详情页
          OutlinedButton.icon(
            onPressed: () {
              Navigator.of(context).maybePop();
              Navigator.of(context).pushNamed(
                AppRoutes.arrangementDetail,
                arguments: ArrangementDetailArgs(id: arrangement.id),
              );
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 17),
            label: const Text('查看关联安排'),
          ),
          const SizedBox(height: AppSpacing.s),

          // ② 标记完成／取消完成：三类都能勾
          OutlinedButton.icon(
            onPressed: () {
              ArrangementStore.instance.toggle(arrangement.id);
              Navigator.of(context).maybePop();
              AppFeedback.message(
                context,
                arrangement.isCompleted ? '已恢复为待完成' : '已标记完成（演示数据）',
              );
            },
            icon: Icon(
              arrangement.isCompleted
                  ? Icons.undo_rounded
                  : Icons.check_circle_outline_rounded,
              size: 17,
            ),
            label: Text(arrangement.isCompleted ? '取消完成' : '标记完成'),
          ),

          // ③ 启动专注：没有计时器，如实说没有。只给任务——考试与个人安排
          // 不是「坐下来做两小时」的东西，摆一个计时器按钮只会误导。
          if (event.type == EventType.task) ...<Widget>[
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
        ] else
          Text(
            // 事件还在、安排没了：说明白，不假装它还活着。
            '这条安排已经不在清单里了（可能被删除了）。返回日历可以看到最新状态。',
            style: AppTypography.body(context).copyWith(color: palette.textSecondary),
          ),

        const SizedBox(height: AppSpacing.m),
        Text(
          AppStrings.demoOnly,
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
