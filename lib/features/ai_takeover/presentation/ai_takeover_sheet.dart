import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../data/ai_takeover_store.dart';
import '../../ai_cloud/data/cloud_model_store.dart';
import '../../ai_cloud/presentation/model_selection_page.dart';
import '../../ai_local/data/local_model_runtime.dart';

/// AI 接管说明面板（V2.7 B7）。
///
/// 「我的」和「消息」两处入口打开的都是**这一个**面板：开关与模式直接读写
/// [AiTakeoverStore]，所以两处永远同步。面板本身不持有状态。
///
/// 三条不能含糊的事：
/// 1. 能做什么、不能做什么逐条写清，不写「智能识别」这种听起来更强的词；
/// 2. 明确「不是通知监听、不读其他应用、不联网」；
/// 3. 如实说明设置持久化及后台处理的限制。
class AiTakeoverSheet extends StatefulWidget {
  const AiTakeoverSheet({super.key});

  static Future<void> show(BuildContext context) {
    return AppBottomSheet.show<void>(
      context,
      title: 'AI 接管',
      child: const AiTakeoverSheet(),
    );
  }

  @override
  State<AiTakeoverSheet> createState() => _AiTakeoverSheetState();
}

class _AiTakeoverSheetState extends State<AiTakeoverSheet> {
  final AiTakeoverStore _store = AiTakeoverStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onChanged);
    CloudModelStore.instance.addListener(_onChanged);
    LocalModelRuntime.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onChanged);
    CloudModelStore.instance.removeListener(_onChanged);
    LocalModelRuntime.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool _saving = false;

  Future<void> _toggle(bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (value) {
        final result = await _store.enable();
        if (mounted) _notify(result);
      } else {
        await _store.disable();
        if (mounted) _feedback('已关闭 AI 接管，消息与安排都没有改动');
      }
    } catch (_) {
      if (mounted) _feedback('接管设置保存或处理失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _start() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final result = await _store.enable(mode: _store.mode);
      if (!mounted) return;
      _notify(result);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _feedback('接管设置保存或处理失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _notify(({int drafted, int converted}) result) {
    if (result.converted > 0) {
      _feedback('已启动 AI 接管 · 自动加入 ${result.converted} 条安排');
    } else if (result.drafted > 0) {
      _feedback('已启动 AI 接管 · ${result.drafted} 条消息已有待确认内容');
    } else {
      _feedback('已启动 AI 接管 · 当前没有待处理消息');
    }
  }

  void _feedback(String text) {
    // 面板随时可能被关掉，先把 messenger 拿在手上再提示。
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool enabled = _store.enabled;
    final takeoverModel = CloudModelStore.instance.takeoverConfig;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // 状态 + 开关：开关就是「启动 / 关闭」，和两处入口显示的完全一致。
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('当前状态', style: AppTypography.overline(context)),
                  const SizedBox(height: 2),
                  Text(
                    enabled ? '已开启' : '已关闭',
                    style: AppTypography.cardTitle(context),
                  ),
                ],
              ),
            ),
            Switch(
              key: const Key('ai-takeover-switch'),
              value: enabled,
              onChanged: _saving ? null : _toggle,
              activeThumbColor: palette.onBrand,
              activeTrackColor: palette.brandFill,
            ),
          ],
        ),
        if (enabled) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          Text(
            _store.isProcessing
                ? '正在识别待处理消息'
                : _store.lastProcessingError != null
                ? '部分消息处理失败，消息已保留。'
                : _store.lastRunResult != null
                ? '最近处理：检查 ${_store.lastRunResult!.drafted} 条，加入 ${_store.lastRunResult!.converted} 条'
                : '等待处理消息',
          ),
          TextButton(onPressed: _store.retryPending, child: const Text('重试处理')),
        ],
        const SizedBox(height: AppSpacing.m),
        Text('当前模型', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            key: const Key('takeover-manage-models'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              takeoverModel != null
                  ? '${takeoverModel.provider} · ${takeoverModel.model}'
                  : CloudModelStore.instance.takeoverUsesLocal
                  ? '本地模型 · ${LocalModelRuntime.controller.store.record?.displayName ?? '通义千问'}'
                  : '所选模型不可用',
            ),
            subtitle: Text(
              CloudModelStore.instance.takeoverUsesLocal
                  ? (LocalModelRuntime.controller.status.usable ? '已就绪' : '未就绪')
                  : takeoverModel == null
                  ? '请重新选择模型'
                  : '当前使用',
            ),
            trailing: const Text('更换'),
            onTap: _saving
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ModelSelectionPage(
                        consumer: ModelConsumer.takeover,
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        if (!enabled)
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '暂不启动',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  key: const Key('ai-takeover-start'),
                  label: '启动 AI 接管',
                  icon: Icons.auto_mode_rounded,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: _start,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
