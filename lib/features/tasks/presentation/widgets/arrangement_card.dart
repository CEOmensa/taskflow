import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/check_circle.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/components/swipe_confirm_card.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../arrangement_presentation.dart';

/// 清单卡片（B4 起清单页用这张，不再吃 `TaskItem`）。
///
/// ## 为什么另起一张而不是改 `TaskCard`
///
/// 概览页的「今日待办」、日历的任务详情仍在用 [TaskCard]，而 B4 的边界是
/// **只改清单页**；概览要到 B5 才统一。现在硬把 `TaskCard` 的入参换成
/// [Arrangement]，等于顺手改了概览的行为与测试。两张卡片共用同一套设计
/// 组件（[CheckCircle] / [StatusTag] / [SwipeConfirmCard] / [MessageOriginLine]），
/// 差异只在「多一行类型标签」，B5 合并时不会长出第二套视觉语言。
///
/// ## 三类在这张卡片上怎么表现
///
/// - **标签**：类型标签永远显示（考试 / 任务 / 个人安排）——用户在清单里
///   必须一眼分清「这件事要不要去考场」；类型缺失时**不补**「个人安排」，
///   那一行直接不出现。
/// - **时间**：任务说「截止 …」，考试与个人安排说「…」（它们是被占住的
///   一段，没有截止语义）。
/// - **完成**：三类都能勾。考试勾完表示「考过了」，个人安排表示「办完了」。
/// - **来源**：来自消息的安排显示来源四件套中的可用字段，手动安排不显示。
///
/// ## V2.10：左侧日期块
///
/// 清单是唯一一屏能看到「什么时候、哪一类、交什么」的地方，而原来的时间行
/// 是「截止 明天 20:00」这种相对说法，扫一眼不知道是几号、星期几。现在把
/// **几月几日 + 星期**放到卡片最左、勾选圈上方（见 [arrangementDateBlock]），
/// 正文里的时间行仍保留相对说法与具体时刻：左边看「哪天」，正文看「还有多久」。
///
/// 三条边界：
/// - 没有日期就**不出现**日期块，也不编一个星期；「未设置」由时间行说明。
/// - 勾选圈仍是独立 48dp 触控区，日期块只是显示，不接收点击。
/// - 日期块不参与卡片 `onTap`，点它等于点卡片正文（进详情），不会误勾完成。
class ArrangementCard extends StatelessWidget {
  const ArrangementCard({
    super.key,
    required this.arrangement,
    required this.now,
    this.onTap,
    this.onToggle,
    this.pending = false,
    this.onConfirmDelete,
    this.onDismissed,
    this.showDateBlock = true,
    this.selectionMode = false,
    this.selected = false,
    this.onSelect,
    this.onLongPress,
  });

  final Arrangement arrangement;
  final DateTime now;
  final VoidCallback? onTap;
  final VoidCallback? onToggle;

  /// 批量选择模式（项目三）：
  /// - 为 true 时整张卡片的手势改为"切换选中"（[onSelect]），
  ///   点正文不再进详情、勾选圈不再单条完成、左右滑删除被禁用；
  /// - [selected] 决定复选框/选中高亮；
  /// - 这三个参数都有默认值，日历 / 详情 / 日历某一天的面板完全不受影响。
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onSelect;

  /// 长按进入批量选择模式（项目三）。仅清单页传入；选择模式下不再触发，
  /// 避免已经在批量里时长按又触发一次进入动作。
  final VoidCallback? onLongPress;

  /// 是否显示左侧日期块。
  ///
  /// 日历「某一天」的面板里所有卡片都是同一天，再给每条都标一遍日期是噪音，
  /// 那里传 `false`；清单与日历的「未安排时间」区域用默认值。
  final bool showDateBlock;

  /// 这条记录正在提交（等数据库提交）。
  ///
  /// 为 true 时勾选圈换成转圈、点击失效——这是「处理中状态 + 禁止重复点击」
  /// 在卡片上的落地。写入通常在几毫秒内完成，用户几乎看不到；
  /// 但慢盘或被系统抢占时，它会明确告诉用户「还没好，别急」。
  final bool pending;

  /// 左滑越过触发位时询问是否删除；返回 true 才继续滑出并移除。
  final Future<bool> Function()? onConfirmDelete;

  /// 确认删除、滑出动画播完后调用。
  final VoidCallback? onDismissed;

  /// 左侧固定列：日期块（可选）+ 48dp 勾选圈。
  ///
  /// 用纵向排列而不是把日期塞进右侧正文，是为了让一屏卡片的左边缘形成一条
  /// 整齐的日期列，扫视时能按日期对齐；勾选圈仍在列底，拇指够得到的位置不变。
  Widget _leading(
    BuildContext context,
    AppPalette palette, {
    required bool completed,
    required bool overdue,
  }) {
    final ({String date, String weekday})? block =
        showDateBlock ? arrangementDateBlock(arrangement, now) : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (block != null) ...<Widget>[
          // 不加省略号：日期被截成「11月…」比不显示更糟。宽度由这一列
          // 自己撑开，右侧正文用 Expanded 让位，不会互相挤压。
          Text(
            block.date,
            maxLines: 1,
            softWrap: false,
            style: AppTypography.caption(context).copyWith(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: overdue ? palette.dangerInk : palette.textPrimary,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            block.weekday,
            maxLines: 1,
            softWrap: false,
            style: AppTypography.caption(context).copyWith(
              fontSize: 11,
              color: palette.textHint,
            ),
          ),
          const SizedBox(height: 4),
        ],
        _checkArea(palette, completed: completed),
      ],
    );
  }

  /// 勾选圈：48dp 触控区包住 24dp 圆环（WCAG 2.5.5）。
  ///
  /// 批量选择模式下换成复选框：语义是"选中这张卡"而不是"完成这件事"，
  /// 两者含义不同，图标必须不同（方框 ✓ vs 圆圈 ✓），避免误以为点了就完成了。
  Widget _checkArea(AppPalette palette, {required bool completed}) {
    if (selectionMode) {
      return SizedBox(
        width: 48,
        height: 48,
        // 稳定的测试锚点：批量选择用例按 id 定位复选框（项目三）。
        key: ValueKey<String>('batch-check-${arrangement.id}'),
        child: Semantics(
          button: true,
          checked: selected,
          label: selected ? '取消选择' : '选择这项安排',
          child: InkResponse(
            onTap: onSelect,
            radius: 24,
            child: Center(
              child: Icon(
                selected
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                size: 26,
                color: selected ? palette.brandFill : palette.textHint,
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: 48,
      height: 48,
      child: Semantics(
        button: !pending,
        checked: completed,
        label: pending ? '正在保存' : (completed ? '标记为未完成' : '标记为已完成'),
        child: InkResponse(
          onTap: pending ? null : onToggle,
          radius: 24,
          child: Center(
            child: pending
                // 提交中：转圈代替勾选圈。字号与圆环同尺寸，
                // 避免卡片在写入的几毫秒里高度抖一下。
                ? SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.textHint,
                    ),
                  )
                : CheckCircle(
                    checked: completed,
                    color: palette.successInk,
                    checkColor: palette.surface,
                    borderColor: palette.divider,
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final ArrangementStatus status = arrangementStatusOf(arrangement, now);
    final bool completed = status == ArrangementStatus.completed;
    final bool overdue = status == ArrangementStatus.overdue;
    final ArrangementType? type = arrangement.arrangementType;
    final String? duration = arrangementDurationLabel(arrangement.durationMinutes);
    // 任务说「预计」，考试与个人安排说「时长」：前者是估个工时，
    // 后者是被占住的一段，说「预计」会让用户以为可以伸缩。
    final String? durationText = duration == null
        ? null
        : (type == ArrangementType.task ? '预计 $duration' : '时长 $duration');

    final Widget card = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _leading(context, palette, completed: completed, overdue: overdue),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    arrangement.displayTitle,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.cardTitle(context).copyWith(
                      decoration: completed
                          ? TextDecoration.lineThrough
                          : TextDecoration.none,
                      color:
                          completed ? palette.textHint : palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Wrap(
                    spacing: AppSpacing.s,
                    runSpacing: AppSpacing.xs,
                    children: <Widget>[
                      if (type != null)
                        StatusTag(
                          label: type.label,
                          tone: arrangementTypeTone(type),
                        ),
                      StatusTag(
                        label: arrangementStatusLabel(arrangement, status),
                        tone: arrangementStatusTone(status),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Row(
                    children: <Widget>[
                      Icon(
                        arrangement.dueAt != null
                            ? Icons.schedule_rounded
                            : Icons.event_busy_outlined,
                        size: 14,
                        color: overdue ? palette.dangerInk : palette.textHint,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          arrangementTimeLabel(arrangement, now),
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
                  // 时长单独一行（V2.10）：和相对时间挤在一行时，大字体或
                  // 长标题下这行会被省略号吃掉后半截，而「时长」正是要看清的
                  // 信息之一。没有时长时这一行整块不出现，不留空位。
                  if (durationText != null) ...<Widget>[
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.timelapse_rounded,
                          size: 14,
                          color: palette.textHint,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            durationText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.caption(context).copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  // 手动安排没有来源：这一行整块不出现，不写「来源未知」。
                  if (arrangement.origin != null) ...<Widget>[
                    const SizedBox(height: 4),
                    MessageOriginLine(
                      origin: arrangement.origin!,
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
      // 选择模式下：点正文也是"切换选中"，绝不进详情（指令第三节 3.1）。
      onTap: selectionMode ? onSelect : onTap,
      onLongPress: selectionMode ? null : onLongPress,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      // 选中态用品牌色描边（浅色/深色主题都取自 palette，遵循设计系统）。
      borderColor: selectionMode && selected ? palette.brandFill : null,
      child: card,
    );

    // 选择模式禁用左右滑：既不能误删，也不能被工作台翻页手势干扰。
    if (selectionMode || onDismissed == null || onConfirmDelete == null) {
      return cardBody;
    }

    return SwipeConfirmCard(
      key: ValueKey<String>(arrangement.id),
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
