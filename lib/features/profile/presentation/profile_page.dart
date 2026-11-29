import 'package:flutter/material.dart';

import '../../../app/app_config.dart';
import '../../../core/constants/app_strings.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/app_shell.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../ai_assistant/data/ai_chat_stats.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../../ai_takeover/presentation/ai_takeover_sheet.dart';
import '../../ai_takeover/presentation/widgets/ai_takeover_card.dart';
import '../../calendar/data/demo_calendar_store.dart';
import '../../inbox/data/demo_inbox_store.dart';
import '../../tasks/data/demo_task_store.dart';
import 'widgets/ai_model_status_card.dart';
import 'widgets/data_manage_grid.dart';
import 'widgets/settings_tile.dart';

/// 「我的」：AI 模型状态 → 数据管理 → 设置 → 关于（策划案 2.4）。
///
/// 每一块都必须**诚实**：
/// - AI 模型状态显示「未接入」，不给假的加载中或内存占用；
/// - 数据管理显示的是当前演示数据的真实条数，不做假统计；
/// - 只有「清理演示数据」是真正会生效的操作，其余入口要么跳到真页面，
///   要么明确写出「该功能将在后续版本开放」。
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final DemoTaskStore _tasks = DemoTaskStore.instance;
  final DemoInboxStore _inbox = DemoInboxStore.instance;
  final DemoCalendarStore _calendar = DemoCalendarStore.instance;
  final AiChatStats _aiChat = AiChatStats.instance;
  /// 回收站条数直接读中央 Store：适配器里没有这一项（它不是清单也不是消息）。
  final ArrangementStore _arrangements = ArrangementStore.instance;

  /// AI 接管的开关与模式（B7）：全局唯一一份，和消息页共用。
  final AiTakeoverStore _aiTakeover = AiTakeoverStore.instance;

  @override
  void initState() {
    super.initState();
    _tasks.addListener(_onChanged);
    _inbox.addListener(_onChanged);
    _calendar.addListener(_onChanged);
    // 四个数据源都要监听：任何一处条数变了，宫格上的数字必须立刻跟着变,
    // 否则用户刚在消息页处理完一条，回到这里还显示旧数字。
    _aiChat.addListener(_onChanged);
    // 前三个适配器的通知本来就会转发给中央 Store，这里多监听一次是**刻意的**：
    // 回收站条数不受适配器投影影响（回收站里的记录不进消息列表——但它们挂着
    // 的安排仍在清单里，所以这里只按「消息口径」算，不能靠清单条数反推），
    // 只靠中央 Store 自己那条通知才准。重复回调只是多一次 setState，无副作用。
    _arrangements.addListener(_onChanged);
    // AI 接管的状态可能在消息页被改掉，这边必须跟着刷新——两个入口显示
    // 同一句话，靠的就是同一份状态 + 各自的监听。
    _aiTakeover.addListener(_onChanged);
  }

  @override
  void dispose() {
    _tasks.removeListener(_onChanged);
    _inbox.removeListener(_onChanged);
    _calendar.removeListener(_onChanged);
    _aiChat.removeListener(_onChanged);
    _arrangements.removeListener(_onChanged);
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

  void _openWorkbench(WorkbenchTab tab, {InboxFilter? messageFilter}) =>
      AppShellScope.maybeOf(context)
          ?.openWorkbench(tab, messageFilter: messageFilter);

  /// 清理演示数据：真的恢复初始状态，不是占位。
  ///
  /// 危险等级属于「二级操作」（会改动用户数据但可恢复），
  /// 所以走确认弹窗，并在弹窗里写清影响范围。
  Future<void> _clearDemoData(BuildContext context) async {
    final bool? ok = await ConfirmDialog.show(
      context,
      title: '清理演示数据？',
      message: '消息、考试、任务、个人安排、AI 接管设置与完成状态都会恢复成初始演示数据。',
      footnote: '会把本地加密数据库里的记录重置为初始演示数据，其他文件不受影响。',
      confirmLabel: '清理',
      icon: Icons.restart_alt_rounded,
    );
    if (ok != true || !context.mounted) {
      return;
    }
    // 全部 await：这是用户可见的写操作，"已恢复"必须在数据库提交之后才说。
    // 顺序也要固定：先清业务数据，再清附件（附件靠 arrangement_id 关联，
    // 反过来删会让对账逻辑看到一批"指向已不存在安排"的记录）。
    await _tasks.resetToSeed();
    await _inbox.resetToSeed();
    // 日历也要一起重置：它的种子数据是独立存的，漏掉这一行会出现
    // 「任务恢复了、考试还是我加的那几条」的半重置状态。
    await _calendar.resetToSeed();
    // AI 接管与它的草稿也要一起清：消息都回到初始状态了，还挂着上一条
    // 消息的「待确认内容」会指向一条已经变样的记录。
    _aiTakeover.reset();

    // 附件是文件 + 记录两层，必须由存储层统一清，不能指望调用方逐张删。
    final AttachmentCleanupReport? attachments =
        await AttachmentService.maybeRuntime?.deleteAll();

    if (!context.mounted) {
      return;
    }
    if (attachments != null && !attachments.complete) {
      // 删不掉的文件不能宣布"清理完成"，如实说明会稍后再清。
      AppFeedback.message(
        context,
        '演示数据已恢复；有 ${attachments.pendingFiles.length} 张图片的'
        '文件暂时无法删除，将在下次启动时重试',
      );
      return;
    }
    AppFeedback.message(context, '演示数据已恢复初始状态');
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 日程条数＝考试 + 个人安排（任务在「任务」格单独统计）。
    // B6 起只有三类，旧第四类「学习计划」的统计口径一并删除——
    // 那些记录已经按内容迁移成任务，不该再单列一格。
    final DemoCalendarStore calendar = DemoCalendarStore.instance;
    final int examCount = calendar.countOf(ArrangementType.exam);
    final int personalCount = calendar.countOf(ArrangementType.personal);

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

          // ③ 数据管理宫格：策划案 7.2 要求的 **8 项**指标
          const SectionHeader(title: '数据管理', subtitle: '当前演示数据'),
          const SizedBox(height: AppSpacing.m),
          DataManageGrid(
            cells: <DataManageCell>[
              DataManageCell(
                icon: Icons.task_alt_rounded,
                // 这里写「任务」不是入口名，而是**数据类型**：
                // 数字是「类型 = 任务」的安排条数（`DemoTaskStore.total`），
                // 清单里还有考试与个人安排。改成「清单」会让「清单 12 条」
                // 与清单页的「共 25 项」对不上。入口名见工作台顶部的「清单」。
                label: '任务',
                value: '${_tasks.total} 条',
                onTap: () => _openWorkbench(WorkbenchTab.checklist),
              ),
              DataManageCell(
                icon: Icons.quiz_outlined,
                label: '考试',
                value: '$examCount 场',
                onTap: () => _switchTab(AppTab.calendar),
              ),
              DataManageCell(
                icon: Icons.mark_email_unread_outlined,
                label: '消息',
                value: '${_inbox.pendingCount} 条待处理',
                onTap: () => _openWorkbench(
                  WorkbenchTab.messages,
                  messageFilter: InboxFilter.pending,
                ),
              ),
              DataManageCell(
                icon: Icons.forum_outlined,
                label: '聊天记录',
                value: '${_aiChat.messageCount} 条',
                onTap: () => _switchTab(AppTab.aiAssistant),
              ),
              DataManageCell(
                icon: Icons.psychology_outlined,
                label: '偏好记忆',
                value: '暂不可用',
                // 项目一没有「偏好记忆」这个功能，入口点开只解释为什么没有。
                // 编一个「12 条记忆」比不给入口更糟。
                onTap: () => _placeholder(
                  context,
                  '偏好记忆',
                  '项目一未实现偏好记忆：AI 助手是预设规则的演示，不会记住你的习惯。'
                  '真实记忆能力随本地模型一起在后续项目交付。',
                  Icons.psychology_outlined,
                ),
              ),
              DataManageCell(
                icon: Icons.attachment_outlined,
                label: '附件空间',
                value: '暂不可用',
                onTap: () => _placeholder(
                  context,
                  '附件空间',
                  '图片附件已在本机加密保存（可添加 / 查看 / 删除），'
                  '但当前版本不统计占用大小，不给估算数字。'
                  '真实手机、断电与低内存等特殊条件尚未验证。',
                  Icons.attachment_outlined,
                ),
              ),
              DataManageCell(
                icon: Icons.delete_outline_rounded,
                label: '回收站',
                // 真实条数（V2.7 B2）。以前这里写死 0 并弹「没有回收站」，
                // 现在删除的消息真的会进回收站，数字必须是真的。
                value: '${_arrangements.recycledCount} 条',
                onTap: () =>
                    Navigator.of(context).pushNamed(AppRoutes.recycleBin),
              ),
              DataManageCell(
                icon: Icons.data_usage_rounded,
                label: 'App 数据',
                value: '暂不可用',
                onTap: () => _placeholder(
                  context,
                  'App 数据占用',
                  '应用自身的数据目录占用需要读取文件系统才能统计，'
                  '当前版本不读取本机存储，因此这里不给数字。',
                  Icons.data_usage_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          // 「清理演示数据」不放在宫格里：前八格是「指标」，它是一个**动作**，
          // 混在一起会让人以为它也是某一类数据。
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _clearDemoData(context),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('清理演示数据（恢复初始状态）'),
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '日程共 ${examCount + personalCount} 项'
            '（考试 $examCount · 个人安排 $personalCount）。'
            '演示数据保存在本地加密数据库里，重启应用后不会消失；'
            '标「暂不可用」的三项当前不提供统计数字，不做估算；'
            '附件本身已加密保存在本机。',
            style: AppTypography.caption(context),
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
                icon: Icons.tune_outlined,
                title: '学习偏好',
                subtitle: '专业、年级与目标设置（后续版本）',
                accent: true,
                onTap: () => _placeholder(
                  context,
                  '学习偏好',
                  '学习偏好设置属于后续项目，当前版本未实现。',
                  Icons.tune_outlined,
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
                icon: Icons.notifications_none_rounded,
                title: '提醒与通知',
                subtitle: '本地提醒（后续版本）',
                onTap: () => _placeholder(
                  context,
                  '提醒与通知',
                  '还没接入本地调度：所有提醒都不会真正触发，也不会在后台弹通知。'
                  '定时提醒、考试提醒与开机恢复会在后续项目交付。\n\n'
                  '这里说的「通知」与「通知监听」是两件事：本应用**不发**通知'
                  '（没有申请「允许弹通知」那个权限），只在用户授权后**读取**'
                  '系统通知栏里其它应用已经弹出的内容。',
                  Icons.notifications_none_rounded,
                ),
              ),
              SettingsItem(
                icon: Icons.storage_outlined,
                title: '数据管理中心',
                // PRD 明确 V1.0 不提供数据导出，文案只承诺「查看与清理」。
                subtitle: '查看占用与清理（后续版本）',
                onTap: () => _placeholder(
                  context,
                  '数据管理',
                  '数据保存在本地加密数据库（SQLCipher）中，密钥由 Android Keystore 保管；'
                  '后续版本提供占用查看与清理，不提供数据导出。',
                  Icons.storage_outlined,
                ),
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
                  'AI 助手建议转安排、主题切换、清理演示数据、'
                  '本地加密数据库（重启后数据保留）、'
                  '图片附件（本机加密保存，可添加 / 查看 / 删除）、'
                  '系统通知收集（需在系统设置里授权「通知使用权」，'
                  '只读通知栏弹出的那一条，且要选来源；默认一个都不收）。\n\n'
                  '通知收集的边界：读不到微信、QQ 等应用内部的完整聊天记录，'
                  '也读不到没有弹成通知的消息；不做抓屏、不模拟点击、不申请联网权限。\n\n'
                  '还没有的：本地大模型推理、系统分享接收、定时提醒、'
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
