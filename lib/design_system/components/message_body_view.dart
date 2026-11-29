import 'package:flutter/material.dart';

import '../../core/utils/app_clock.dart';
import '../../core/utils/date_utils.dart';
import '../../shared/models/message_line.dart';
import '../colors.dart';
import '../radius.dart';
import '../spacing.dart';
import '../typography.dart';

/// 消息原文的统一渲染（V2.18）。
///
/// ## 为什么单独抽出来
///
/// 同一段原文要在四个地方出现：消息详情、转清单面板的「原消息」、已处理
/// 消息详情、回收站详情。只要有一处自己拼排版，「谁说了哪句」就会在那一处
/// 变形。这里定一次，四处共用。
///
/// ## 三种形态
///
/// 1. **有结构化消息**：逐条列出「发送人 · 时间」+ 正文，发送人与正文一一对应；
/// 2. **没有结构化消息**：照原样显示 [text]（保留换行、空行、表情）；
/// 3. **历史数据**：V2.17 及以前没有逐条记录，如实写「未记录」，不反推。
///
/// ## 一条不许越界
///
/// 这里**只显示**，不改写任何一行：不 trim、不折行、不替换标点。
/// 合并过的正文会明确标注「合并」，绝不说成应用内部的完整聊天原文。
class MessageBodyView extends StatelessWidget {
  const MessageBodyView({
    super.key,
    required this.text,
    this.lines = const <MessageLine>[],
    this.extraText = '',
    this.bodyMerged = false,
    this.linesUnknown = false,
    this.fromNotification = false,
    this.showHeader = true,
  });

  /// 合并后的正文（`Arrangement.originalText`）。
  final String text;

  /// 结构化消息，按系统给的顺序。
  final List<MessageLine> lines;

  /// 结构化消息之外、系统另外提供的文本。
  final String extraText;

  /// 正文是否由多个系统字段合并而成。
  final bool bodyMerged;

  /// 是否是「历史数据没有逐条记录」。
  final bool linesUnknown;

  /// 是否来自系统通知（决定那几句边界说明出不出现）。
  final bool fromNotification;

  /// 是否显示「原文」小标题（转清单面板里已有分节标题时可以不显示）。
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    if (lines.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (text.trim().isEmpty)
            Text(
              '暂无原文',
              style: AppTypography.body(context).copyWith(color: palette.textHint),
            )
          else
            SelectableText(text, style: AppTypography.body(context)),
          if (fromNotification && linesUnknown) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            _Note(
              '这条消息是升级前收到的历史数据：当时还没有逐条记录，'
              '无法判断系统给过几条消息、分别是谁说的。原文按当时收到的样子保留，'
              '没有反向补写。',
            ),
          ],
          if (fromNotification && bodyMerged) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            _Note(
              '这段正文由系统通知里的多个字段合并而成：只去掉了完全重复的行，'
              '其余一字未改，也没有重新排序。它不是应用内部的完整聊天原文。',
            ),
          ],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '系统通知里的 ${lines.length} 条消息（按系统给出的顺序）',
          style: AppTypography.caption(context).copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: AppSpacing.s),
        for (int i = 0; i < lines.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.s),
          _MessageLineTile(line: lines[i]),
        ],
        if (extraText.trim().isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.m),
          Text(
            '系统通知里另外提供的文本',
            style: AppTypography.caption(context)
                .copyWith(color: palette.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(extraText, style: AppTypography.body(context)),
          const SizedBox(height: AppSpacing.xs),
          _Note('这段内容不属于上面任何一条消息，系统没有给出它和消息的对应关系。'),
        ],
        if (fromNotification) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          _Note('这些是通知栏实际携带的内容，不是应用内部的完整聊天记录。'),
        ],
      ],
    );
  }
}

class _MessageLineTile extends StatelessWidget {
  const _MessageLineTile({required this.line});

  final MessageLine line;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final String sender = line.hasSender
        ? line.sender!.trim()
        : '发送人未提供';
    final String time = line.hasSentAt
        ? AppDateUtils.relativeLabel(line.sentAt!, AppClock.now())
        : '时间未提供';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: dark ? palette.surfaceAlt : palette.surfaceMuted,
        borderRadius: AppRadius.cardBorder,
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            spacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                sender,
                style: AppTypography.caption(context).copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w600,
                  // 缺发送人时用斜体：这是占位，不是读到的名字。
                  fontStyle: line.hasSender ? FontStyle.normal : FontStyle.italic,
                ),
              ),
              Text('·', style: AppTypography.caption(context)),
              Text(
                time,
                style: AppTypography.caption(context).copyWith(
                  color: palette.textSecondary,
                  fontStyle: line.hasSentAt ? FontStyle.normal : FontStyle.italic,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(
            line.text.isEmpty ? '（这条消息没有正文）' : line.text,
            style: AppTypography.body(context),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTypography.caption(context)
          .copyWith(color: context.palette.textHint),
    );
  }
}
