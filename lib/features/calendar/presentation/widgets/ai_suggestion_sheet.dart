import 'package:flutter/material.dart';

import '../../../../core/constants/app_strings.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_feedback.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/data/arrangement_store.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/calendar_event.dart';
import '../../../tasks/presentation/arrangement_presentation.dart';

/// **AI 建议**的只读面板（B6）。
///
/// ## 为什么正式安排不走这里
///
/// B6 要求「点考试 / 任务 / 个人安排都进入统一的 `ArrangementDetailPage`」。
/// 建议不是正式安排：它没有清单里的位置、没有「已完成」这个概念，也不该
/// 出现「编辑 / 删除安排」这些动作。所以它留在面板里，并把「该怎么变成
/// 正式安排」说清楚。
///
/// ## 确认之后会发生什么
///
/// 点「确认加入」→ `isAiSuggested` 变 false → 它立刻出现在清单、概览、
/// 日历正式区。**类型不变**：AI 猜的是任务就还是任务，只是从「建议」
/// 变成了「你认下的一条」。要改类型在详情页里改。
///
/// 批量接管（一次确认一堆建议、自动排期）是 B7 的事，这里只做单条确认。
///
/// 按钮自己带「提交中」状态：确认一次要落库，落库期间禁点、显示转圈，
/// **只有写成功了才关面板并说「已加入清单」**（V2.8 R1）。
Future<void> showAiSuggestionSheet(
  BuildContext context, {
  required CalendarEvent event,
  required Arrangement arrangement,
}) {
  final AppPalette palette = context.palette;
  final String duration =
      arrangementDurationLabel(arrangement.durationMinutes) ?? '未设置预计耗时';

  return AppBottomSheet.show<void>(
    context,
    title: event.title,
    subtitle: '${event.dateLabel} · ${arrangement.arrangementType?.label ?? ''}',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _detailRow(context, Icons.schedule_rounded, '时间', event.timeRange),
        _detailRow(context, Icons.timelapse_rounded, '预计耗时', duration),
        if (event.location.trim().isNotEmpty)
          _detailRow(context, Icons.place_outlined, '地点', event.location),
        _detailRow(
          context,
          Icons.notes_rounded,
          '备注',
          event.note.trim().isEmpty ? '无' : event.note,
        ),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            // 标签只写三类之一：建议是**状态**，不是第四种类型。
            if (arrangement.arrangementType != null)
              StatusTag(
                label: arrangement.arrangementType!.label,
                tone: arrangementTypeTone(arrangement.arrangementType!),
              ),
            const StatusTag(label: 'AI 建议 · 待确认', tone: StatusTone.info),
          ],
        ),
        const SizedBox(height: AppSpacing.l),
        Text(
          '这是 AI 提的时间建议，还没进入清单。确认加入后它会出现在清单、'
          '概览和日历里；也可以先不管它，它只留在日历的建议区。',
          style: AppTypography.body(context)
              .copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: AppSpacing.l),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, size: 17),
                label: const Text('暂不处理'),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: _ConfirmSuggestionButton(arrangement: arrangement),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.m),
        Text(
          AppStrings.demoOnly,
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
      ],
    ),
  );
}

Widget _detailRow(
  BuildContext context,
  IconData icon,
  String label,
  String value,
) {
  final AppPalette palette = context.palette;
  return Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.m),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 17, color: palette.brand),
        const SizedBox(width: AppSpacing.m),
        SizedBox(
          width: 58,
          child: Text(label, style: AppTypography.caption(context)),
        ),
        Expanded(
          child: Text(value, style: AppTypography.body(context)),
        ),
      ],
    ),
  );
}

/// 「确认加入」按钮。
///
/// 为什么单独抽成一个 StatefulWidget：面板本体是无状态的，而这里需要一个
/// 「正在提交」的开关来禁点 + 转圈。状态留在按钮里，面板的其余部分不用改。
class _ConfirmSuggestionButton extends StatefulWidget {
  const _ConfirmSuggestionButton({required this.arrangement});

  final Arrangement arrangement;

  @override
  State<_ConfirmSuggestionButton> createState() =>
      _ConfirmSuggestionButtonState();
}

class _ConfirmSuggestionButtonState extends State<_ConfirmSuggestionButton> {
  bool _saving = false;

  Future<void> _confirm() async {
    if (_saving) {
      return;
    }
    setState(() => _saving = true);
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    final bool ok;
    try {
      ok = await ArrangementStore.instance
          .confirmSuggestion(widget.arrangement.id);
    } on LocalWriteException {
      if (!mounted) {
        return;
      }
      // 失败：面板**不关**，用户可以看清「没生效」再点一次。
      setState(() => _saving = false);
      AppFeedback.writeFailed(context);
      return;
    }
    if (!mounted) {
      return;
    }
    Navigator.of(context).maybePop();
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(ok ? '已加入清单，概览和日历同步更新' : '这条建议已经不在了'),
        duration: const Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: _saving ? null : _confirm,
      icon: _saving
          ? const SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.check_rounded, size: 17),
      label: Text(_saving ? '正在保存…' : '确认加入'),
    );
  }
}
