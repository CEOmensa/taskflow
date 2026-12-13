import 'package:flutter/material.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../data/notifications/notification_content_policy.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/components/swipe_confirm_card.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/message_origin.dart';

/// **待处理**消息卡片（V2.7 B3 重做）。
///
/// 三条约束直接来自这一版的口径：
/// 1. 只显示**真实读到的内容**：来源应用 / 群名 / 发送人 / 接收时间 / 摘要。
///    类型没识别出来就什么都不显示——绝不补一个「个人安排」占位标签。
/// 2. 三条去路就在卡片上：转为清单 / 转化为已处理 / 删除。用户不用先点进
///    详情再找按钮；每条都带 `Semantics` 与足够大的点击区。
/// 3. 不再显示旧的过程态（待识别、待确认、疑似重复、已生成任务、已归档）。
///    待处理列表里的每一张卡都只有一个含义：还没处理。
///
/// 左滑删除仍走 [SwipeConfirmCard] 的「滑到触发位 → 等二次确认 → 才移除」；
/// 右滑仍然是「转为清单」的快捷手势（与卡片上的按钮同一条路径）。
class InboxMessageCard extends StatelessWidget {
  const InboxMessageCard({
    super.key,
    required this.message,
    required this.now,
    required this.onTap,
    this.onConvert,
    this.onMarkProcessed,
    this.onDelete,
    this.onConfirmDelete,
    this.selectionMode = false,
    this.selected = false,
    this.onSelect,
    this.onLongPress,
  });

  /// 消息记录（中央 Store 里 `messageId != null` 的那一条）。
  ///
  /// 直接收 [Arrangement] 而不是投影后的 `InboxMessage`：卡片要能区分
  /// `processed · active / none / deleted` 三种形态，旧投影只有布尔位，
  /// 分不出来。
  final Arrangement message;

  final DateTime now;

  /// 点卡片主体：打开消息详情。
  ///
  /// 不直接打开「安排设置」——点一下卡片就弹出表单会让人误以为已经开始了
  /// 创建流程。卡片上的「转为清单」才是明确的创建入口。
  final VoidCallback onTap;

  /// 转为清单（打开安排设置面板）。
  final VoidCallback? onConvert;

  /// 转化为已处理（不创建安排）。
  final VoidCallback? onMarkProcessed;

  /// 已确认删除后真正执行移除（含底部提示条与撤销）。
  final VoidCallback? onDelete;

  /// 左滑越过触发位时询问是否删除；返回 true 才继续。
  final Future<bool> Function()? onConfirmDelete;

  /// 是否处于批量选择模式。
  ///
  /// 选择模式下：卡片左侧出现勾选框、点卡片改成切换选中，
  /// 左滑删除与底部单条动作**全部关掉**——批量删除只有一个入口，
  /// 免得用户在选择过程中顺手删掉一条没选中的。
  final bool selectionMode;

  /// 这一条当前是否被选中。
  final bool selected;

  /// 勾选框 / 选择模式下的点按回调。
  final VoidCallback? onSelect;

  /// 长按卡片：进入批量选择模式（与清单一致）。
  final VoidCallback? onLongPress;

  /// 卡片上的「删除」：**先问一句**再执行，和左滑用同一个确认框。
  ///
  /// 不能直接调 [onDelete]——那个回调的语义是「已经确认了，去移进回收站」，
  /// 直接调会在用户点一下卡片按钮时无声无息地删掉消息。
  Future<void> _requestDelete() async {
    final Future<bool> Function()? ask = onConfirmDelete;
    if (ask != null) {
      final bool confirmed = await ask();
      if (!confirmed) {
        return;
      }
    }
    onDelete?.call();
  }

  /// 批量选择时的勾选框。
  ///
  /// 与清单卡片同一套样式（48×48 的点按区 + 勾选图标），
  /// key 用**消息 id**，测试按它定位。
  Widget _selectBox(BuildContext context, AppPalette palette) {
    return SizedBox(
      width: 48,
      height: 48,
      key: ValueKey<String>('batch-check-${message.messageId ?? message.id}'),
      child: Semantics(
        button: true,
        checked: selected,
        label: selected ? '取消选择这条消息' : '选择这条消息',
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

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    final Widget card = AppCard(
      onTap: selectionMode ? onSelect : onTap,
      onLongPress: selectionMode ? null : onLongPress,
      borderColor: selectionMode && selected ? palette.brandFill : null,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.l,
              AppSpacing.l,
              AppSpacing.l,
              AppSpacing.s,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // 批量选择时的勾选框。与清单卡片同一套样式。
                    if (selectionMode) ...<Widget>[
                      _selectBox(context, palette),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                    // 来源应用图标。来源缺失时给中性问号，不硬塞一个微信图标。
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: palette.brandSoft,
                        borderRadius: BorderRadius.circular(AppSpacing.s),
                      ),
                      child: Icon(
                        sourceIconOf(message.origin ?? MessageOrigin.unknown),
                        size: 17,
                        color: palette.brand,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          // 来源在左、时间在右：空间不够时先压来源（详情里有全称），
                          // 时间信息量更大，不会被挤掉。
                          //
                          // 两边都用 Flexible（松紧）：空间够时各自保持原尺寸，
                          // 不够时按比例缩小、时间为省略号——
                          // 否则小屏 + 放大字体下这一行会横向溢出
                          // （批量选择时左侧多了勾选框，空间更紧）。
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: MessageOriginLine(
                                  origin:
                                      message.origin ?? MessageOrigin.unknown,
                                  maxLines: 1,
                                  baseStyle: AppTypography.overline(context)
                                      .copyWith(letterSpacing: 0),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Flexible(
                                child: Text(
                                  messageTimeLabel(message, now),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.caption(context),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            message.captureChannel ==
                                        CaptureChannel.notification &&
                                    message.originalText.trim().isNotEmpty &&
                                    (NotificationContentPolicy.contentWithoutSource(
                                              message.originalText,
                                              groupName:
                                                  message.origin?.groupName,
                                              sender: message.origin?.sender,
                                              notificationTitle:
                                                  message.notificationTitle,
                                            ) !=
                                            message.originalText.trim() ||
                                        message.messageSummary.trim().isEmpty ||
                                        message.messageSummary.trim() ==
                                            message.notificationTitle.trim() ||
                                        message.messageSummary.trim() ==
                                            message.origin?.groupName?.trim() ||
                                        message.messageSummary.trim() ==
                                            message.origin?.sender?.trim() ||
                                        RegExp(
                                          r'^(?:通知|提醒|任务通知|作业通知|考试通知|考试安排|考试信息|任务安排)$',
                                        ).hasMatch(
                                          message.messageSummary.trim(),
                                        ) ||
                                        !message.originalText.contains(
                                          message.messageSummary.trim(),
                                        ))
                                ? NotificationContentPolicy.summary(
                                    message.originalText,
                                    groupName: message.origin?.groupName,
                                    sender: message.origin?.sender,
                                    notificationTitle:
                                        message.notificationTitle,
                                  )
                                : message.displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.body(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                // 类型标签只在**真的识别出来**的时候出现。
                // 待处理消息通常是 null——那就什么都不显示，不占位、不猜。
                if (message.arrangementType != null) ...<Widget>[
                  const SizedBox(height: AppSpacing.s),
                  Padding(
                    padding: const EdgeInsets.only(left: 46),
                    child: ArrangementTypeTag(type: message.arrangementType!),
                  ),
                ],
              ],
            ),
          ),
          // 选择模式下不显示单条动作：批量删除只有一个入口，
          // 免得用户在选择过程中顺手删掉一条没选中的。
          if (!selectionMode) ...<Widget>[
            Divider(height: 1, color: palette.divider),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.xs,
              ),
              child: Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                children: <Widget>[
                  if (onConvert != null)
                    MessageCardAction(
                      label: '转为清单',
                      icon: Icons.playlist_add_check_rounded,
                      tone: MessageCardActionTone.brand,
                      onPressed: onConvert!,
                    ),
                  if (onDelete != null)
                    MessageCardAction(
                      label: '删除',
                      icon: Icons.delete_outline_rounded,
                      tone: MessageCardActionTone.danger,
                      onPressed: () => _requestDelete(),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );

    // 选择模式下不挂左滑删除：批量删除只有一个入口，避免误删。
    if (selectionMode || (onDelete == null && onConvert == null)) {
      return card;
    }

    // 左滑删除（二次确认）、右滑转为清单：两侧共用同一套位移状态机。
    return SwipeConfirmCard(
      key: ValueKey<String>(message.id),
      onDismissed: onDelete,
      onConfirmEnd: onDelete == null
          ? null
          : () async {
              final Future<bool> Function()? ask = onConfirmDelete;
              if (ask == null) {
                return true;
              }
              return ask();
            },
      onStartAction: onConvert == null
          ? null
          : () async {
              onConvert!();
            },
      startBackground: onConvert == null
          ? null
          : _SwipeBackground(
              alignment: Alignment.centerLeft,
              color: palette.brandFill,
              icon: Icons.playlist_add_check_rounded,
              label: '转为清单',
            ),
      endBackground: _SwipeBackground(
        alignment: Alignment.centerRight,
        color: palette.danger,
        icon: Icons.delete_outline_rounded,
        label: '删除',
      ),
      child: card,
    );
  }
}

/// 来源应用的图标。抽成函数是因为卡片和详情面板都要用，且规则必须一致。
IconData sourceIconOf(MessageOrigin origin) {
  switch (origin.app) {
    case MessageSource.wechat:
      return Icons.chat_bubble_outline_rounded;
    case MessageSource.qq:
      return Icons.forum_outlined;
    case MessageSource.sms:
      return Icons.sms_outlined;
    case MessageSource.campus:
      return Icons.account_balance_outlined;
    case MessageSource.manual:
      return Icons.edit_note_outlined;
    // 项目五新增的来源：系统通知里常见但不属于上面几类。
    case MessageSource.wecom:
      return Icons.business_center_outlined;
    case MessageSource.dingtalk:
      return Icons.notifications_active_outlined;
    case MessageSource.feishu:
      return Icons.flight_takeoff_rounded;
    case MessageSource.chaoxing:
      return Icons.school_outlined;
    case MessageSource.other:
      return Icons.apps_rounded;
    case null:
      // 枚举没覆盖但有应用名（系统通知里映射出来的任意应用）。
      return origin.hasApp
          ? Icons.notifications_outlined
          : Icons.help_outline_rounded;
  }
}

/// 卡片右上角的时间文案：接收时间，缺失时明确写「接收时间未知」。
///
/// 消息记录理论上总有 `receivedAt`；但种子 / 迁移数据不保证，
/// 这时写「未知」而不是拿「现在」顶上——那会凭空造一个时间。
String messageTimeLabel(Arrangement message, DateTime now) {
  final DateTime? at = message.receivedAt;
  if (at == null) {
    return '接收时间未知';
  }
  return AppDateUtils.relativeLabel(at, now);
}

/// 三类标签的统一渲染（颜色与文案只在这里定义一次）。
class ArrangementTypeTag extends StatelessWidget {
  const ArrangementTypeTag({super.key, required this.type});

  final ArrangementType type;

  static StatusTone toneOf(ArrangementType type) {
    switch (type) {
      case ArrangementType.exam:
        return StatusTone.exam;
      case ArrangementType.task:
        return StatusTone.brand;
      case ArrangementType.personal:
        return StatusTone.personal;
    }
  }

  @override
  Widget build(BuildContext context) {
    return StatusTag(label: type.label, tone: toneOf(type), compact: true);
  }
}

/// 卡片上的一个文字动作。
enum MessageCardActionTone { brand, neutral, danger }

class MessageCardAction extends StatelessWidget {
  const MessageCardAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.tone = MessageCardActionTone.neutral,
  });

  final String label;
  final VoidCallback onPressed;
  final IconData? icon;
  final MessageCardActionTone tone;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color ink = switch (tone) {
      MessageCardActionTone.brand => palette.brandInk,
      MessageCardActionTone.danger => palette.dangerInk,
      MessageCardActionTone.neutral => palette.textSecondary,
    };
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        borderRadius: AppRadius.buttonBorder,
        child: InkWell(
          onTap: onPressed,
          borderRadius: AppRadius.buttonBorder,
          child: ConstrainedBox(
            // 最小 36dp：文字按钮也要能被手指稳稳点中，
            // 1.35 倍字体时跟着长高，不裁字。
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s + 2,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    Icon(icon, size: 15, color: ink),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    label,
                    style: AppTypography.caption(context)
                        .copyWith(color: ink, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 滑动漏出的底层操作图标。
class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 20, color: palette.onBrand),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: AppTypography.bodyStrong(context)
                .copyWith(color: palette.onBrand, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
