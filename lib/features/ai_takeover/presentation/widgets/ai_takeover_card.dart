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
  const AiTakeoverCard({
    super.key,
    required this.enabled,
    required this.mode,
    this.onTap,
  });

  final bool enabled;
  final AiTakeoverMode mode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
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
          const SizedBox(height: AppSpacing.m),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 72,
                child: Text('当前模式', style: AppTypography.caption(context)),
              ),
              Expanded(
                child: Text(
                  // 关闭时也把模式写出来：用户下次打开时正是按这个模式跑，
                  // 藏起来会让他以为「先确认」是默认。
                  '${mode.label}${enabled ? '' : '（关闭时生效的是这个模式）'}',
                  style: AppTypography.caption(context).copyWith(
                    color: palette.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.m,
              vertical: AppSpacing.s,
            ),
            decoration: BoxDecoration(
              // 深色下 brandSoft 会和卡片底色糊在一起，用中性底。
              color: dark ? palette.surfaceAlt : palette.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              enabled
                  ? 'AI 会读取新收到的待处理消息，判断它是考试、任务还是个人安排。'
                      '${mode == AiTakeoverMode.automatic ? '能确定的直接加入清单，拿不准的留给你。' : '先给你一份待确认内容，确认后才写入。'}'
                  : '开启后，AI 可以从待处理消息里提取安排，你随时可以关掉。',
              style: AppTypography.caption(context).copyWith(
                color: palette.textSecondary,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '本地演示规则 · 不读取其他应用的通知 · 设置只在本次会话有效',
            style: AppTypography.caption(context).copyWith(color: palette.textHint),
          ),
        ],
      ),
    );
  }
}
