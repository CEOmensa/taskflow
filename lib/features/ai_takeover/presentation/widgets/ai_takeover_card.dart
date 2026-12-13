import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../data/ai_takeover_store.dart';

/// 「我的」页面里的 **AI 接管** 卡片（V2.7 B7）。
///
/// 只负责显示与跳转，**不持有任何状态**：开关和模式都在
/// [AiTakeoverStore]，所以「消息」页面那处入口永远显示同一句话。
/// 两个页面各存一份状态一定会出现「这边开、那边关」。
class AiTakeoverCard extends StatelessWidget {
  const AiTakeoverCard({super.key, required this.enabled, this.onTap});

  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppCard(
      key: const Key('profile-ai-takeover'),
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
                  Icons.auto_mode_rounded,
                  size: 19,
                  color: palette.brandInk,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Text('AI 接管', style: AppTypography.cardTitle(context)),
              ),
              StatusTag(
                label: enabled ? '已开启' : '已关闭',
                tone: enabled ? StatusTone.success : StatusTone.neutral,
                compact: true,
              ),
              const SizedBox(width: AppSpacing.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.textHint,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
