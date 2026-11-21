import 'package:flutter/material.dart';

import '../../../../core/utils/app_clock.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_buttons.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/message_origin.dart';
import '../message_presentation.dart';

/// 详情里能触发的动作。面板只负责把选择 pop 出去，真正的写入由调用方执行：
/// 两层路由同时在场时，系统返回键会先关掉上面那层（面板），
/// 页面拿不到结果反而更安全（与回收站详情同一套做法）。
enum MessageDetailAction { convert, markProcessed, delete, openArrangement }

/// 消息详情（B3）。
///
/// 四条硬要求：
/// 1. **只显示原文**。摘要只是列表卡片上的短标题，详情里再出现一次等于
///    同一句话说两遍；原文为空时如实写「暂无原文」，绝不拿摘要顶上。
/// 2. **来源四件套齐全**（应用 / 类型 / 群名 / 发送人）。缺字段写「未知」，
///    一个字段都没有时说「来源未知」，不摆四行「未知」。
/// 3. **处理结果只说这五种**：待处理 / 已转为清单 / 已转化为已处理 /
///    关联安排已删除 / 已进入回收站。旧的过程态一律不再出现。
/// 4. 有有效安排时给一个入口，没有就不给——不摆一个点了没反应的按钮。
class MessageDetailSheet extends StatelessWidget {
  const MessageDetailSheet({super.key, required this.message});

  final Arrangement message;

  static Future<MessageDetailAction?> show(
    BuildContext context, {
    required Arrangement message,
  }) {
    return AppBottomSheet.show<MessageDetailAction>(
      context,
      title: '消息详情',
      // 副标题只写应用 + 接收时间：完整来源在下方的来源块里逐行列出。
      subtitle: '${message.origin?.app?.label ?? '来源未知'}'
          ' · ${_receivedLabel(message)}',
      child: MessageDetailSheet(message: message),
    );
  }

  static String _receivedLabel(Arrangement message) {
    final DateTime? at = message.receivedAt;
    if (at == null) {
      return '接收时间未知';
    }
    return AppDateUtils.relativeLabel(at, AppClock.now());
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final MessageResult result = messageResultOf(message);
    final bool canConvert = message.hasMessage &&
        !message.isRecycled &&
        message.messageState == MessageState.pending &&
        message.arrangementState == ArrangementState.none;
    final bool hasArrangement = message.isActive;
    // B4 起三类安排都有同一个详情页，不再只对任务型开放。
    final bool canOpenArrangement = hasArrangement;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          '原文',
          style: AppTypography.overline(context).copyWith(letterSpacing: 0),
        ),
        const SizedBox(height: AppSpacing.s),
        if (message.originalText.trim().isNotEmpty)
          // 长原文在面板内部滚动（AppBottomSheet 已套 SingleChildScrollView），
          // 不会把面板撑出屏幕。
          SelectableText(
            message.originalText.trim(),
            style: AppTypography.body(context),
          )
        else
          Text(
            '暂无原文',
            style: AppTypography.body(context).copyWith(color: palette.textHint),
          ),
        const SizedBox(height: AppSpacing.l),
        Text(
          '来源信息',
          style: AppTypography.overline(context).copyWith(letterSpacing: 0),
        ),
        const SizedBox(height: AppSpacing.s),
        MessageOriginBlock(origin: message.origin ?? MessageOrigin.unknown),
        const SizedBox(height: AppSpacing.l),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 64,
              child: Text('接收时间', style: AppTypography.caption(context)),
            ),
            Expanded(
              child: Text(
                message.receivedAt == null
                    ? '未知'
                    : '${AppDateUtils.fullDayLabel(message.receivedAt!)} '
                        '${AppDateUtils.timeLabel(message.receivedAt!)}',
                style: AppTypography.body(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.l),
        // 处理结果：一行说清「它现在算什么」。
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              result.icon,
              size: AppSpacing.iconSmall + 2,
              color: _inkOf(context, result.tone),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                _resultText(message, result),
                style: AppTypography.caption(context)
                    .copyWith(color: _inkOf(context, result.tone)),
              ),
            ),
          ],
        ),
        if (hasArrangement) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.link_rounded,
                size: AppSpacing.iconSmall + 2,
                color: palette.textSecondary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  // 类目要写在行里：同一条消息转成考试还是任务，
                  // 决定用户接下来去哪儿找它。B4 起三类都能点进详情页，
                  // 所以不再有「请在日历中查看」这种半截提示。
                  message.arrangementType == null
                      ? '关联安排：${message.displayTitle}'
                      : '关联安排：${message.displayTitle}'
                          '（${message.arrangementType!.label}）',
                  style: AppTypography.caption(context)
                      .copyWith(color: palette.textSecondary),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.l),
        if (canConvert) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '转化为已处理',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () => Navigator.of(context)
                      .pop(MessageDetailAction.markProcessed),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  label: '转为清单',
                  icon: Icons.playlist_add_check_rounded,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () =>
                      Navigator.of(context).pop(MessageDetailAction.convert),
                ),
              ),
            ],
          ),
        ] else if (canOpenArrangement) ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '删除',
                  icon: Icons.delete_outline_rounded,
                  dangerous: true,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () =>
                      Navigator.of(context).pop(MessageDetailAction.delete),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  label: '查看关联安排',
                  icon: Icons.open_in_new_rounded,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () => Navigator.of(context)
                      .pop(MessageDetailAction.openArrangement),
                ),
              ),
            ],
          ),
        ] else
          SecondaryButton(
            label: '删除',
            icon: Icons.delete_outline_rounded,
            dangerous: true,
            height: AppSpacing.smallButtonHeight + 4,
            onPressed: () =>
                Navigator.of(context).pop(MessageDetailAction.delete),
          ),
        // 待处理消息详情：三条去路一条都不能少。删除排在两枚主按钮下面，
        // 用完整的「删除」二字（不是只有图标），并且写清去向。
        if (canConvert) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          SecondaryButton(
            label: '删除',
            icon: Icons.delete_outline_rounded,
            dangerous: true,
            height: AppSpacing.smallButtonHeight + 4,
            onPressed: () =>
                Navigator.of(context).pop(MessageDetailAction.delete),
          ),
        ],
        const SizedBox(height: AppSpacing.s),
        // 删除的去向必须写在按钮旁边，而不是等用户点开确认框才知道。
        Text(
          '删除后将移入回收站，保留 7 天，期间可以恢复到清单。',
          style: AppTypography.caption(context)
              .copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: AppSpacing.m),
        Text(
          '演示数据：消息与安排都只存在当前运行会话里，退出应用后恢复初始状态。',
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
      ],
    );
  }

  /// 处理结果文案。三种「已处理」都说清楚，别让用户猜。
  static String _resultText(Arrangement message, MessageResult result) {
    if (result.tone == MessageResultTone.converted) {
      return '${result.label}「${message.displayTitle}」';
    }
    return result.label;
  }

  static Color _inkOf(BuildContext context, MessageResultTone tone) {
    final AppPalette palette = context.palette;
    switch (tone) {
      case MessageResultTone.converted:
        return palette.successInk;
      case MessageResultTone.deleted:
        return palette.warningInk;
      case MessageResultTone.recycled:
        return palette.dangerInk;
      case MessageResultTone.pending:
        return palette.brandInk;
      case MessageResultTone.processed:
        return palette.textSecondary;
    }
  }
}
