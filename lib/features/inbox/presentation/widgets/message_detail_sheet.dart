import 'package:flutter/material.dart';

import '../../../../core/utils/app_clock.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_buttons.dart';
import '../../../../design_system/components/message_body_view.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/message_origin.dart';
import '../../../ai_takeover/data/ai_takeover_store.dart';
import '../../../ai_takeover/domain/takeover_change_matcher.dart';
import '../message_presentation.dart';

/// 详情里能触发的动作。面板只负责把选择 pop 出去，真正的写入由调用方执行：
/// 两层路由同时在场时，系统返回键会先关掉上面那层（面板），
/// 页面拿不到结果反而更安全（与回收站详情同一套做法）。
///
/// B7 多了两个与 AI 草稿有关的动作：
/// - [confirmDraft]：确认 AI 给的内容 → 打开统一安排设置（可改三类型 / 时间 / 耗时）；
/// - [discardDraft]：不采用 → 只删草稿，消息仍是待处理。
enum MessageDetailAction {
  convert,
  markProcessed,
  delete,
  openArrangement,
  openPossibleChange,
  confirmDraft,
  discardDraft,
}

/// 消息详情（B3）。
///
/// 四条硬要求：
/// 1. **只显示原文**。摘要只是列表卡片上的短标题，详情里再出现一次等于
///    同一句话说两遍；原文为空时如实写「暂无原文」，绝不拿摘要顶上。
///    **原文逐字渲染**：不 trim、不折行、不替换标点——长正文在面板里滚动
///    查看（2026-11-29 修掉了整段 `.trim()` 吃首尾空行的问题）。
/// 2. **来源四件套齐全**（应用 / 类型 / 群名 / 发送人）。缺字段写「未知」，
///    一个字段都没有时说「来源未知」，不摆四行「未知」。
/// 3. **处理结果只说这五种**：待处理 / 已转为清单 / 已转化为已处理 /
///    关联安排已删除 / 已进入回收站。旧的过程态一律不再出现。
/// 4. 有有效安排时给一个入口，没有就不给——不摆一个点了没反应的按钮。
///
/// 项目五补充两条：
/// - 通知来源的消息要说清「内容来自系统通知，可能不完整」，这句话跟着原文；
/// - 系统的原始标题与本地生成的列表标题**分两行**，各自说明用途，
///   避免用户把「小明」这种发送人当成消息标题。
class MessageDetailSheet extends StatelessWidget {
  const MessageDetailSheet({
    super.key,
    required this.message,
    this.draft,
    this.possibleChange,
  });

  final Arrangement message;

  /// AI 接管给出的待确认内容（B7）。null = 没有草稿（接管未开启 / 已确认）。
  ///
  /// 草稿**不是**消息状态：这块内容只在这里显示，不写进消息、不进清单、
  /// 不进日历。面板上的按钮才是唯一能把它变成正式安排的地方。
  final AiDraft? draft;
  final Arrangement? possibleChange;

  static Future<MessageDetailAction?> show(
    BuildContext context, {
    required Arrangement message,
    AiDraft? draft,
    Arrangement? possibleChange,
  }) {
    return AppBottomSheet.show<MessageDetailAction>(
      context,
      title: '消息详情',
      // 副标题只写应用 + 接收时间：完整来源在下方的来源块里逐行列出。
      // 项目五起用 `appLabel`（优先显示由包名映射出的真名），
      // 而不是只认枚举标签——系统通知可能来自枚举没覆盖的应用。
      subtitle:
          '${message.origin?.appLabel ?? '来源未知'}'
          ' · ${_receivedLabel(message)}',
      child: MessageDetailSheet(
        message: message,
        draft: draft,
        possibleChange: possibleChange,
      ),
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
    final bool canConvert =
        message.hasMessage &&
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
        // 长原文在面板内部滚动（AppBottomSheet 已套 SingleChildScrollView）。
        // **原样输出**：不 trim、不折行、不替换标点。
        //
        // V2.18：有结构化消息时按条展示（发送人与正文一一对应），
        // 没有时才整段显示原文；历史数据写明「当时没有逐条记录」。
        MessageBodyView(
          text: message.originalText,
          lines: message.messageLines,
          extraText: message.notificationExtraText,
          bodyMerged: message.bodyMerged,
          linesUnknown: message.messageLinesUnknown,
          fromNotification:
              message.captureChannel == CaptureChannel.notification,
        ),
        // 通知来源的正文必须当场交代"它可能不完整"：
        // 通知栏里的文本是应用**愿意公开**的那一段，TaskFlow 看不到应用内部
        // 的完整聊天，也绝不替它补写。这句话跟着原文走，而不是藏在页面底部。
        const SizedBox(height: AppSpacing.l),
        Text(
          '来源信息',
          style: AppTypography.overline(context).copyWith(letterSpacing: 0),
        ),
        const SizedBox(height: AppSpacing.s),
        MessageOriginBlock(
          origin: message.origin ?? MessageOrigin.unknown,
          // 系统通知来的消息：缺的字段是「系统没给」，不是「我们没填」。
          missingSuffix: message.captureChannel == CaptureChannel.notification
              ? '未提供'
              : '未知',
        ),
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
        if (message.captureChannel == CaptureChannel.notification) ...<Widget>[
          if (message.notificationTitle.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            _DetailRow(label: '系统标题', value: message.notificationTitle),
          ],
        ],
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
        if (canConvert && possibleChange != null) ...<Widget>[
          Text(
            '可能关联：${possibleChange!.displayTitle}',
            style: AppTypography.bodyStrong(context),
          ),
          Text(
            '原安排：${possibleChange!.dueAt == null ? '时间未设置' : AppDateUtils.dayOnlyLabel(possibleChange!.dueAt!, AppClock.now()) + (possibleChange!.dueHasTime ? ' ${AppDateUtils.timeLabel(possibleChange!.dueAt!)}' : '')}${possibleChange!.location.isEmpty ? '' : ' · ${possibleChange!.location}'}',
          ),
          if (TakeoverChangeMatcher.changeFragment(message.originalText)
              case final fragment?)
            Text('新通知：$fragment'),
          TextButton(
            onPressed: () =>
                Navigator.of(context)
                    .pop(MessageDetailAction.openPossibleChange),
            child: const Text('查看并手动修改'),
          ),
          const SizedBox(height: AppSpacing.s),
        ],
        // AI 接管的待确认内容（B7）。只在「待处理 + 有草稿」时出现——
        // 已处理的消息不该再挂一块「AI 建议」。
        if (draft != null && canConvert) ...<Widget>[
          _AiDraftBlock(
            draft: draft!,
            onConfirm: () =>
                Navigator.of(context).pop(MessageDetailAction.confirmDraft),
            onDiscard: () =>
                Navigator.of(context).pop(MessageDetailAction.discardDraft),
          ),
          const SizedBox(height: AppSpacing.l),
        ],
        if (canConvert) ...<Widget>[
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
                  onPressed: () =>
                      Navigator.of(context)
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

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: AppTypography.caption(context)),
        ),
        Expanded(child: Text(value, style: AppTypography.body(context))),
      ],
    ),
  );
}

class _AiDraftBlock extends StatelessWidget {
  const _AiDraftBlock({
    required this.draft,
    required this.onConfirm,
    required this.onDiscard,
  });

  final AiDraft draft;
  final VoidCallback onConfirm;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: const Key('message-ai-draft'),
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: dark ? palette.surfaceAlt : palette.surfaceMuted,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: palette.brand.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.auto_awesome_rounded,
                size: AppSpacing.iconSmall,
                color: palette.brandInk,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '建议安排 · 待确认',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyStrong(context),
                ),
              ),
              Text(
                '匹配度 · ${draft.ruleMatchLabel}',
                style: AppTypography.caption(context)
                    .copyWith(color: palette.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              StatusTag(
                label: draft.hasType ? draft.type!.label : '无法判断类型',
                tone: draft.hasType ? _toneOf(draft.type!) : StatusTone.warning,
                icon: Icons.sell_outlined,
              ),
              StatusTag(label: '需要你确认', tone: StatusTone.warning),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(draft.reason, style: AppTypography.caption(context)),
          const SizedBox(height: AppSpacing.s),
          _row(context, '名称', draft.title.isEmpty ? '未识别到名称' : draft.title),
          _row(context, '时间', _timeLabel()),
          if (draft.dueAt != null && draft.timeEvidence != null)
            _row(context, '时间依据', '「${draft.timeEvidence}」'),
          _row(
            context,
            '预计耗时',
            draft.durationMinutes == null
                ? '未识别到，确认时可以自己填'
                : '${draft.durationMinutes} 分钟',
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '不采用',
                  height: AppSpacing.smallButtonHeight,
                  onPressed: onDiscard,
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: PrimaryButton(
                  label: '确认并设置安排',
                  height: AppSpacing.smallButtonHeight,
                  icon: Icons.tune_rounded,
                  onPressed: onConfirm,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
      ),
    );
  }

  String _timeLabel() {
    final DateTime? due = draft.dueAt;
    if (due == null) {
      return draft.timeNote ?? '原文没有可识别的时间，确认时自己选';
    }
    final String day = AppDateUtils.dayOnlyLabel(due, AppClock.now());
    if (!draft.dueHasTime) {
      return '$day（未指定具体时间）';
    }
    return '$day ${AppDateUtils.timeLabel(due)}';
  }

  Widget _row(BuildContext context, String label, String value) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 60,
            child: Text(label, style: AppTypography.caption(context)),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTypography.caption(context).copyWith(
                color: palette.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static StatusTone _toneOf(ArrangementType type) {
    switch (type) {
      case ArrangementType.exam:
        return StatusTone.exam;
      case ArrangementType.task:
        return StatusTone.info;
      case ArrangementType.personal:
        return StatusTone.personal;
    }
  }
}
