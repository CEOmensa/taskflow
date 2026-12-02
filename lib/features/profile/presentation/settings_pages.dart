import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/status_tag.dart';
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
                    '切换后整个 App 的颜色、卡片与文字层级会立即生效。'
                    '「跟随系统」会响应 Android 深色模式。',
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
                            Icon(Icons.check_circle_rounded,
                                size: 20, color: palette.brand),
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
      subtitle: 'TaskFlow Offline 1.0 · 项目二进行中',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'TaskFlow',
                  style: AppTypography.pageTitle(context),
                ),
                const SizedBox(height: AppSpacing.s),
                Text(
                  '一款面向大学生的完全离线效率工具。'
                  'V2.8 把演示数据放进了本地加密数据库，完整流程不变：'
                  '三类安排（考试 / 任务 / 个人安排）、'
                  '消息的三条去路、回收站、AI 接管。'
                  '这个包是内部测试包，不是功能完整的正式 1.0。',
                  style: AppTypography.body(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          AppCard(
            child: Column(
              children: <Widget>[
                _infoRow(context, '版本', '${AppConfig.version}+${AppConfig.buildNumber}'),
                _infoRow(context, '版本用途', AppConfig.buildChannel),
                _infoRow(context, '包名', AppConfig.applicationId),
                _infoRow(context, '框架', 'Flutter 3.47.9 / Dart 3.13.7'),
                _infoRow(context, '最低 Android', 'API ${AppConfig.minSdkVersion}'),
                _infoRow(context, '运行方式', '完全离线，无云端依赖'),
                // 「数据存在哪」必须写清：现在是加密库，重启后仍在。
                _infoRow(context, '数据存储', '本地加密数据库（SQLCipher + Keystore）'),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '当前范围',
                  style: AppTypography.sectionTitle(context),
                ),
                const SizedBox(height: AppSpacing.m),
                Text(
                  '已完成：基础工程、设计系统、主题、导航、五大页面、'
                  '三类安排（考试 / 任务 / 个人安排）、消息的三条去路与回收站、'
                  '概览已并入清单（V2.10）：工作台只剩清单 / 消息两页，'
                  '清单 / 日历共用同一份数据、AI 接管（本地演示规则）、'
                  '本地加密数据库与持久化（SQLCipher + Android Keystore）、'
                  'Android 系统通知收集（只读通知栏、需用户授权、默认不收任何来源）、'
                  'Android 适配、APK 构建。',
                  style: AppTypography.body(context),
                ),
                const SizedBox(height: AppSpacing.m),
                Text(
                  '未实现：真实任务与考试数据源、系统分享接收、'
                  '读取应用内部的完整聊天记录（系统通知里没有的内容，这里也没有）、'
                  '本地 AI 模型推理、'
                  '用户自助备份恢复与换机迁移。\n'
                  '提醒：当前应用**不会**按安排时间主动发送定时通知，'
                  '重启后也不会恢复任何提醒；这与「系统通知收集」无关，'
                  '收集读的是通知栏里其它应用已经弹出的内容。\n'
                  '已有：图片附件在本机加密保存（可添加 / 查看 / 删除），'
                  '数据落在本地加密数据库；物理真机、断电、低内存、密钥异常与'
                  '各厂商 ROM 的通知样式差异尚未验证，'
                  '请勿只用本内部测试包存放不可替代的照片。',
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
                  '当前使用本地演示规则，不联网、不调用任何模型。它只处理已经进入'
                  '消息列表的内容（手动录入的或系统通知收来的），不会自己去读通知栏、'
                  '更不会读应用内部的聊天记录，也不会把预设规则说成模型推理。'
                  '开关、模式与待确认草稿只在当前运行会话内有效，'
                  '重启应用后恢复为「关闭 · 先确认」。',
                  style: AppTypography.body(context)
                      .copyWith(color: palette.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
              compact: true,
            ),
          ),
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
          Expanded(
            child: Text(value, style: AppTypography.body(context)),
          ),
        ],
      ),
    );
  }
}
