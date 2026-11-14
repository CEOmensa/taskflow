import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import 'widgets/settings_tile.dart';

/// 我的：AI 中心 / 学习工具 / 系统设置三组入口。
/// 每个入口都有明确行为：真功能跳转或明确的占位反馈。
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  void _placeholder(
    BuildContext context,
    String title,
    String description,
    IconData icon,
  ) {
    Navigator.of(context).pushNamed(
      AppRoutes.placeholder,
      arguments: PlaceholderArgs(
        title: title,
        description: description,
        icon: icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppScaffold(
      title: AppStrings.profile,
      subtitle: '设置与个人工具',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          AppCard(
            child: Row(
              children: <Widget>[
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: palette.brand,
                    borderRadius: BorderRadius.circular(AppRadius.avatar),
                  ),
                  child: Icon(
                    Icons.person_rounded,
                    size: 28,
                    color: palette.onBrand,
                  ),
                ),
                const SizedBox(width: AppSpacing.l),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '你好，同学',
                        style: AppTypography.sectionTitle(context),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'TaskFlow Offline ${AppConfig.version} · 项目一',
                        style: AppTypography.caption(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SettingsGroup(
            title: 'AI 中心',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.auto_awesome_outlined,
                title: 'AI 学习助手',
                subtitle: '本地模型问答与学习辅导',
                accent: true,
                onTap: () => _placeholder(
                  context,
                  'AI 学习助手',
                  '本地 AI 模型部署与问答引擎属于后续项目，当前版本未实现。',
                  Icons.auto_awesome_outlined,
                ),
              ),
              SettingsItem(
                icon: Icons.memory_outlined,
                title: 'AI 模型管理',
                subtitle: '模型下载、切换与存储',
                onTap: () => _placeholder(
                  context,
                  'AI 模型管理',
                  '本地模型管理属于后续项目，当前版本未实现。',
                  Icons.memory_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SettingsGroup(
            title: '学习工具',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.folder_copy_outlined,
                title: '学习资料',
                subtitle: '本地文件知识库',
                onTap: () => _placeholder(
                  context,
                  '学习资料',
                  '本地文件知识库属于后续项目，当前版本未实现。',
                  Icons.folder_copy_outlined,
                ),
              ),
              SettingsItem(
                icon: Icons.insights_outlined,
                title: '学习统计',
                subtitle: '任务完成率与专注趋势',
                onTap: () => _placeholder(
                  context,
                  '学习统计',
                  '统计依赖真实任务数据，将在任务模块接入后开放。',
                  Icons.insights_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SettingsGroup(
            title: '系统设置',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.palette_outlined,
                title: '主题设置',
                subtitle: '浅色 / 深色 / 跟随系统',
                trailing: ValueListenableBuilder<ThemeMode>(
                  valueListenable: AppConfig.themeMode,
                  builder: (BuildContext context, ThemeMode mode, Widget? _) =>
                      Text(
                    AppConfig.themeModeLabel(mode),
                    style: AppTypography.caption(context).copyWith(
                      color: palette.brand,
                    ),
                  ),
                ),
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.themeSettings),
              ),
              SettingsItem(
                icon: Icons.notifications_none_rounded,
                title: '通知设置',
                subtitle: '提醒开关与免打扰',
                onTap: () => _placeholder(
                  context,
                  '通知设置',
                  '真实后台提醒调度属于后续项目，当前版本未实现。',
                  Icons.notifications_none_rounded,
                ),
              ),
              SettingsItem(
                icon: Icons.lock_outline_rounded,
                title: '隐私与安全',
                subtitle: '本地数据保护说明',
                onTap: () => _placeholder(
                  context,
                  '隐私与安全',
                  'TaskFlow 完全离线运行，不上传任何数据；具体设置将在后续版本开放。',
                  Icons.lock_outline_rounded,
                ),
              ),
              SettingsItem(
                icon: Icons.storage_outlined,
                title: '数据管理',
                subtitle: '导入、导出与清理',
                onTap: () => _placeholder(
                  context,
                  '数据管理',
                  'SQLite 业务数据库属于后续项目，当前版本没有可管理的数据。',
                  Icons.storage_outlined,
                ),
              ),
              SettingsItem(
                icon: Icons.info_outline_rounded,
                title: '关于 TaskFlow',
                subtitle: '版本与工程信息',
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.about),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: '完全离线 · 无联网架构',
              tone: StatusTone.success,
              compact: true,
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Center(
            child: Text(
              'v${AppConfig.version}+${AppConfig.buildNumber} · ${AppConfig.applicationId}',
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }
}
