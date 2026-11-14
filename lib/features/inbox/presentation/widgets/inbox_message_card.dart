import 'package:flutter/material.dart';

import '../../../../../core/utils/date_utils.dart';
import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/status_tag.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/inbox_message.dart';

/// 收集箱消息卡片：来源、摘要、时间、识别状态、是否已转任务。
class InboxMessageCard extends StatelessWidget {
  const InboxMessageCard({
    super.key,
    required this.message,
    required this.now,
    required this.onTap,
  });

  final InboxMessage message;
  final DateTime now;
  final VoidCallback onTap;

  IconData _sourceIcon() {
    switch (message.source) {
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
    }
  }

  StatusTone _statusTone() {
    switch (message.status) {
      case MessageStatus.pending:
        return StatusTone.warning;
      case MessageStatus.recognized:
        return StatusTone.info;
      case MessageStatus.converted:
        return StatusTone.success;
      case MessageStatus.archived:
        return StatusTone.neutral;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(AppSpacing.s),
            ),
            child: Icon(_sourceIcon(), size: 18, color: palette.brand),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        message.sourceLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.overline(context)
                            .copyWith(letterSpacing: 0),
                      ),
                    ),
                    Text(
                      AppDateUtils.relativeLabel(message.receivedAt, now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.overline(context).copyWith(
                        fontSize: 10,
                        letterSpacing: 0,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  message.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context).copyWith(fontSize: 14),
                ),
                const SizedBox(height: AppSpacing.s),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.xs,
                  children: <Widget>[
                    StatusTag(
                      label: message.statusLabel,
                      tone: _statusTone(),
                      compact: true,
                    ),
                    if (message.convertedToTask)
                      const StatusTag(
                        label: '已转任务',
                        tone: StatusTone.success,
                        compact: true,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Icon(Icons.chevron_right_rounded,
              size: 18, color: palette.textHint),
        ],
      ),
    );
  }
}
