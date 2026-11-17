import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/inbox_filter.dart';

/// 概览页第四部分：**消息处理统计**（策划案 2.1 / 三）。
///
/// 验收清单 4.2 明确要求：概览要给「待识别、待确认、疑似重复、已生成任务」
/// 四类统计，并且**点每一项进到对应筛选**。所以这里不是三个装饰性的数字，
/// 而是四个可点的小格子，每格直接带着 [InboxFilter] 跳转。
///
/// 为什么不合并成一个「待处理 N 条」：
/// - 「待确认」要用户做决定，「待识别」是 AI 还没出结果，「疑似重复」要用户
///   判断要不要建——三件事的处理动作完全不同，揉成一个数字等于什么都没说；
/// - 「已生成任务」是**结果**而不是待办，混进待处理里会让人以为还有活没干。
///
/// 数据来自 [DemoInboxStore] 单例，与消息页是同一份，不会出现
/// 「概览说 5 条、点进去 4 条」这种矛盾。
class InboxStatCard extends StatelessWidget {
  const InboxStatCard({
    super.key,
    required this.pending,
    required this.review,
    required this.analyzing,
    required this.duplicate,
    required this.converted,
    required this.onOpenFilter,
  });

  /// 四态之和。用来判断顶部那句「N 条消息等你处理」。
  final int pending;
  final int review;
  final int analyzing;
  final int duplicate;
  final int converted;

  /// 点某个格子时带上的筛选。整卡点击也走这个回调，传 [InboxFilter.pending]。
  final ValueChanged<InboxFilter> onOpenFilter;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool hasPending = pending > 0;

    return AppCard(
      onTap: () => onOpenFilter(InboxFilter.pending),
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: hasPending ? palette.warningSoft : palette.neutralSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.mark_email_unread_outlined,
                  size: 17,
                  color:
                      hasPending ? palette.onWarningSoft : palette.textSecondary,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('消息处理', style: AppTypography.cardTitle(context)),
                    const SizedBox(height: 2),
                    Text(
                      hasPending ? '$pending 条消息等你处理' : '暂时没有待处理消息',
                      style: AppTypography.caption(context),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.textHint,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          // 四个格子两行排：窄屏 + 大字体下一行放四个会挤成省略号，
          // 而这里的数字是概览页最该读清的内容之一。
          Row(
            children: <Widget>[
              _StatCell(
                label: '待识别',
                value: analyzing,
                color: palette.infoInk,
                onTap: () => onOpenFilter(InboxFilter.analyzing),
              ),
              _StatCell(
                label: '待确认',
                value: review,
                color: palette.brandInk,
                onTap: () => onOpenFilter(InboxFilter.review),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Row(
            children: <Widget>[
              _StatCell(
                label: '疑似重复',
                value: duplicate,
                color: palette.warningInk,
                onTap: () => onOpenFilter(InboxFilter.duplicate),
              ),
              _StatCell(
                label: '已生成任务',
                value: converted,
                color: palette.successInk,
                onTap: () => onOpenFilter(InboxFilter.converted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 一格统计：数字 + 标签，整格可点。
class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.label,
    required this.value,
    required this.color,
    required this.onTap,
  });

  final String label;
  final int value;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Expanded(
      child: Semantics(
        button: true,
        label: '$label $value 条，点开查看',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.s,
                vertical: 6,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Text(
                    '$value',
                    style: AppTypography.number(context).copyWith(
                      fontSize: 17,
                      color: value > 0 ? color : palette.textHint,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context),
                    ),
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
