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
import '../../../navigation/app_shell.dart';
import '../../../navigation/navigation_config.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../../ai_takeover/presentation/ai_takeover_sheet.dart';
import '../../ai_takeover/presentation/widgets/ai_takeover_card.dart';
import 'widgets/ai_model_status_card.dart';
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

  void _switchTab(AppTab tab) => AppShellScope.maybeOf(context)?.onSwitchTab(tab);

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
                    Icons.double_arrow_rounded,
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
                        AppConfig.appName,
                        style: AppTypography.sectionTitle(context),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'V ${AppConfig.version} Offline · 完全离线运行',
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

          // ① AI 模型状态面板
          AiModelStatusCard(
            onTap: () => _switchTab(AppTab.aiAssistant),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ② AI 接管（B7）：与「消息」页面共用同一份状态
          AiTakeoverCard(
            enabled: _aiTakeover.enabled,
            mode: _aiTakeover.mode,
            onTap: () => AiTakeoverSheet.show(context),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ③ 设置
          SettingsGroup(
            title: '智能',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.memory_outlined,
                title: 'AI 模型管理',
                // PRD 明确 V1.0 不提供在线模型下载，文案不能暗示可以下载。
                subtitle: '本地模型导入与切换（后续版本）',
                accent: true,
                onTap: () => _placeholder(
                  context,
                  'AI 模型管理',
                  '项目一未接入本地模型：这里只保留入口，'
                  '后续版本会支持本地模型文件的导入、切换与删除，不提供在线下载。',
                  Icons.memory_outlined,
                ),
              ),
              SettingsItem(
                icon: Icons.bolt_outlined,
                title: 'AI 自动化',
                subtitle: '自动建安排已可用（演示规则）· 自动排期未实现',
                accent: true,
                onTap: () => _placeholder(
                  context,
                  'AI 自动化',
                  '「自动建安排」已经由上面的 AI 接管提供：它只会按本地演示规则，'
                  '把待处理消息转成考试 / 任务 / 个人安排。\n\n'
                  '「自动排期」仍未实现——那需要真实模型与规则引擎，随后续项目交付。'
                  '当前 AI 助手的四条预设指令也不会改动你的数据。',
                  Icons.bolt_outlined,
                ),
              ),
              SettingsItem(
                icon: Icons.shield_outlined,
                title: '通知监听',
                // 项目五：这里真的会读系统通知了，所以文案不能再写"不读取通知"。
                // 真实授权状态在页面里看——入口这行不猜，也不需要异步查一次。
                subtitle: '从系统通知收集消息 · 需在系统设置里授权',
                accent: true,
                onTap: () => Navigator.of(context)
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
                subtitle: '浅色 / 深色 / 跟随系统',
                trailing: ValueListenableBuilder<ThemeMode>(
                  valueListenable: AppConfig.themeMode,
                  builder: (BuildContext context, ThemeMode mode, Widget? _) =>
                      Text(
                    AppConfig.themeModeLabel(mode),
                    style: AppTypography.caption(context).copyWith(
                      color: palette.brandInk,
                    ),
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
                subtitle: '已删除的安排与消息 · 可恢复',
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.recycleBin),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '主题选择目前只保存在内存，重启应用后会恢复「跟随系统」。',
            style: AppTypography.caption(context),
          ),
          const SizedBox(height: AppSpacing.sectionGap),

          // ④ 关于
          SettingsGroup(
            title: '关于',
            items: <SettingsItem>[
              SettingsItem(
                icon: Icons.lock_outline_rounded,
                title: '隐私说明',
                subtitle: '本地数据保护说明',
                onTap: () => _placeholder(
                  context,
                  '隐私与安全',
                  'TaskFlow 完全离线运行（安装包不含联网权限），不会上传任何数据。'
                  '本地数据库用 SQLCipher 整体加密，密钥由 Android Keystore 保管、'
                  '不以明文落盘；系统自动备份已关闭，数据只留在这台设备上。'
                  '数据库打不开时只会报错，绝不删库重建。'
                  '图片附件以密文存在应用私有目录。当前没有完整的用户自助'
                  '备份恢复或换机迁移能力，卸载应用或清除应用数据会丢失本机数据。',
                  Icons.lock_outline_rounded,
                ),
              ),
              SettingsItem(
                icon: Icons.info_outline_rounded,
                title: '关于我们',
                subtitle: '版本与工程信息',
                onTap: () => Navigator.of(context).pushNamed(AppRoutes.about),
              ),
              SettingsItem(
                icon: Icons.help_outline_rounded,
                title: '帮助与已知限制',
                subtitle: '哪些是真的、哪些还没做',
                onTap: () => _placeholder(
                  context,
                  '帮助与已知限制',
                  '真的能用：三类安排增删改查、日历三视图与拖动、快速添加、'
                  '消息转安排、AI 接管（本地规则，不是模型推理）、'
                  'AI 助手建议转安排、主题切换、'
                  '回收站（已删除的安排与消息可恢复）、'
                  '本地加密数据库（重启后数据保留）、'
                  '图片附件（本机加密保存，可添加 / 查看 / 删除）、'
                  '系统通知收集（需在系统设置里授权「通知使用权」，'
                  '只读通知栏弹出的那一条，且要选来源；默认一个都不收）。\n\n'
                  '通知收集的边界：读不到微信、QQ 等应用内部的完整聊天记录，'
                  '也读不到没有弹成通知的消息；不做抓屏、不模拟点击、不申请联网权限。\n\n'
                  '关于提醒：当前应用**不会**按安排时间主动发送定时通知——'
                  '考试、任务、个人安排到点都不会响，重启后也不会恢复任何提醒。'
                  '这与上面的「系统通知收集」是两件事：'
                  '收集是读取通知栏里其它应用**已经弹出**的内容，'
                  '本应用自己不产生通知。\n\n'
                  '还没有的：本地大模型推理、系统分享接收、'
                  '完整的用户自助备份恢复与换机迁移。'
                  '附件清理机制已实现，但删除失败时没有清除时间上界。'
                  '图片附件与通知收集已在自动化测试与模拟器验证；物理真机、断电、'
                  '低内存、密钥异常、各厂商 ROM 的通知样式差异尚未验证，'
                  '请勿只用本内部测试包存放不可替代的照片。',
                  Icons.help_outline_rounded,
                ),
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
              textAlign: TextAlign.center,
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
          ),
        ],
      ),
    );
  }
}
