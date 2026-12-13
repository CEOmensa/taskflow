import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../ai_cloud/presentation/cloud_model_page.dart';
import '../../ai_cloud/data/cloud_model_store.dart';
import '../../ai_local/data/local_model_controller.dart';
import '../../ai_local/data/local_model_runtime.dart';
import '../../ai_local/data/local_model_store.dart';
import '../../ai_local/data/model_file_picker.dart';
import '../../ai_local/data/model_import_feedback.dart';
import '../../ai_local/domain/local_inference.dart';
import '../../ai_local/domain/local_model_status.dart';

/// 「我的 → 智能 → AI 模型管理」。
///
/// ## 这一页最重要的职责不是"能导入"，是**不说谎**
///
/// 四级状态在用户眼里是四件事：
///
/// | 状态 | 页面上的话 |
/// |---|---|
/// | 没有文件 | 还没有导入模型 |
/// | 格式检查通过 | 文件已就位，格式检查通过（**尚未加载，不能推理**） |
/// | 引擎加载成功 | 引擎已加载，尚未验证推理 |
/// | 测试推理通过 | 模型可用（已跑通一次本地推理） |
///
/// 「检查通过」和「可用」之间的那一步必须让用户看见，否则用户会以为
/// 导进来就能用，然后在助手页遇到一次失败。
class AiModelPage extends StatefulWidget {
  const AiModelPage({
    super.key,
    this.controller,
    this.picker,
    this.localOnly = false,
  });

  /// 测试注入用。默认取进程级单例，保证与 AI 助手共享同一份状态。
  final LocalModelController? controller;
  final ModelFilePicker? picker;
  final bool localOnly;

  @override
  State<AiModelPage> createState() => _AiModelPageState();
}

class _AiModelPageState extends State<AiModelPage> with WidgetsBindingObserver {
  late final LocalModelController _controller =
      widget.controller ?? LocalModelRuntime.controller;
  late final ModelFilePicker _picker =
      widget.picker ?? PlatformModelFilePicker();

  /// 最近一次导入时读到的剩余空间。null = 系统没给，**不是"查过且够用"**。

  /// 上一次"验证一次"的输出原文，只用于在页面上留个痕迹。
  /// 耗时不存在这里——它属于状态，卸载/换模型时必须一起清掉。

  /// 页内提示条。
  ///
  /// **不能用 SnackBar 代替**：这一页是 push 进来的独立路由、没有自己的
  /// Scaffold，`ScaffoldMessenger` 会把 SnackBar 交给下面那个已经被遮住的
  /// AppShell Scaffold —— 用户在模型页上什么也看不到（导入被拒时就等于
  /// 静默失败）。关键反馈必须留在页面里。
  String? _notice;

  Future<void> _showAddOptions() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('本地模型导入'),
              onTap: () => Navigator.pop(context, 'local'),
            ),
            ListTile(
              title: const Text('API 导入'),
              onTap: () => Navigator.pop(context, 'api'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'api') {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const CloudModelPage()));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const AiModelPage(localOnly: true),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _deleteApi(CloudConfig value) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除模型'),
        content: Text('${value.provider} · ${value.model}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) await CloudModelStore.instance.remove(value.id);
    if (mounted) setState(() {});
  }

  // ---- 复制阶段的状态 -------------------------------------------------------
  //
  // 为什么这组状态在页面里，而不是 LocalModelStore 里：复制是**原生层**在写
  // 临时文件，store 里的模型文件一个字节都还没动。此时 store 的 phase 仍然
  // 是"已导入"——那是**真话**（旧模型还在、还能用）。所以"正在导入"这条
  // 横幅属于页面的临时状态，不该去改 store 的阶段。

  /// 复制是否正在进行（原生已确认开始写临时文件）。
  bool _copying = false;

  /// 复制进度；null = 还没收到第一条进度。
  ModelCopyProgress? _copyProgress;

  /// 已向原生发出取消并受理。**只用于按钮态和"取消晚了"的提示**，
  /// 最终说什么一律看实际结果，不看这个标志。
  bool _cancelSent = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _controller.store.addListener(_onChanged);
    CloudModelStore.instance.addListener(_onChanged);
    _picker.subscribeCopy(
      onStarted: _onCopyStarted,
      onProgress: _onCopyProgress,
    );
    unawaited(_controller.initializeOnce());
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Activity 可能被系统销毁过：原生桥在 onDestroy 里释放了模型，
      // 而 Dart 侧状态可能还停在「已加载」。回到前台必须对一次账，
      // 否则这一页会继续显示一个已经不存在的引擎。
      unawaited(_controller.resyncWithEngine());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onChanged);
    _controller.store.removeListener(_onChanged);
    CloudModelStore.instance.removeListener(_onChanged);
    // 页面退出了就没有"取消"按钮了：正在进行的复制必须自己停下，
    // 否则它会继续往私有目录写几百 MB，还留一个没人管的临时文件。
    if (_copying) {
      unawaited(_picker.cancel());
    }
    // 注意：**不在这里卸载模型**。模型是进程级资源，助手页还要用；
    // 退出页面就释放会让用户每次切回来都要等 1.3 秒重新加载。
    // 释放入口是显式的「卸载」按钮、删除模型，以及应用进程结束。
    super.dispose();
  }

  void _onCopyStarted(int total) {
    if (!mounted) {
      return;
    }
    setState(() {
      _copying = true;
      _cancelSent = false;
      _copyProgress = ModelCopyProgress(copied: 0, total: total);
      _notice = null;
    });
  }

  void _onCopyProgress(ModelCopyProgress progress) {
    if (!mounted || !_copying) {
      return;
    }
    setState(() => _copyProgress = progress);
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 页内提示：可被下一次操作覆盖，页面退出即消失。
  void _notify(String text) {
    if (!mounted) {
      return;
    }
    setState(() => _notice = text);
  }

  LocalModelStatus get _status => _controller.status;

  Future<void> _pick() async {
    if (_copying) {
      return;
    }
    // 先清掉上一次留下的残片：不清的话，用户这次点了取消，
    // 上一次失败留下的完整体会被当成"刚选的文件"接进来。
    await _controller.store.clearPreparedTemp();
    final String tempPath = await _controller.store.preparedTempPath();

    final int? free = await _picker.freeBytes();
    if (mounted) {
      setState(() {
        _cancelSent = false;
      });
    }

    PickResult picked;
    try {
      picked = await _picker.pick(targetPath: tempPath);
    } on ModelPickerException catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _copying = false;
        _copyProgress = null;
      });
      // 复制失败可能留下半截临时文件（原生尽力删了，但删不掉也允许存在）。
      await _controller.store.clearPreparedTemp();
      _notify(error.message);
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _copying = false;
      _copyProgress = null;
    });

    final ModelImportNotice? notice = ModelImportFeedback.afterPick(picked);
    if (notice != null) {
      if (notice.cleanupTemp) {
        await _controller.store.clearPreparedTemp();
      }
      if (mounted) {
        _notify(notice.text);
      }
      return;
    }

    // 走到这里只可能是 PickCopied：真的拿到了文件，才允许落地。
    // 取消晚了一步、文件已经拷完，也走这条路——**绝不能**反过来
    // 说"已取消"而文件其实留下来了。
    final PickedModelFile file = (picked as PickCopied).file;
    final ModelImportResult result = await _controller.adoptPrepared(
      displayName: file.name,
      availableBytes: free,
    );
    if (!mounted) {
      return;
    }
    final String? raced = ModelImportFeedback.afterAdopt(
      result: result,
      cancelSent: _cancelSent,
    );
    if (raced != null) {
      _notify(raced);
    } else {
      _reportImport(result);
    }
  }

  void _reportImport(ModelImportResult result) {
    switch (result.outcome) {
      case ModelImportOutcome.imported:
        _notify('模型文件已就位，下一步是"加载模型"');
      case ModelImportOutcome.cancelled:
        _notify('已取消导入，原有模型没有被改动');
      case ModelImportOutcome.rejected:
      case ModelImportOutcome.failed:
      case ModelImportOutcome.busy:
        _notify(result.message ?? '导入没有成功');
    }
  }

  Future<void> _load() async {
    // 一次做完「加载 + 验证」：用户点的是「加载模型」，期望的是它能用。
    // 只加载不验证会让徽标写「已加载」而助手仍在演示模式（P7 缺陷根因）。
    final ModelPrepareResult result = await _controller.loadAndVerify();
    if (!mounted) {
      return;
    }
    if (result.usable) {
      _notify('模型已加载，测试推理通过，助手现在会用它回答');
    } else if (result.loaded) {
      _notify(result.failure ?? '模型已加载，但测试推理没有通过');
    } else {
      _notify(result.failure ?? '模型加载失败');
    }
  }

  Future<void> _smokeTest() async {
    final GenerateResult result = await _controller.runSmokeTest();
    if (!mounted) {
      return;
    }
    if (result.failed) {
      _notify(result.error ?? '测试推理失败');
    }
  }

  Future<void> _unload() async {
    await _controller.unload();
    if (mounted) {
      // 卸载后引擎不再持有模型，"上一次测试推理"的耗时与输出也就无从复核了。
      // 留着会和空的勾选框自相矛盾（"完成一次测试推理 · 耗时 644 ms"却没勾）。
      _notify('已卸载，模型文件仍然保留');
    }
  }

  Future<void> _delete() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除本地模型？'),
        content: const Text(
          '只会删掉应用私有目录里的模型副本，不会影响你手机里的原文件，'
          '也不会影响清单、聊天和附件。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    await _controller.deleteModel();
    if (mounted) {
      _notify('模型已删除');
    }
  }

  @override
  Widget build(BuildContext context) {
    final LocalModelStatus status = _status;

    if (!widget.localOnly && widget.controller == null) {
      final records = <(int, Widget)>[
        if (_controller.store.record case final record?)
          (
            record.importedAt.microsecondsSinceEpoch,
            AppCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text(record.displayName),
                trailing: IconButton(
                  tooltip: '删除模型',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _delete,
                ),
              ),
            ),
          ),
        for (final value in CloudModelStore.instance.configs)
          (
            int.tryParse(value.id) ?? 0,
            AppCard(
              padding: EdgeInsets.zero,
              child: ListTile(
                title: Text('${value.provider} · ${value.model}'),
                trailing: IconButton(
                  tooltip: '删除模型',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteApi(value),
                ),
              ),
            ),
          ),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      final hasModels =
          _controller.store.record != null ||
          CloudModelStore.instance.configs.isNotEmpty;
      return AppScaffold(
        title: 'AI 模型管理',
        trailing: hasModels
            ? IconButton(
                tooltip: '添加模型',
                onPressed: _showAddOptions,
                icon: const Icon(Icons.add),
              )
            : null,
        body: ListView(
          children: [
            if (!hasModels)
              Row(
                children: [
                  Expanded(
                    child: AppCard(
                      key: const Key('model-warehouse-local'),
                      backgroundColor:
                          Theme.of(context).brightness == Brightness.dark
                          ? context.palette.surface
                          : const Color(0xFFFFF3D6),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AiModelPage(localOnly: true),
                        ),
                      ),
                      child: const Column(
                        children: [
                          Icon(Icons.memory_outlined),
                          SizedBox(height: 8),
                          Text('本地模型导入'),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.m),
                  Expanded(
                    child: AppCard(
                      key: const Key('model-warehouse-api'),
                      backgroundColor:
                          Theme.of(context).brightness == Brightness.dark
                          ? context.palette.surface
                          : const Color(0xFFEAF2FF),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const CloudModelPage(),
                        ),
                      ),
                      child: const Column(
                        children: [
                          Icon(Icons.cloud_outlined),
                          SizedBox(height: 8),
                          Text('API 导入'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            for (final entry in records)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.m),
                child: entry.$2,
              ),
          ],
        ),
      );
    }

    return AppScaffold(
      title: '本地模型',
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
        children: <Widget>[
          _statusCard(context, status),
          const SizedBox(height: AppSpacing.m),
          if (_notice != null) ...<Widget>[
            _noticeCard(context, _notice!),
            const SizedBox(height: AppSpacing.m),
          ],
          if (_copying || status.stage == LocalModelStage.importing)
            _importingCard(context),
          if (status.failure != null &&
              status.stage != LocalModelStage.importing &&
              !_copying)
            _failureCard(context, status.failure!),
          _actionsCard(context, status),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 状态卡
  // ---------------------------------------------------------------------------

  Widget _statusCard(BuildContext context, LocalModelStatus status) {
    final AppPalette palette = context.palette;
    return AppCard(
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
                  Icons.memory_rounded,
                  size: 19,
                  color: palette.brandInk,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('本地模型', style: AppTypography.cardTitle(context)),
                    Text(
                      _controller.store.record?.displayName ?? '还没有导入文件',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context),
                    ),
                  ],
                ),
              ),
              StatusTag(
                label: _stageTagText(status.stage),
                tone: _stageTone(status.stage),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 导入进度
  // ---------------------------------------------------------------------------

  Widget _importingCard(BuildContext context) {
    final AppPalette palette = context.palette;
    // 两段进度分开算：复制阶段看原生上报的字节数，落地阶段看 store 的进度。
    final ModelCopyProgress? copy = _copying ? _copyProgress : null;
    final double progress =
        copy?.fraction ?? (copy != null ? 0 : _controller.store.progress);
    final String label = copy != null
        ? copy.label
        : (progress <= 0
              ? '准备中…'
              : '已复制 ${(progress * 100).toStringAsFixed(0)}%');
    final String title = _copying ? '正在复制模型文件…' : '正在校验并保存模型文件…';

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: AppCard(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: AppTypography.body(context)),
            const SizedBox(height: AppSpacing.s),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress <= 0 ? null : progress,
                minHeight: 6,
                backgroundColor: palette.surfaceAlt,
              ),
            ),
            const SizedBox(height: AppSpacing.s),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(label, style: AppTypography.caption(context)),
                ),
                TextButton(
                  // 取消受理之后禁用：重复点没有意义，也不该重复提示。
                  onPressed: _cancelSent ? null : _cancelImport,
                  child: Text(_cancelSent ? '正在取消…' : '取消导入'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 取消导入：复制阶段要停原生复制，落地阶段要停 store 的校验。
  ///
  /// 两段不是同一个开关——这就是"只在 Dart 层设一个标志"不行的原因：
  /// 复制发生在原生线程，它读不到 Dart 的变量。
  Future<void> _cancelImport() async {
    if (_copying) {
      final bool accepted = await _picker.cancel();
      if (!mounted) {
        return;
      }
      if (!accepted) {
        // 原生已经拷完了，取消来不及。**不能**说"已取消"。
        setState(() => _cancelSent = false);
        _notify('这一份已经复制完了，正在导入；如果需要换一个，稍后点「更换模型文件」。');
        return;
      }
      setState(() => _cancelSent = true);
      _notify('已请求取消，正在停下并清理临时文件');
      return;
    }
    _controller.cancelImport();
    _notify('已请求取消，正在收尾');
  }

  Widget _noticeCard(BuildContext context, String message) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: palette.infoSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 18, color: palette.onInfoSoft),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              message,
              style: AppTypography.caption(context)
                  .copyWith(color: palette.onInfoSoft),
            ),
          ),
        ],
      ),
    );
  }

  Widget _failureCard(BuildContext context, String message) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.m),
        decoration: BoxDecoration(
          color: palette.dangerSoft,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.error_outline_rounded,
              size: 18,
              color: palette.onDangerSoft,
            ),
            const SizedBox(width: AppSpacing.s),
            Expanded(
              child: Text(
                message,
                style: AppTypography.caption(context)
                    .copyWith(color: palette.onDangerSoft),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 操作区
  // ---------------------------------------------------------------------------

  Widget _actionsCard(BuildContext context, LocalModelStatus status) {
    final List<Widget> buttons = <Widget>[];
    // 复制期间也要算 busy：否则用户能在复制途中再点一次"更换"，起第二次写入。
    final bool busy =
        _copying ||
        status.stage == LocalModelStage.importing ||
        status.stage == LocalModelStage.loading;

    if (!status.filePresent) {
      buttons.add(_primary(context, '选择模型文件（.gguf）', busy ? null : _pick));
    } else {
      if (!status.engineLoaded) {
        buttons.add(_primary(context, '加载模型', busy ? null : _load));
      } else if (!status.inferenceVerified) {
        buttons.add(_primary(context, '验证一次（测试推理）', busy ? null : _smokeTest));
      } else {
        buttons.add(_primary(context, '再验证一次', busy ? null : _smokeTest));
      }
      buttons.add(const SizedBox(height: AppSpacing.s));
      buttons.add(_secondary(context, '更换模型文件', busy ? null : _pick));
      if (status.engineLoaded) {
        // 复制期间也置灰：这一排按钮里只有它还能点，用户会以为"导入不受影响"。
        // 实际上卸载会改写引擎状态，和正在进行的导入叠在一起，提示语就会
        // 变成"已卸载"＋"正在复制"，说不清到底在做什么。
        buttons.add(_secondary(context, '卸载（释放内存）', busy ? null : _unload));
      }
      buttons.add(
        _secondary(context, '删除模型', busy ? null : _delete, danger: true),
      );
    }

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('操作', style: AppTypography.cardTitle(context)),
          const SizedBox(height: AppSpacing.m),
          ...buttons,
        ],
      ),
    );
  }

  Widget _primary(BuildContext context, String label, VoidCallback? onTap) {
    final AppPalette palette = context.palette;
    final bool enabled = onTap != null;
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: enabled ? palette.brandFill : palette.neutralSoft,
          foregroundColor: enabled ? palette.onBrand : palette.textHint,
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        child: Text(label),
      ),
    );
  }

  Widget _secondary(
    BuildContext context,
    String label,
    VoidCallback? onTap, {
    bool danger = false,
  }) {
    final AppPalette palette = context.palette;
    return SizedBox(
      width: double.infinity,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: onTap == null
              ? palette.textHint
              : (danger ? palette.danger : palette.brandInk),
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        child: Text(label),
      ),
    );
  }

  static String _stageTagText(LocalModelStage stage) {
    switch (stage) {
      case LocalModelStage.absent:
        return '未导入';
      case LocalModelStage.importing:
        return '导入中';
      case LocalModelStage.fileOk:
        return '文件已检查';
      case LocalModelStage.loading:
        return '加载中';
      case LocalModelStage.engineReady:
        return '已加载';
      case LocalModelStage.verified:
        return '已验证可用';
      case LocalModelStage.failed:
        return '失败';
    }
  }

  static StatusTone _stageTone(LocalModelStage stage) {
    switch (stage) {
      case LocalModelStage.verified:
        return StatusTone.success;
      case LocalModelStage.importing:
      case LocalModelStage.loading:
        return StatusTone.info;
      case LocalModelStage.fileOk:
      case LocalModelStage.engineReady:
        return StatusTone.warning;
      case LocalModelStage.failed:
        return StatusTone.danger;
      case LocalModelStage.absent:
        return StatusTone.neutral;
    }
  }
}
