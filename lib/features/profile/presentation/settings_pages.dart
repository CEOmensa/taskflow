import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';

/// 主题设置：项目一里少数「真实生效」的设置项。
/// 修改 [AppConfig.themeMode] 会重建整个 MaterialApp，浅色/深色即时切换。
class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        backgroundColor: context.palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text('主题设置', style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: context.palette.textPrimary),
      ),
      body: SafeArea(
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: AppConfig.themeMode,
          builder: (BuildContext context, ThemeMode current, Widget? _) {
            final AppPalette palette = context.palette;
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.xl),
              children: <Widget>[
                AppCard(
                  backgroundColor: palette.brandSoft,
                  borderColor: Colors.transparent,
                  child: Text(
                    '主题切换即时生效，重新打开应用后恢复跟随系统。',
                    style: AppTypography.caption(context)
                        .copyWith(color: palette.brandInk),
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                for (final ThemeMode mode in ThemeMode.values) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.m),
                    child: AppCard(
                      onTap: () => AppConfig.themeMode.value = mode,
                      child: Row(
                        children: <Widget>[
                          Icon(
                            mode == ThemeMode.light
                                ? Icons.light_mode_outlined
                                : mode == ThemeMode.dark
                                ? Icons.dark_mode_outlined
                                : Icons.settings_suggest_outlined,
                            size: AppSpacing.iconLarge,
                            color: current == mode
                                ? palette.brand
                                : palette.textHint,
                          ),
                          const SizedBox(width: AppSpacing.l),
                          Expanded(
                            child: Text(
                              AppConfig.themeModeLabel(mode),
                              style: AppTypography.bodyStrong(context),
                            ),
                          ),
                          if (current == mode)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: palette.brand,
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 关于页：真实工程信息，不编造功能完成度。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppScaffold(
      title: '关于 TaskFlow',
      subtitle: '让每件事都有安排',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('TaskFlow', style: AppTypography.pageTitle(context)),
                const SizedBox(height: AppSpacing.s),
                Text(
                  '把任务、课程和日程放在一起，让每天更有条理。',
                  style: AppTypography.body(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          AppCard(
            child: Column(
              children: <Widget>[
                _infoRow(
                  context,
                  '版本',
                  '${AppConfig.version}+${AppConfig.buildNumber}',
                ),
                _infoRow(context, '运行方式', '本地运行，可选择启用云端模型'),
                // 「数据存在哪」必须写清：现在是加密库，重启后仍在。
                _infoRow(context, '数据存储', '本地加密存储'),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('使用说明', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                Text(
                  '当前不会在安排到期时主动发送提醒。通知收集需要系统授权，只能读取通知中显示的内容。\n\n'
                  '目前没有完整的备份与换机迁移功能；卸载应用或清除数据会丢失本机数据。',
                  style: AppTypography.body(context)
                      .copyWith(color: palette.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          // AI 接管的边界单独一张卡：这里最容易被读成「真的在监听通知」，
          // 所以四条一句不少地写出来，且与说明面板用的是同一套口径。
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('AI 接管的边界', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                Text(
                  '使用已启用的模型并以规则核验；启用云端接管后通知正文会发送到配置的服务商。它只处理已经进入'
                  '消息列表的内容（手动录入的或系统通知收来的），不会自己去读通知栏、'
                  '更不会读应用内部的聊天记录，模型不可用时会保留待确认。'
                  '开关与模式保存在本机，重新打开应用后恢复；'
                  '待确认草稿也会保存在本机。',
                  style: AppTypography.body(context)
                      .copyWith(color: palette.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
        ],
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 88,
            child: Text(label, style: AppTypography.caption(context)),
          ),
          Expanded(child: Text(value, style: AppTypography.body(context))),
        ],
      ),
    );
  }
}
