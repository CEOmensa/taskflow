import 'dart:async';

import 'package:flutter/material.dart';

import '../../../data/notifications/notification_gateway.dart';
import '../../../data/notifications/notification_ingest.dart';
import '../../../data/notifications/notification_source_catalog.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';

/// 通知监听设置页（项目五）。
///
/// ## 这一页要回答用户的四个问题
///
/// 1. **你现在读我什么？** —— 页首那张说明卡，逐条写出来，不写"为了改善体验"
///    这种话；
/// 2. **现在到底有没有权限？** —— 状态卡给四档真实状态，包括"已授权但服务
///    还没连上"这一档（真机上最常见、也最容易被误读成失败）；
/// 3. **哪些应用会被收？** —— 来源开关，默认全关，勾了才收；
/// 4. **收进来的在哪？** —— 「同步当前通知」与消息页入口。
///
/// ## 为什么不自动检测权限变化
///
/// 系统没有"通知使用权变了"的广播。唯一可靠的做法是用户回到本页时重新查
/// 一次（[didChangeAppLifecycleState]），以及页面上放一个手动刷新。
/// 装个轮询定时器去盯着系统设置，既耗电又像在偷看。
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key, this.gateway});

  /// 测试注入用。默认走 MethodChannel。
  final NotificationListenerGateway? gateway;

  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage>
    with WidgetsBindingObserver {
  late final NotificationListenerGateway _gateway =
      widget.gateway ?? PlatformNotificationListenerGateway();

  final TextEditingController _packageController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  NotificationAuthorization _auth = const NotificationAuthorization.unsupported();
  Set<String> _enabled = <String>{};

  /// 本次进入页面后手动加过的包名。
  ///
  /// 为什么需要它：来源列表 = 内置清单 + 已勾选的包名。用户手动加了
  /// `com.example.chat` 又立刻关掉，它就不再是「已勾选」，列表里会当场消失——
  /// 想再打开只能重新背一遍包名。这里把「加过的」记住，
  /// 同一次停留期间关掉还能立刻打开。
  /// （重启后仍只剩已勾选的，这是有意的：不在系统里留一份「你用过的应用」清单。）
  final Set<String> _addedPackages = <String>{};

  Map<String, SourceAppInfo> _apps = <String, SourceAppInfo>{};
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_reload());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _packageController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 用户刚从系统设置里勾完回来：这是唯一能确认"到底授没授权"的时机。
    if (state == AppLifecycleState.resumed && !_loading) {
      unawaited(_reload());
    }
  }

  Future<void> _reload() async {
    setState(() => _loadError = null);
    try {
      final NotificationAuthorization auth = await _gateway.status();
      final List<String> enabled = await _gateway.enabledSources();
      final Set<String> candidates = <String>{
        for (final NotificationSourceOption option in kKnownNotificationSources)
          option.packageName,
        ...enabled,
      };
      final List<SourceAppInfo> infos = await _gateway.appLabels(
        candidates.toList(growable: false),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _auth = auth;
        _enabled = enabled.toSet();
        _apps = <String, SourceAppInfo>{
          for (final SourceAppInfo info in infos) info.packageName: info,
        };
        _loading = false;
      });
    } on NotificationBridgeException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = error.message.isEmpty ? '读取通知监听状态失败。' : error.message;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _loading = false;
        // 只写类型：异常里可能带原生细节。
        _loadError = '读取通知监听状态失败（${error.runtimeType}）。';
      });
    }
  }

  Future<void> _openSystemSettings() async {
    setState(() => _busy = true);
    try {
      final bool opened = await _gateway.openSystemSettings();
      if (!mounted) {
        return;
      }
      if (!opened) {
        AppFeedback.message(context, '这台设备打不开通知使用权设置，请到系统设置里手动找。');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _toggleSource(String packageName, bool on) async {
    final Set<String> next = <String>{..._enabled};
    if (on) {
      next.add(packageName);
    } else {
      next.remove(packageName);
    }
    setState(() => _busy = true);
    try {
      final List<String> saved =
          await _gateway.setEnabledSources(next.toList(growable: false));
      if (!mounted) {
        return;
      }
      setState(() => _enabled = saved.toSet());
      if (!on) {
        // 关掉之后的实际后果要说清楚，否则用户会以为"已经收进来的也删了"。
        AppFeedback.message(context, '已停止收集这个来源；已经保存的消息不会自动删除');
      }
    } on NotificationBridgeException catch (error) {
      if (mounted) {
        AppFeedback.message(context, error.message.isEmpty ? '保存来源设置失败。' : error.message);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _addManualPackage() async {
    final String raw = _packageController.text.trim();
    if (raw.isEmpty) {
      return;
    }
    if (!raw.contains('.')) {
      AppFeedback.message(context, '包名看起来不对：它应该像 com.example.app 这样带点号');
      return;
    }
    if (_enabled.contains(raw)) {
      AppFeedback.message(context, '这个来源已经在收集了');
      return;
    }
    await _toggleSource(raw, true);
    if (!mounted) {
      return;
    }
    _packageController.clear();
    // 记住这个包名，关掉开关后它还在列表里（否则要重新背一遍）。
    _addedPackages.add(raw);
    // 新加的包名可能没装，也可能系统查不到名字——重新查一次把状态补上。
    unawaited(_reload());
  }

  Future<void> _syncActive() async {
    final NotificationIngest? ingest = NotificationIngest.instance;
    if (ingest == null) {
      AppFeedback.message(context, '通知收取还没准备好，请先回一次主界面再试');
      return;
    }
    setState(() => _busy = true);
    try {
      final NotificationIngestReport report = await ingest.syncActive();
      if (!mounted) {
        return;
      }
      AppFeedback.message(context, report.summary);
      unawaited(_reload());
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppScaffold(
      title: '通知监听',
      subtitle: '从 Android 系统通知里收集消息',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          _boundaryCard(context, palette),
          const SizedBox(height: AppSpacing.l),
          _statusCard(context, palette),
          const SizedBox(height: AppSpacing.l),
          if (_auth.supported) ...<Widget>[
            _syncCard(context, palette),
            const SizedBox(height: AppSpacing.sectionGap),
            SectionHeader(
              title: '收集哪些应用',
              subtitle: _enabled.isEmpty
                  ? '当前不收集任何来源'
                  : '已选 ${_enabled.length} 个来源',
            ),
            const SizedBox(height: AppSpacing.m),
            ..._sourceTiles(context, palette),
            const SizedBox(height: AppSpacing.m),
            _manualAddCard(context, palette),
          ],
          const SizedBox(height: AppSpacing.sectionGap),
          Text(
            '关闭某个来源后，不再接收它的新通知；已经保存的消息不会自动删除，'
            '需要时到消息页自己处理。',
            style: AppTypography.caption(context),
          ),
        ],
      ),
    );
  }

  /// 页首：把「读什么、不读什么」摆在最前面。
  ///
  /// 这段文案是本项目的诚实边界，改动前先想清楚：只要有一句写大了，
  /// 用户就会以为应用能读到完整聊天记录。
  Widget _boundaryCard(BuildContext context, AppPalette palette) {
    final List<String> lines = <String>[
      '只读取 Android 系统通知栏里**已经弹出**的那条通知内容。',
      '读取的字段：应用包名、通知标题、通知正文、通知时间，'
          '以及系统在 MessagingStyle 里明确给出的会话名与发送人。',
      '通知标题常常是发送人或群名，所以它只作为来源信息展示，'
          '不会被当成消息摘要；列表标题由正文在本地生成。',
      '拿不到的字段显示「未提供」，不会从正文里猜人名或群名。',
      '数据只保存在本机的加密数据库里；应用没有联网权限。',
      '不能读取微信、QQ 等应用内部的完整聊天记录——'
          '系统通知里没有的东西，这里也没有。',
      '随时可以在系统设置里关闭，关掉后立即停止收集。',
    ];
    return AppCard(
      backgroundColor: palette.brandSoft,
      borderColor: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.shield_outlined, size: 18, color: palette.brandInk),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  '开启前先说清楚',
                  style: AppTypography.bodyStrong(context)
                      .copyWith(color: palette.brandInk),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          for (final String line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.s),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('· ', style: AppTypography.caption(context).copyWith(
                        color: palette.brandInk,
                      )),
                  Expanded(
                    child: Text(
                      line.replaceAll('**', ''),
                      style: AppTypography.caption(context)
                          .copyWith(color: palette.brandInk),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusCard(BuildContext context, AppPalette palette) {
    if (_loading) {
      return const AppCard(
        child: SizedBox(
          height: 64,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    final NotificationAuthState state = _auth.state;
    final (StatusTone tone, IconData icon) = switch (state) {
      NotificationAuthState.connected => (StatusTone.success, Icons.check_circle_outline_rounded),
      NotificationAuthState.grantedNotConnected => (StatusTone.warning, Icons.hourglass_empty_rounded),
      NotificationAuthState.revoked => (StatusTone.neutral, Icons.lock_outline_rounded),
      NotificationAuthState.unsupported => (StatusTone.danger, Icons.block_rounded),
    };

    return AppCard(
      key: const Key('notification-status-card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                icon,
                size: 20,
                color: tone == StatusTone.success
                    ? palette.success
                    : tone == StatusTone.warning
                        ? palette.warning
                        : tone == StatusTone.danger
                            ? palette.danger
                            : palette.textSecondary,
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text(
                  state.label,
                  style: AppTypography.bodyStrong(context),
                ),
              ),
              StatusTag(
                label: state.canReceive ? '收集中' : '未收集',
                tone: state.canReceive ? StatusTone.success : StatusTone.neutral,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Text(_statusHint(state), style: AppTypography.caption(context)),
          if (_auth.lastConnectedAt != null) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              '上次连接：${_formatTime(_auth.lastConnectedAt!)}',
              style: AppTypography.caption(context),
            ),
          ],
          if (_auth.lastError != null) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              '最近一次异常：${_errorLabel(_auth.lastError!)}',
              style: AppTypography.caption(context).copyWith(color: palette.warning),
            ),
          ],
          // 被挡下的旧迁移条目：内容确实在暂存里、读得出来，只是证明不了
          // 迁移进度记过这一条，所以这一轮不敢交上去（交上去会被确认删除，
          // 下一轮又会搬一遍）。只报"挡住了几条"，不含任何内容。
          //
          // 措辞分两档（V2.18.6）：停住的那几种不会自己恢复，不能写"等补记
          // 之后就会收取"；只有进度本身可信、只是没记上时才提"补记"。
          if (_auth.legacyHeldBack > 0) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              _heldBackHint(),
              style: AppTypography.caption(context).copyWith(color: palette.warning),
            ),
          ],
          if (_loadError != null) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              _loadError!,
              style: AppTypography.caption(context).copyWith(color: palette.danger),
            ),
          ],
          const SizedBox(height: AppSpacing.m),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const Key('notification-open-settings'),
                  onPressed: _busy || !_auth.supported ? null : _openSystemSettings,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: Text(state == NotificationAuthState.revoked
                      ? '去系统设置开启'
                      : '查看系统设置'),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              IconButton(
                onPressed: _busy ? null : () => unawaited(_reload()),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                tooltip: '重新检查状态',
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 「另有 N 条旧版本内容已搬进新队列、这一轮没交出去」那句话。
  ///
  /// 分三档，因为原因不同、用户能做的事也不同：
  ///
  /// - 暂停且原因是**格式处理不了**：说"旧队列迁移已暂停"，**不能**说成
  ///   "迁移进度无法验证"——那是另一类原因，会把人引去核对进度；
  /// - 暂停且原因是进度类：照实说进度无法验证；
  /// - 没暂停（只是进度还没补记）：说条件，不承诺"一定会收取"。
  String _heldBackHint() {
    final int n = _auth.legacyHeldBack;
    if (!_auth.legacyHalted) {
      return '另有 $n 条旧版本内容已搬入新队列，'
          '等迁移把进度补记上之后才会收取（内容未丢失）';
    }
    if (_auth.lastError == 'legacy_content_unsupported') {
      return '另有 $n 条旧版本内容已搬入新队列，'
          '因旧队列迁移已暂停，暂不收取（内容未丢失）';
    }
    return '另有 $n 条旧版本内容已搬入新队列，'
        '因迁移进度无法验证完整性，暂不收取（内容未丢失）';
  }

  /// 把原生错误码翻成一句人话。
  ///
  /// 原样显示 `legacy_rebuild_unproven` 对用户没有意义，但也**不能**因此把
  /// "不知道"写成"没问题"：所以只翻认识的那几个，认不出的原样保留（当诊断
  /// 信息看）。翻译里也不写"已恢复""不会重复"这类证明不了的保证。
  String _errorLabel(String code) {
    switch (code) {
      case 'legacy_progress_truncated':
      case 'legacy_progress_unverified':
      case 'legacy_progress_unreadable':
        return '旧版本暂存迁移已暂停：迁移进度无法验证完整性';
      case 'legacy_progress_lost':
        return '旧版本暂存迁移已暂停：迁移进度文件已不存在';
      case 'legacy_first_run_ambiguous':
        // 进度与标记都不在，但磁盘上留着迁移副本：分不清是新升级还是进度
        // 丢了。措辞不猜哪一种，只说"无法判断"和"已暂停"。
        return '旧版本暂存迁移已暂停：无法判断是新升级还是进度丢失，旧内容原样保留';
      case 'legacy_rebuild_unproven':
        return '旧版本暂存迁移已暂停：暂存里的副本无法确认完整，旧内容原样保留';
      case 'legacy_presence_unknown':
        return '旧版本暂存迁移已暂停：无法确认旧文件是否还在';
      case 'legacy_progress_unwritable':
        return '旧版本暂存迁移已暂停：迁移进度写不进磁盘';
      case 'legacy_content_unsupported':
        // 三处必须写准：至少一条（不是全部剩余行）、格式处理不了（不是进度
        // 损坏）、后续暂停（不是本轮一条都没搬——之前的行照常收取）。
        return '旧版本暂存迁移已暂停：至少一条旧内容的格式当前版本处理不了'
            '（旧版本可以读），内容原样保留；此前已搬好的条目照常收取';
      case 'keystore_unavailable':
        return '系统密钥暂时不可用，下一轮会再试';
      default:
        return code;
    }
  }

  String _statusHint(NotificationAuthState state) {
    switch (state) {
      case NotificationAuthState.connected:
        return '现在会收集下面勾选的来源的新通知。收到的消息进入「消息 → 待处理」，'
            '由你确认后才会变成安排。';
      case NotificationAuthState.grantedNotConnected:
        return '权限已经有了，但系统还没把服务连上。刚授权或刚重启手机时常见，'
            '等几秒再点右上角刷新；一直这样就去系统设置确认本应用仍被勾选。';
      case NotificationAuthState.revoked:
        return '还没有通知使用权。点下面的按钮打开系统设置，在「通知使用权」里勾选'
            '「消息收集」，然后返回本页。';
      case NotificationAuthState.unsupported:
        return '这个构建或当前环境拿不到 Android 通知通道。'
            '请在 Android 手机上安装本应用后使用该功能。';
    }
  }

  Widget _syncCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.download_done_rounded, size: 18, color: palette.brandInk),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Text('当前通知', style: AppTypography.bodyStrong(context)),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '把通知栏里现在还在的通知收一遍。只在你点这个按钮时读一次，'
            '不会在后台反复扫描。',
            style: AppTypography.caption(context),
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '累计已收 ${_auth.acceptedTotal} 条 · 累计丢弃 ${_auth.droppedTotal} 条'
            '${_auth.droppedInSession > 0 ? '（本次 ${_auth.droppedInSession} 条）' : ''}',
            style: AppTypography.caption(context).copyWith(color: palette.textSecondary),
          ),
          const SizedBox(height: AppSpacing.xs),
          // 容量与丢弃必须说清楚：我们不截断正文，也绝不把「没保存」说成「已收」。
          Text(
            '单条通知上限 64 KiB、暂存总量 4 MiB。超出上限的通知不会被截断保存，'
            '会计入上面的「丢弃」；要保留更长的内容，只能由原应用把通知写短一点。',
            style: AppTypography.caption(context).copyWith(color: palette.textHint),
          ),
          if (_auth.corruptTotal > 0) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '另有 ${_auth.corruptTotal} 条暂存内容无法读取（密钥不可用或文件损坏），'
              '已跳过且无法恢复。它们不会阻塞其他通知收取。',
              style: AppTypography.caption(context)
                  .copyWith(color: palette.warningInk),
            ),
          ],
          const SizedBox(height: AppSpacing.m),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('notification-sync-active'),
              onPressed: _busy || !_auth.granted ? null : _syncActive,
              icon: const Icon(Icons.sync_rounded, size: 18),
              label: const Text('同步当前通知'),
            ),
          ),
        ],
      ),
    );
  }

  /// 来源开关列表。
  ///
  /// 顺序：内置清单在前（按清单顺序），用户手动加的排后面。
  /// 没安装的应用不隐藏——用户可能马上要装，提前勾上也是合理的；
  /// 但会明确标「未安装」，避免他以为勾了就一定收得到。
  List<Widget> _sourceTiles(BuildContext context, AppPalette palette) {
    final List<String> packages = <String>[
      for (final NotificationSourceOption option in kKnownNotificationSources)
        option.packageName,
      ..._enabled.where((String pkg) => knownLabelOf(pkg) == null),
      // 刚加过又关掉的，也留在列表里，避免「一关就再也找不到」。
      ..._addedPackages.where(
        (String pkg) =>
            knownLabelOf(pkg) == null && !_enabled.contains(pkg),
      ),
    ];

    return <Widget>[
      for (final String packageName in packages)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.s),
          child: _sourceTile(context, palette, packageName),
        ),
    ];
  }

  Widget _sourceTile(
    BuildContext context,
    AppPalette palette,
    String packageName,
  ) {
    final SourceAppInfo? info = _apps[packageName];
    final bool installed = info?.installed ?? false;
    final String name =
        appDisplayNameOf(packageName, info?.label);
    final bool on = _enabled.contains(packageName);

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.l,
        vertical: AppSpacing.m,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.bodyStrong(context),
                      ),
                    ),
                    if (!installed) ...<Widget>[
                      const SizedBox(width: AppSpacing.xs),
                      StatusTag(
                        label: '未安装',
                        tone: StatusTone.neutral,
                        compact: true,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  packageName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption(context)
                      .copyWith(color: palette.textHint),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Switch(
            key: Key('notification-source-switch-$packageName'),
            value: on,
            onChanged: _busy
                ? null
                : (bool value) => unawaited(_toggleSource(packageName, value)),
          ),
        ],
      ),
    );
  }

  Widget _manualAddCard(BuildContext context, AppPalette palette) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('其他应用', style: AppTypography.bodyStrong(context)),
          const SizedBox(height: AppSpacing.s),
          Text(
            '清单里没有的应用，可以填它的包名添加。包名在最上面那行小字里，'
            '例如 com.example.app。',
            style: AppTypography.caption(context),
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('notification-manual-package'),
                  controller: _packageController,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'com.example.app',
                    border: OutlineInputBorder(),
                  ),
                  style: AppTypography.body(context),
                  onSubmitted: (_) => unawaited(_addManualPackage()),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              FilledButton.tonal(
                key: const Key('notification-manual-add'),
                onPressed: _busy ? null : () => unawaited(_addManualPackage()),
                child: const Text('添加'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime at) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${at.year}-${two(at.month)}-${two(at.day)} '
        '${two(at.hour)}:${two(at.minute)}';
  }
}
