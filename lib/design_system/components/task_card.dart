import 'package:flutter/material.dart';

import '../../shared/models/task_item.dart';
import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';
import 'app_card.dart';
import 'message_origin_view.dart';
import 'status_tag.dart';
import 'swipe_confirm_card.dart';

/// 任务卡片。
///
/// 依据《设计规范》第 12/14/19 节与 WCAG 触控目标要求：
/// - 左边缘 3px 竖色条标优先级（红=高 / 黄=中 / 蓝=低），跟随卡片高度拉伸。
/// - 复选框视觉 24dp，但**触控区 48×48dp**（规范第 21 节 / WCAG 2.5.5），
///   点圆环不会误触整张卡片，也不会因为太小点不中。
/// - 勾选状态变化触发 200ms easeOutBack 弹跳；系统开启「减少动画」时跳过动画，
///   状态本身仍然立即生效。
/// - 左滑删除**必须二次确认**：滑到触发位停住、弹确认、确认后才移除，
///   与收集箱消息卡的删除体验保持一致（共用 [SwipeConfirmCard]）。
/// - 只负责展示与把动作交给页面，不读写数据库。
class TaskCard extends StatelessWidget {
  const TaskCard({
    super.key,
    required this.task,
    required this.now,
    this.onTap,
    this.onToggle,
    this.onConfirmDelete,
    this.onDismissed,
  });

  final TaskItem task;
  final DateTime now;
  final VoidCallback? onTap;
  final VoidCallback? onToggle;

  /// 左滑越过触发位时询问是否删除；返回 true 才继续滑出并移除。
  /// 为 null 时禁用左滑（首页的「今日待办」就是这样）。
  final Future<bool> Function()? onConfirmDelete;

  /// 确认删除、滑出动画播完后调用，由页面从数据源里移除。
  final VoidCallback? onDismissed;

  Color _priorityColor(AppPalette palette) {
    switch (task.priority) {
      case TaskPriority.high:
        return palette.dangerInk; // 红
      case TaskPriority.medium:
        return palette.warningInk; // 黄
      case TaskPriority.low:
        return palette.infoInk; // 蓝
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
    final (StatusTone statusTone, String statusLabel) = _statusStyle(status);
    final bool overdue = status == TaskStatus.overdue;

    final Widget card = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // 优先级竖色条（3px），高度跟随内容，长标题也不会断开
          Container(
            width: 3,
            margin: const EdgeInsets.only(right: AppSpacing.m),
            decoration: BoxDecoration(
              color: _priorityColor(palette),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // 勾选：48dp 触控区包住 24dp 圆环
          SizedBox(
            width: 48,
            height: 48,
            child: Semantics(
              button: true,
              checked: task.isCompleted,
              label: task.isCompleted ? '标记为未完成' : '标记为已完成',
              child: InkResponse(
                onTap: onToggle,
                radius: 24,
                child: Center(
                  child: _CheckCircle(
                    checked: task.isCompleted,
                    // 用 successInk 作实心底：浅色下白勾 5.5:1，
                    // 深色下深色勾 9.6:1，圆形边界本身也对卡片有 4.9:1+。
                    color: palette.successInk,
                    checkColor: palette.surface,
                    borderColor: palette.divider,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    task.title,
                    maxLines: 3,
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
                      StatusTag(label: task.categoryLabel, tone: StatusTone.brand),
                      StatusTag(label: statusLabel, tone: statusTone),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Row(
                    children: <Widget>[
                      Icon(
                        // 没有截止时间就不画时钟，换成「无时间表」图标，
                        // 避免用户以为 14:00 这种时间是自己设的。
                        task.hasDue
                            ? Icons.schedule_rounded
                            : Icons.event_busy_outlined,
                        size: 14,
                        color: overdue ? palette.dangerInk : palette.textHint,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          // 优先级不只靠左侧色条表达：文字里再过一遍，
                          // 色盲用户与截图/灰度场景下也能读到优先级。
                          // 预计耗时排在最后：放不下时先省略它，
                          // 「什么时候交、多急」比「要花多久」更不能丢。
                          <String>[
                            task.dueLabelAt(now),
                            task.priorityLabel,
                            if (task.durationLabel != null)
                              '预计 ${task.durationLabel}',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.caption(context).copyWith(
                            color: overdue
                                ? palette.dangerInk
                                : palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  // 由消息生成的任务带来源，手动任务**不显示任何来源**
                  // （`origin == null` 时这行根本不出现，不会出现「来源未知」
                  // 这种凭空冒出来的字样）。长群名在这里省略，详情页看全。
                  if (task.hasOrigin) ...<Widget>[
                    const SizedBox(height: 4),
                    MessageOriginLine(
                      origin: task.origin!,
                      icon: Icons.forum_outlined,
                      maxLines: 1,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );

    final Widget cardBody = AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      child: card,
    );

    if (onDismissed == null || onConfirmDelete == null) {
      return cardBody;
    }

    // 第 15 节：任务列表支持左滑删除。
    // 与收集箱一致：先停在触发位等确认，确认后才滑出，取消则原路滑回。
    return SwipeConfirmCard(
      key: ValueKey<String>(task.id),
      onConfirmEnd: onConfirmDelete,
      onDismissed: onDismissed,
      endBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpacing.xl),
        margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        decoration: BoxDecoration(
          color: palette.danger,
          borderRadius: AppRadius.cardBorder,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.delete_outline_rounded, color: palette.onBrand),
            const SizedBox(width: AppSpacing.s),
            Text(
              '删除',
              style: AppTypography.bodyStrong(context)
                  .copyWith(color: palette.onBrand, fontSize: 13),
            ),
          ],
        ),
      ),
      child: cardBody,
    );
  }
}

/// 空心圆环复选框：视觉 24dp，选中时 200ms 缩放弹跳（规范第 12/19 节）。
class _CheckCircle extends StatefulWidget {
  const _CheckCircle({
    required this.checked,
    required this.color,
    required this.checkColor,
    required this.borderColor,
  });

  final bool checked;
  final Color color;
  final Color checkColor;
  final Color borderColor;

  @override
  State<_CheckCircle> createState() => _CheckCircleState();
}

class _CheckCircleState extends State<_CheckCircle>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    lowerBound: 0.85,
    upperBound: 1.0,
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant _CheckCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.checked != oldWidget.checked && widget.checked) {
      // 勾选时触发缩放弹跳：先缩小再回弹。减少动画偏好下跳过。
      if (!context.reduceMotion) {
        _controller.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      child: ScaleTransition(
        scale: CurvedAnimation(
          parent: _controller,
          curve: Curves.easeOutBack,
        ),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.checked ? widget.color : Colors.transparent,
            border: Border.all(
              color: widget.checked ? widget.color : widget.borderColor,
              width: 1.6,
            ),
          ),
          child: widget.checked
              ? Icon(Icons.check_rounded, size: 16, color: widget.checkColor)
              : null,
        ),
      ),
    );
  }
}
