import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_card.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../ai_cloud/data/cloud_model_store.dart';
import '../../../ai_local/data/local_model_controller.dart';
import '../../../ai_local/data/local_model_runtime.dart';
import '../../../ai_local/domain/local_model_status.dart';

/// 「我的」页面第一块：**AI 模型状态面板**。
///
/// ## 文案原则（重要）
///
/// 这块面板的每一个字都必须来自 [LocalModelController] 的真实状态：
/// - 「文件检查通过」不等于「可用」，两句话不能混用；
/// - 引擎没加载时，回复来源写「预设规则 · 演示」，因为那时 AI 助手确实
///   在用本地规则回答；
/// - 不显示伪造的参数量、显存占用、推理耗时。
class AiModelStatusCard extends StatefulWidget {
  const AiModelStatusCard({super.key, this.onTap, this.controller});

  final VoidCallback? onTap;

  /// 测试注入用。
  final LocalModelController? controller;

  @override
  State<AiModelStatusCard> createState() => _AiModelStatusCardState();
}

class _AiModelStatusCardState extends State<AiModelStatusCard> {
  late final LocalModelController _controller =
      widget.controller ?? LocalModelRuntime.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    CloudModelStore.instance.addListener(_onChanged);
    // 卡片在「我的」首页，用户可能直接从通知栏进来就看到它，
    // 所以这里也要推一次冷启动检查（幂等，真的只跑一次）。
    _controller.initializeOnce();
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    CloudModelStore.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final LocalModelStatus status = _controller.status;
    final bool cloud =
        CloudModelStore.instance.assistantConfig?.assistantEnabled == true;
    final bool missing = !CloudModelStore.instance.assistantUsesLocal && !cloud;

    return AppCard(
      onTap: widget.onTap,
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
                child: Text('AI 模型管理', style: AppTypography.cardTitle(context)),
              ),
              StatusTag(
                label: missing
                    ? '模型不可用'
                    : cloud
                    ? '云端已启用'
                    : _tagLabel(status),
                tone: missing
                    ? StatusTone.warning
                    : cloud
                    ? StatusTone.success
                    : _tagTone(status),
                compact: true,
              ),
              const SizedBox(width: AppSpacing.xs),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          _row(
            context,
            '助手模型',
            missing
                ? '请重新选择模型'
                : cloud
                ? '${CloudModelStore.instance.assistantConfig!.provider} · ${CloudModelStore.instance.assistantConfig!.model}'
                : _stateText(status),
            palette.textSecondary,
          ),
          if (cloud) ...<Widget>[
            const SizedBox(height: AppSpacing.s),
            Text(
              '对话内容将发送至所选云端服务。',
              style: AppTypography.caption(context)
                  .copyWith(color: palette.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  /// 面板上的一句话状态。**刻意比 [LocalModelStatus.label] 短**：
  /// 卡片只有一行，长句会被截断，截断后会丢掉"尚未加载"这半句。
  static String _stateText(LocalModelStatus status) {
    switch (status.stage) {
      case LocalModelStage.absent:
        return '未加载本地模型';
      case LocalModelStage.importing:
        return '正在导入模型文件…';
      case LocalModelStage.fileOk:
        return '文件已检查（尚未加载）';
      case LocalModelStage.loading:
        return '正在加载到内存…';
      case LocalModelStage.engineReady:
        return '已加载（尚未验证推理）';
      case LocalModelStage.verified:
        return '可用（已跑通一次推理）';
      case LocalModelStage.failed:
        return status.failure ?? '加载或推理失败';
    }
  }

  static String _tagLabel(LocalModelStatus status) {
    switch (status.stage) {
      case LocalModelStage.absent:
        return '未导入';
      case LocalModelStage.importing:
        return '导入中';
      case LocalModelStage.fileOk:
        return '已检查';
      case LocalModelStage.loading:
        return '加载中';
      case LocalModelStage.engineReady:
        return '已加载';
      case LocalModelStage.verified:
        return '可用';
      case LocalModelStage.failed:
        return '失败';
    }
  }

  static StatusTone _tagTone(LocalModelStatus status) {
    switch (status.stage) {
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

  Widget _row(
    BuildContext context,
    String label,
    String value,
    Color valueColor,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 72,
          child: Text(label, style: AppTypography.caption(context)),
        ),
        Expanded(
          child: Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption(context)
                .copyWith(color: valueColor, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}
