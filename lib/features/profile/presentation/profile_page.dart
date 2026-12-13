import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../../ai_cloud/presentation/model_selection_page.dart';
import 'widgets/settings_tile.dart';

/// 「我的」：AI 模型状态 → AI 接管 → 设置 → 关于（策划案 2.4）。
///
/// 每一块都必须**诚实**：
/// - AI 模型状态显示「未接入」，不给假的加载中或内存占用；
/// - 入口要么跳到**真页面**（通知设置、主题、回收站），要么明确写出
///   「该功能将在后续版本开放」；
/// - 撤掉的入口只代表**不再展示**，不代表底层功能或数据被删除。
///
/// ## 本轮（2026-12-02）范围收口
///
/// - 移除「学习偏好」占位入口；
/// - 移除数据管理统计宫格与「清理演示数据」按钮；
/// - 移除「数据管理中心」占位入口；
/// - **回收站保留为独立入口**（在「基础」分组），指向同一个回收站页面；
/// - 基础提醒占位入口上一轮已撤，本轮只复核。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  /// AI 接管的开关与模式（B7）：全局唯一一份，和消息页共用。
  final AiTakeoverStore _aiTakeover = AiTakeoverStore.instance;

  @override
  void initState() {
    super.initState();
    // 前三个适配器的通知本来就会转发给中央 Store，这里多监听一次是**刻意的**：
    // 回收站条数不受适配器投影影响（回收站里的记录不进消息列表——但它们挂着
    // 的安排仍在清单里，所以这里只按「消息口径」算，不能靠清单条数反推），
    // 只靠中央 Store 自己那条通知才准。重复回调只是多一次 setState，无副作用。
    // AI 接管的状态可能在消息页被改掉，这边必须跟着刷新——两个入口显示
    // 同一句话，靠的就是同一份状态 + 各自的监听。
    _aiTakeover.addListener(_onChanged);
  }

  @override
  void dispose() {
    _aiTakeover.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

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
          // 头部：品牌 Logo（非人像图标）
          _PaperFrame(
            child: Row(
              children: <Widget>[
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    color: palette.brandFill,
                    borderRadius: BorderRadius.circular(AppRadius.avatar),
                  ),
                  child: Icon(
                    Icons.double_arrow_rounded,
                    size: 28,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: AppSpacing.l),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        AppConfig.appName,
                        style: AppTypography.sectionTitle(context),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'V ${AppConfig.version} · 本地存储',
                        maxLines: 2,
                        style: AppTypography.caption(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          _PaperFrame(
            key: const Key('profile-ai-entry-group'),
            child: Column(
              children: [
                ListTile(
                  title: const Text('AI 模型管理'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      Navigator.of(context).pushNamed(AppRoutes.aiModel),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  color: palette.divider,
                ),
                ListTile(
                  title: const Text('AI 助手'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ModelSelectionPage(
                        consumer: ModelConsumer.assistant,
                      ),
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 16,
                  color: palette.divider,
                ),
                ListTile(
                  key: const Key('profile-ai-takeover'),
                  title: const Text('AI 接管'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_aiTakeover.statusLabel),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ModelSelectionPage(
                        consumer: ModelConsumer.takeover,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ③ 设置
          SettingsGroup(
            title: '智能',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.shield_outlined,
                title: '通知监听',
                // 项目五：这里真的会读系统通知了，所以文案不能再写"不读取通知"。
                // 真实授权状态在页面里看——入口这行不猜，也不需要异步查一次。
                accent: true,
                onTap: () =>
                    Navigator.of(context)
                        .pushNamed(AppRoutes.notificationSettings),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SettingsGroup(
            title: '基础',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.palette_outlined,
                title: '主题设置',
                trailing: ValueListenableBuilder<ThemeMode>(
                  valueListenable: AppConfig.themeMode,
                  builder: (BuildContext context, ThemeMode mode, Widget? _) =>
                      Text(
                        AppConfig.themeModeLabel(mode),
                        style: AppTypography.caption(context)
                            .copyWith(color: palette.brandInk),
                      ),
                ),
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.themeSettings),
              ),
              SettingsItem(
                icon: Icons.delete_outline_rounded,
                title: '回收站',
                // 回收站原来住在「数据管理」宫格里，那块宫格本轮撤了。
                // **恢复能力不能跟着界面一起消失**：这里保留一个独立入口，
                // 指向**同一个**回收站页面（AppRoutes.recycleBin），数据与
                // 恢复/永久删除逻辑一个字都没动。
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.recycleBin),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ④ 关于
          SettingsGroup(
            title: '关于',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.lock_outline_rounded,
                title: '隐私说明',
                onTap: () => _placeholder(
                  context,
                  '隐私与安全',
                  'TaskFlow 默认使用本地数据。启用云端模型后，相关内容会发送至用户配置的服务商。'
                      '本地数据库用 SQLCipher 整体加密，密钥由 Android Keystore 保管、'
                      '不以明文落盘；系统自动备份已关闭，数据只留在这台设备上。'
                      '数据库打不开时只会报错，绝不删库重建。'
                      '图片附件以密文存在应用私有目录。当前没有完整的用户自助'
                      '备份恢复或换机迁移能力，卸载应用或清除应用数据会丢失本机数据。',
                  Icons.lock_outline_rounded,
                ),
              ),
              SettingsItem(
                icon: Icons.article_outlined,
                title: '开源许可',
                onTap: () =>
                    Navigator.of(context)
                        .pushNamed(AppRoutes.openSourceLicenses),
              ),
              SettingsItem(
                icon: Icons.info_outline_rounded,
                title: '关于我们',
                onTap: () => Navigator.of(context).pushNamed(AppRoutes.about),
              ),
              SettingsItem(
                icon: Icons.help_outline_rounded,
                title: '帮助与已知限制',
                onTap: () => _placeholder(
                  context,
                  '帮助与已知限制',
                  '在工作台管理任务、考试和个人安排。\n\n'
                      '开启通知收集后，可从已授权的应用获取系统通知；没有显示在通知中的聊天内容无法读取。\n\n'
                      '当前不会在安排到期时主动发送提醒。AI 助手对话不会在应用进程结束后保留。\n\n'
                      '当前没有完整的备份恢复与换机迁移功能；卸载应用或清除数据会丢失本机数据。',
                  Icons.help_outline_rounded,
                ),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.xl),
          Center(
            child: Text(
              'v${AppConfig.version}+${AppConfig.buildNumber} · ${AppConfig.applicationId}',
              textAlign: TextAlign.center,
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }
}

/// Local sample styling; shared components and navigation remain unchanged.
class _PaperFrame extends StatelessWidget {
  const _PaperFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : const Color(0xFF0A0A0A);
    return Container(
      margin: const EdgeInsets.only(right: 4, bottom: 4),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF191919) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ink, width: 2),
        boxShadow: [
          BoxShadow(color: ink, offset: const Offset(4, 4), blurRadius: 0),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );
  }
}
