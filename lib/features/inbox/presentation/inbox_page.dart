import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/app_search_field.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../data/notifications/notification_gateway.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/inbox_message.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../../ai_takeover/presentation/ai_takeover_sheet.dart';
import '../data/demo_inbox_store.dart';
import '../mock/inbox_mock_data.dart';
import 'inbox_message_actions.dart';
import 'widgets/inbox_message_card.dart';

/// 消息页（V2.7 B3 重做）。
///
/// ## 页面结构（用户定稿的两层）
///
/// 一级页面只有两块：
/// 1. **待处理**——消息卡片，每条都能直接走三条去路；
/// 2. **已处理汇总卡**——一句「共 X 条」，点进去才是二级列表。
///
/// 已处理不在一级页铺开：那会把真正需要处理的消息挤出屏幕。
///
/// ## 三条不能违反的查询口径
///
/// - 数据全部来自 [ArrangementStore]，页面不再维护自己的消息列表；
/// - 消息域一律 `messageId != null`，**手动创建的安排永远不会出现在这里**
///   （它们的 `messageState` 也是 processed，按状态过滤会漏进来）；
/// - 回收站里的记录不出现在待处理，也不出现在已处理。
///
/// ## 已经删掉的东西
///
/// 旧的状态统计卡、七个筛选 Chip（全部 / 未处理 / 待识别 / 待确认 /
/// 疑似重复 / 已生成任务 / 已归档）全部移除；"待识别""待确认"这类过程态
/// 不再出现在界面上——用户只需要知道「要不要处理」和「处理成什么了」。
///
/// ## B7 新增的两处
///
/// - **AI 接管状态入口**：一行卡片，显示与「我的」页面完全一致的状态，
///   点开是同一个说明面板。它不是筛选 Chip，也不改变任何消息状态。
/// - **模拟新消息**：明确标「演示」的按钮，生成一条带完整来源的假消息，
///   让 AI 接管在真机上有东西可跑（项目一没有通知监听）。
class InboxPage extends StatefulWidget {
  const InboxPage({super.key, this.embedded = false});

  /// 是否作为工作台的内部 Tab 展示。
  ///
  /// 为 true 时不再画自己的大标题（顶部已经有胶囊 Tab），
  /// SafeArea 也交给工作台统一处理。
  final bool embedded;

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> with TodayAwareMixin<InboxPage> {
  final TextEditingController _searchController = TextEditingController();

  final ArrangementStore _store = ArrangementStore.instance;

  /// AI 接管状态（B7）：和「我的」页面是同一个实例，不另存一份。
  final AiTakeoverStore _aiTakeover = AiTakeoverStore.instance;

  String _query = '';

  /// 「模拟新消息」的序号：既是模板下标也是 id 的一部分。
  int _simulatedSeq = 0;

  /// 通知监听的授权状态（项目五）。
  ///
  /// `null` 表示还没查到——这时**什么都不显示**。测试环境里没有原生通道，
  /// 查回来是「不支持」，同样不显示：这条提示只在「用户需要做点什么」时出现。
  NotificationAuthorization? _auth;
  List<String> _enabledSources = const <String>[];

  final NotificationListenerGateway _notificationGateway =
      PlatformNotificationListenerGateway();

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    _aiTakeover.addListener(_onStoreChanged);
    unawaited(_loadNotificationState());
  }

  /// 查一次通知授权状态。不轮询：进页面查一次，从设置页回来再查一次。
  Future<void> _loadNotificationState() async {
    try {
      final NotificationAuthorization auth = await _notificationGateway.status();
      final List<String> sources = auth.supported
          ? await _notificationGateway.enabledSources()
          : const <String>[];
      if (!mounted) {
        return;
      }
      setState(() {
        _auth = auth;
        _enabledSources = sources;
      });
    } catch (_) {
      // 查不到就当作没有这条提示：通知不是消息页的主干，不能因为它报错。
      if (mounted) {
        setState(() {
          _auth = null;
          _enabledSources = const <String>[];
        });
      }
    }
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _aiTakeover.removeListener(_onStoreChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 搜索命中范围：原文、摘要、来源应用、群名、发送人、来源类型。
  ///
  /// 不含「类型标签」与「处理结果」：搜「任务」却搜出一堆类型是任务的
  /// 消息，用户会以为搜索坏了。搜索只匹配用户**记得住的原话与来源**。
  bool _matches(Arrangement message) {
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    final String haystack = <String>[
      message.originalText,
      message.messageSummary,
      message.origin?.app?.label ?? '',
      message.origin?.type?.label ?? '',
      message.origin?.groupName ?? '',
      message.origin?.sender ?? '',
    ].join(' ').toLowerCase();
    return haystack.contains(q);
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _query = '');
  }

  void _openProcessed() {
    Navigator.of(context).pushNamed(AppRoutes.processedMessages);
  }

  /// 打开 AI 接管说明面板（「我的」页面打开的是同一个面板）。
  void _openTakeover() {
    AiTakeoverSheet.show(context);
  }

  /// 生成一条「模拟新消息」（仅用于演示）。
  ///
  /// 项目一没有通知监听，所以 AI 接管需要一个「消息从哪来」的演示入口。
  /// 生成之后如果接管是开着的，立刻跑一遍识别：
  /// 全自动模式下高置信度的那条会当场变成安排，先确认模式下会出现草稿。
  Future<void> _simulateMessage() async {
    final InboxMessage message = InboxMockData.simulated(now, _simulatedSeq++);
    final bool added;
    try {
      added = await DemoInboxStore.instance.addMessage(message);
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    if (!added) {
      AppFeedback.message(context, '这条演示消息已经生成过了，再点一次试试');
      return;
    }
    // 「已生成」必须等消息真的落库之后再说（V2.8 R1）。
    final ({int drafted, int converted})? result =
        _aiTakeover.enabled ? await _aiTakeover.runPending() : null;
    if (!mounted) {
      return;
    }
    if (result == null) {
      AppFeedback.message(context, '已生成一条演示消息（AI 接管未开启）');
      return;
    }
    if (result.converted > 0) {
      AppFeedback.message(
        context,
        '已生成演示消息 · AI 自动加入 ${result.converted} 条安排，清单 / 日历已同步',
      );
      return;
    }
    AppFeedback.message(
      context,
      '已生成演示消息 · ${_aiTakeover.mode.label}模式：${result.drafted} 条已有待确认内容',
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    // 已处理的全量：汇总卡上的「共 X 条」永远是全量，
    // 搜索时另给一个「匹配 Y 条」，两个数字都不能含糊。
    final List<Arrangement> processedAll = _store.processedMessages;
    final List<Arrangement> pending =
        _store.pendingMessages.where(_matches).toList(growable: false);
    final int processedMatched =
        processedAll.where(_matches).length;
    final bool searching = _query.trim().isNotEmpty;

    return AppScaffold(
      showHeader: !widget.embedded,
      useSafeArea: !widget.embedded,
      title: AppStrings.inbox,
      subtitle: '把散落的信息先收进来，再决定它的去向',
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: <Widget>[
          if (widget.embedded) ...<Widget>[
            Text(
              '待处理 ${_store.pendingMessages.length} 条 · '
              '已处理 ${processedAll.length} 条',
              style: AppTypography.caption(context),
            ),
            const SizedBox(height: AppSpacing.m),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: AppSearchField(
                  controller: _searchController,
                  hintText: '搜索原文、摘要或来源',
                  onChanged: (String value) => setState(() => _query = value),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              _importButton(context, palette),
            ],
          ),
          const SizedBox(height: AppSpacing.l),
          _takeoverEntry(context, palette),
          const SizedBox(height: AppSpacing.xs),
          _simulateRow(context, palette),
          ..._notificationHint(context, palette),
          const SizedBox(height: AppSpacing.l),
          SectionHeader(
            title: '待处理',
            subtitle: searching
                ? '匹配 ${pending.length} 条'
                : '共 ${pending.length} 条',
          ),
          const SizedBox(height: AppSpacing.m),
          if (pending.isEmpty)
            AppCard(
              child: EmptyState(
                compact: true,
                icon: searching
                    ? Icons.search_off_rounded
                    : Icons.mark_email_read_outlined,
                title: searching ? '没有匹配的待处理消息' : '待处理是空的',
                message: searching
                    ? '换个关键词，或清空搜索看看全部待处理消息'
                    : '导入一条消息，或等待通知接入后自动收进来',
                actionLabel: searching ? '清空搜索' : '导入消息',
                onAction: searching
                    ? _clearSearch
                    : () => Navigator.of(context)
                        .pushNamed(AppRoutes.importMessage),
              ),
            )
          else
            Column(
              children: <Widget>[
                for (int i = 0; i < pending.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                  InboxMessageCard(
                    key: ValueKey<String>(pending[i].id),
                    message: pending[i],
                    now: now,
                    onTap: () =>
                        InboxMessageActions.openDetail(context, pending[i]),
                    onConvert: () =>
                        InboxMessageActions.convert(context, pending[i]),
                    onMarkProcessed: () =>
                        InboxMessageActions.markProcessed(context, pending[i]),
                    onDelete: () =>
                        unawaited(
                          InboxMessageActions.recycle(context, pending[i]),
                        ),
                    onConfirmDelete: () =>
                        InboxMessageActions.confirmDelete(context),
                  ),
                ],
              ],
            ),
          const SizedBox(height: AppSpacing.sectionGap),
          _processedSummary(
            context: context,
            palette: palette,
            total: processedAll.length,
            matched: searching ? processedMatched : null,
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

  /// 已处理汇总卡：一级页面上只出现这一张。
  ///
  /// 搜索时两个数字都给：`共 3 条 · 匹配 1 条`。只写「匹配 1 条」会让用户
  /// 以为已处理总共就 1 条；只写「共 3 条」又像是搜索没生效。
  Widget _processedSummary({
    required BuildContext context,
    required AppPalette palette,
    required int total,
    required int? matched,
  }) {
    final String subtitle = matched == null
        ? '共 $total 条'
        : '共 $total 条 · 匹配 $matched 条';
    return AppCard(
      key: const Key('inbox-processed-summary'),
      onTap: _openProcessed,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: palette.neutralSoft,
              borderRadius: BorderRadius.circular(AppSpacing.s),
            ),
            child: Icon(
              Icons.inventory_2_outlined,
              size: 20,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '已处理',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyStrong(context),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Icon(Icons.chevron_right_rounded,
              size: 20, color: palette.textHint),
        ],
      ),
    );
  }

  /// AI 接管状态入口（B7）。
  ///
  /// 刻意做成一行而不是 Chip：它是**功能开关**，不是消息筛选条件。
  /// 把它排进筛选区会让人以为「点一下只看 AI 处理过的消息」。
  Widget _takeoverEntry(BuildContext context, AppPalette palette) {
    final bool enabled = _aiTakeover.enabled;
    return AppCard(
      key: const Key('inbox-ai-takeover'),
      onTap: _openTakeover,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.l,
        vertical: AppSpacing.m,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.auto_mode_rounded,
              size: 17,
              color: palette.brandInk,
            ),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'AI 接管',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodyStrong(context),
                ),
                const SizedBox(height: 2),
                Text(
                  enabled
                      ? '${_aiTakeover.mode.label} · 点这里调整或关闭'
                      : '未开启 · 点这里了解并开启',
                  maxLines: 2,
                  style: AppTypography.caption(context),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          StatusTag(
            label: enabled ? '已开启' : '已关闭',
            tone: enabled ? StatusTone.success : StatusTone.neutral,
            compact: true,
          ),
        ],
      ),
    );
  }

  /// 「模拟新消息」——明确标注的演示入口。
  ///
  /// 不叫「收一条消息」：那会让人以为应用真的在监听通知。这里写清
  /// 「演示」二字，点一下生成一条带来源的假消息，AI 接管才有东西可跑。
  Widget _simulateRow(BuildContext context, AppPalette palette) {
    return Row(
      children: <Widget>[
        TextButton.icon(
          key: const Key('inbox-simulate'),
          onPressed: _simulateMessage,
          icon: const Icon(Icons.science_outlined, size: 16),
          label: const Text('模拟新消息'),
          style: TextButton.styleFrom(
            foregroundColor: palette.brandInk,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.s,
              vertical: AppSpacing.xs,
            ),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle:
                AppTypography.caption(context).copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            '演示入口：生成一条带来源的假消息，不是真实通知',
            maxLines: 2,
            style: AppTypography.caption(context).copyWith(color: palette.textHint),
          ),
        ),
      ],
    );
  }

  /// 通知监听的一行提示（项目五）。
  ///
  /// **只在需要用户做点什么时才出现**：
  /// - 没授权 → 提示去开启；
  /// - 授权了但服务还没连上 → 说明这是正常现象，别急着反复开关；
  /// - 已连接但一个来源都没选 → 提示去选来源。
  ///
  /// 一切正常（已连接且有来源）或环境不支持时返回空列表，**页面保持干净**。
  /// 这也是为什么它不弹窗：权限被撤销后每次进消息页都弹一次，用户会烦。
  List<Widget> _notificationHint(BuildContext context, AppPalette palette) {
    final NotificationAuthorization? auth = _auth;
    if (auth == null) {
      return const <Widget>[];
    }
    final NotificationAuthState state = auth.state;
    if (state == NotificationAuthState.unsupported) {
      return const <Widget>[];
    }
    if (state == NotificationAuthState.connected && _enabledSources.isNotEmpty) {
      return const <Widget>[];
    }

    final (IconData icon, String title, String hint, StatusTone tone) =
        switch (state) {
      NotificationAuthState.revoked => (
          Icons.notifications_off_outlined,
          '通知收集未开启',
          '开启后，你勾选的应用通知会自动进入待处理；不开启也能手动导入',
          StatusTone.neutral,
        ),
      NotificationAuthState.grantedNotConnected => (
          Icons.hourglass_empty_rounded,
          '通知已授权，等待系统连接',
          '刚授权或刚重启手机时常见，稍等片刻再进来看',
          StatusTone.warning,
        ),
      NotificationAuthState.connected => (
          Icons.tune_rounded,
          '已开启收集，但还没选择来源',
          '去选一下要收集哪些应用的通知',
          StatusTone.brand,
        ),
      NotificationAuthState.unsupported => (
          Icons.block_rounded,
          '当前环境不支持通知监听',
          '',
          StatusTone.neutral,
        ),
    };

    return <Widget>[
      const SizedBox(height: AppSpacing.s),
      AppCard(
        key: const Key('inbox-notification-hint'),
        onTap: () async {
          await Navigator.of(context).pushNamed(AppRoutes.notificationSettings);
          if (mounted) {
            unawaited(_loadNotificationState());
          }
        },
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.l,
          vertical: AppSpacing.m,
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: palette.textSecondary),
            const SizedBox(width: AppSpacing.s),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.bodyStrong(context),
                  ),
                  if (hint.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      hint,
                      maxLines: 2,
                      style: AppTypography.caption(context),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            StatusTag(label: '去设置', tone: tone, compact: true),
          ],
        ),
      ),
    ];
  }

  Widget _importButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '手动导入消息',
      child: InkWell(
        key: const Key('inbox-import'),
        onTap: () => Navigator.of(context).pushNamed(AppRoutes.importMessage),
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s + 2),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(Icons.add_rounded,
              size: AppSpacing.icon, color: palette.brandInk),
        ),
      ),
    );
  }
}
