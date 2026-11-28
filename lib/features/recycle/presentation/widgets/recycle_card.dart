import 'package:flutter/material.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';

/// 回收站里的一条消息（紧凑卡片）。
///
/// 密度按用户给的口径：**单屏 6–7 条**、卡片 64–72dp、标题 13sp、
/// 辅助 11sp、上下内边距 8dp。所以这里刻意和控制台里其它卡片不同：
///
/// - 不显示原消息长正文（要看得点进详情）；
/// - 标题最多两行，辅助信息**只有一行**；
/// - 删除时间和「还剩 X 天」挤在同一行：左边（类型 · 删除时间 · 来源）
///   可以省略，右边（还剩几天）**永远完整**——它是这张卡片上最不该被截掉的字。
///
/// 高度用 [BoxConstraints.minHeight] 而不是写死 `height`：1.35 倍字体下
/// 两行标题必然撑高，写死就会裁字。正常字号下仍是 64dp 起，密度不受影响。
class RecycleCard extends StatelessWidget {
  const RecycleCard({
    super.key,
    required this.arrangement,
    required this.now,
    required this.onTap,
  });

  final Arrangement arrangement;

  /// 传入而不是内部取 [DateTime.now]：测试要能注入固定时间。
  final DateTime now;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 类型**不补默认值**：从未生成过安排的回收站消息本来就没有类型，
    // 强行写成「个人安排」等于替用户做了一次分类判断，而且他还没机会改。
    // 空就不显示这一段，恢复到清单时让用户在表单里选。
    final ArrangementType? type = arrangement.arrangementType;
    final DateTime? deletedAt = arrangement.deletedAt;
    // 已经过期但还没被清理掉的那一瞬间，显示「还剩 0 天」比显示负数好。
    final bool fromChecklist = arrangement.purgeAsChecklist;
    final bool autoPurge = arrangement.autoPurgeEligible;
    final bool legacy = !autoPurge;
    final String policyNote = switch (arrangement.recycleRetentionPolicy) {
      RecycleRetentionPolicy.legacyChecklist30 => '旧清单按 30 天',
      RecycleRetentionPolicy.legacyMessage7 => '旧消息按 7 天',
      _ => '',
    };
    final int days = arrangement.remainingDays(now);
    // 手动安排没有消息来源，不写「来源未知」——那会让人以为数据丢了。
    final String source = arrangement.hasMessage
        ? (arrangement.origin?.compactLabel ?? '来源未知')
        : '手动创建';
    // 辅助行里类型是可选项，所以用列表拼，别留下「 · 删除」这种残句。
    final String meta = <String>[
      if (type != null) _typeLabel(type),
      if (policyNote.isNotEmpty) policyNote,
      if (fromChecklist && policyNote.isEmpty) '清单删除',
      if (legacy) '历史记录',
      deletedAt == null
          ? '删除时间未知'
          : '${AppDateUtils.shortDayLabel(deletedAt)} 删除',
      source,
    ].join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.cardBorder,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          // 上下 8dp 是密度的关键；左右给 14 让文字不至于贴边。
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m + 2,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: AppRadius.cardBorder,
            border: Border.all(color: palette.divider),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      // 标题取值链在数据层：安排名 → 消息摘要 → 原文首行 →
                      // 「（无名称）」。从未生成过安排的消息以前只显示
                      // 「（无名称）」，等于什么都没说——现在能看见摘要。
                      arrangement.displayTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.bodyStrong(context).copyWith(
                        fontSize: 13,
                        // 行高收到 1.3：两行标题 + 一行辅助在 64dp 里才站得住。
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.caption(context).copyWith(
                              fontSize: 11,
                              height: 1.2,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs + 2),
                        // 右侧不参与省略：剩余天数是这张卡片上最该看清的信息。
                        Text(
                          legacy ? '不自动清理' : '还剩 $days 天',
                          maxLines: 1,
                          style: AppTypography.caption(context).copyWith(
                            fontSize: 11,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: legacy
                                ? palette.textHint
                                : (days <= 1
                                    ? palette.dangerInk
                                    : palette.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: AppSpacing.iconSmall,
                color: palette.textHint,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 三类标签，与清单 / 概览 / 日历同一套措辞（V2.7 只允许这三个）。
  static String _typeLabel(ArrangementType type) {
    switch (type) {
      case ArrangementType.exam:
        return '考试';
      case ArrangementType.task:
        return '任务';
      case ArrangementType.personal:
        return '个人安排';
    }
  }
}
