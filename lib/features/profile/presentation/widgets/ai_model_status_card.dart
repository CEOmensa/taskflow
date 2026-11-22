import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';

/// 「我的」页面第一块：**AI 模型状态面板**（策划案 2.4 / 一）。
///
/// ## 文案原则（重要）
///
/// 项目一没有接入任何本地模型，也没有后台推理进程。所以这里：
/// - 状态固定是「未接入」，不显示「待机中 / 加载中」这类看起来正在跑的状态；
/// - 不显示任何伪造的参数量、显存占用、推理耗时；
/// - 「推理方式」写「预设规则（演示）」，因为 AI 助手里那些回复确实是
///   [AiMockData] 按关键词返回的，不是模型生成的。
///
/// 换成真实模型（项目六）时，这个面板只需要改这三个字段的值。
class AiModelStatusCard extends StatelessWidget {
  const AiModelStatusCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: palette.brandSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.memory_rounded,
                  size: 19,
                  color: palette.brandInk,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Text('AI 模型', style: AppTypography.cardTitle(context)),
              ),
              const StatusTag(
                label: '未接入',
                tone: StatusTone.neutral,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          _row(context, '模型状态', '未加载本地模型', palette.textSecondary),
          const SizedBox(height: 6),
          _row(context, '回复来源', '预设规则 · 演示', palette.textSecondary),
          const SizedBox(height: 6),
          _row(context, '数据位置', '仅本机（加密数据库）', palette.textSecondary),
          const SizedBox(height: AppSpacing.m),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.m,
              vertical: AppSpacing.s,
            ),
            decoration: BoxDecoration(
              // 深色主题下不用 brandSoft（会和卡片底色糊在一起），用中性底。
              color: dark ? palette.surfaceAlt : palette.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '演示模式：本地模型导入与真实推理将在后续版本开放。'
              '当前 AI 助手的回复由本地规则生成，不联网、不上传数据。',
              style: AppTypography.caption(context).copyWith(
                color: palette.textSecondary,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value,
    Color valueColor,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 72,
          child: Text(label, style: AppTypography.caption(context)),
        ),
        Expanded(
          child: Text(
            value,
            style: AppTypography.caption(context).copyWith(
              color: valueColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
