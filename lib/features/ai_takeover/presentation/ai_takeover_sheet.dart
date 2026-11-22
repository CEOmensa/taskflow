import 'package:flutter/material.dart';

import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../data/ai_takeover_store.dart';

/// AI 接管说明面板（V2.7 B7）。
///
/// 「我的」和「消息」两处入口打开的都是**这一个**面板：开关与模式直接读写
/// [AiTakeoverStore]，所以两处永远同步。面板本身不持有状态。
///
/// 三条不能含糊的事：
/// 1. 能做什么、不能做什么逐条写清，不写「智能识别」这种听起来更强的词；
/// 2. 明确「不是通知监听、不读其他应用、不联网」；
/// 3. 明确「设置只在本次会话有效，重启回到关闭」。
class AiTakeoverSheet extends StatefulWidget {
  const AiTakeoverSheet({super.key});

  static Future<void> show(BuildContext context) {
    return AppBottomSheet.show<void>(
      context,
      title: 'AI 接管',
      subtitle: '从待处理消息里提取考试、任务与个人安排',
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
  }

  @override
  void dispose() {
    _store.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _toggle(bool value) async {
    if (value) {
      // 开启接管期间会真的写库（生成草稿 / 转换安排），
      // 所以「已启动」必须等提交完成再说（V2.8 R1）。
      final ({int drafted, int converted}) result = await _store.enable();
      if (!mounted) {
        return;
      }
      _notify(result);
    } else {
      _store.disable();
      _feedback('已关闭 AI 接管，消息与安排都没有改动');
    }
  }

  Future<void> _start() async {
    final ({int drafted, int converted}) result =
        await _store.enable(mode: _store.mode);
    if (!mounted) {
      return;
    }
    _notify(result);
    Navigator.of(context).pop();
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
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool enabled = _store.enabled;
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
                    enabled
                        ? '已开启 · ${_store.mode.label}'
                        : '已关闭',
                    style: AppTypography.cardTitle(context),
                  ),
                ],
              ),
            ),
            Switch(
              key: const Key('ai-takeover-switch'),
              value: enabled,
              onChanged: _toggle,
              activeThumbColor: palette.onBrand,
              activeTrackColor: palette.brandFill,
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.m),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.m),
          decoration: BoxDecoration(
            color: palette.surfaceAlt,
            borderRadius: AppRadius.cardBorder,
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            children: <Widget>[
              _bullet(context, '从「待处理」消息里提取安排，一条消息最多生成一条安排'),
              _bullet(context, '判断它是考试、任务还是个人安排——AI 建议不是第四类'),
              _bullet(context, '尝试提取名称、日期、时间与预计耗时，识别不出就留空'),
              _bullet(context, '拿不准分类时保留在待处理，交给你自己选，不硬猜'),
              _bullet(context, '不会自动删除消息，也不会永久删除'),
              _bullet(context, '当前使用本地演示规则，不是模型推理'),
              _bullet(context, '不是系统通知监听，不读取微信 / QQ 等应用的真实消息'),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('模式', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        for (final AiTakeoverMode mode in AiTakeoverMode.values) ...<Widget>[
          _ModeOption(
            key: Key('ai-takeover-mode-${mode.name}'),
            mode: mode,
            selected: _store.mode == mode,
            onTap: () => _store.setMode(mode),
          ),
          if (mode != AiTakeoverMode.values.last)
            const SizedBox(height: AppSpacing.s),
        ],
        const SizedBox(height: AppSpacing.l),
        if (enabled)
          SizedBox(
            width: double.infinity,
            child: SecondaryButton(
              label: '关闭 AI 接管',
              icon: Icons.power_settings_new_rounded,
              dangerous: true,
              height: AppSpacing.smallButtonHeight + 4,
              onPressed: () {
                _store.disable();
                _feedback('已关闭 AI 接管，消息与安排都没有改动');
              },
            ),
          )
        else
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
        const SizedBox(height: AppSpacing.m),
        Text(
          AiTakeoverStore.sessionNotice,
          style: AppTypography.caption(context).copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          AiTakeoverStore.demoBoundary,
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
        const SizedBox(height: AppSpacing.s),
        Row(
          children: <Widget>[
            StatusTag(
              label: enabled ? '演示 · 已开启' : '演示 · 已关闭',
              tone: StatusTone.neutral,
              compact: true,
            ),
          ],
        ),
      ],
    );
  }

  Widget _bullet(BuildContext context, String text) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: palette.brand,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              text,
              style: AppTypography.caption(context).copyWith(height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// 模式单选项：一行标题 + 一句说明，选中描边、未选中细线。
class _ModeOption extends StatelessWidget {
  const _ModeOption({
    super.key,
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final AiTakeoverMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: mode.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.cardBorder,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.m),
          decoration: BoxDecoration(
            color: selected ? palette.brandSoft : palette.surface,
            borderRadius: AppRadius.cardBorder,
            border: Border.all(
              color: selected ? palette.brand : palette.divider,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: AppSpacing.iconSmall + 2,
                color: selected ? palette.brandInk : palette.textHint,
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(mode.label, style: AppTypography.bodyStrong(context)),
                    const SizedBox(height: 2),
                    Text(
                      mode.description,
                      style: AppTypography.caption(context),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
