import 'package:flutter/material.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/message_origin.dart';
import '../message_presentation.dart';
import 'inbox_message_card.dart';

/// 已处理消息卡片（B3 二级列表）。
///
/// 与待处理卡片的分工：这一张**不给去路**，只回答三个问题——
/// 这条消息是什么、什么时候收到的、它跟安排现在是什么关系。
/// 去路（查看原消息 / 查看关联安排 / 删除）都在详情里，
/// 避免用户在已处理列表上误点出一个新安排。
class ProcessedMessageCard extends StatelessWidget {
  const ProcessedMessageCard({
    super.key,
    required this.message,
    required this.now,
    required this.onTap,
  });

  final Arrangement message;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final MessageResult result = messageResultOf(message);

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: palette.neutralSoft,
                  borderRadius: BorderRadius.circular(AppSpacing.s),
                ),
                child: Icon(
                  sourceIconOf(message.origin ?? MessageOrigin.unknown),
                  size: 17,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      message.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.body(context),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: MessageOriginLine(
                            origin: message.origin ?? MessageOrigin.unknown,
                            maxLines: 1,
                            baseStyle: AppTypography.overline(context)
                                .copyWith(letterSpacing: 0),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          message.receivedAt == null
                              ? '接收时间未知'
                              : AppDateUtils.relativeLabel(
                                  message.receivedAt!,
                                  now,
                                ),
                          maxLines: 1,
                          style: AppTypography.caption(context),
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
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: <Widget>[
              // 三类标签：识别出来才有，没有就不占位。
              if (message.arrangementType != null)
                ArrangementTypeTag(type: message.arrangementType!),
              // 「是否存在关联安排」必须一眼看出来——用户点进来常常就是为了
              // 找那条安排。
              StatusTag(
                label: result.label,
                tone: statusToneOf(result.tone),
                compact: true,
                icon: result.icon,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
