import 'package:flutter/material.dart';

import '../../../../design_system/colors.dart';
import '../../../../design_system/components/ai_response_card.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../model/ai_chat_message.dart';

/// **只读**列表卡片：把一次查询的分组结果画出来。
///
/// 与旧的任务查询卡的区别：
/// - 分组来自清单页同一套口径（已逾期 / 今天 / 即将到期 / 未来 / 无截止时间），
///   不是助手自己另发明一套；
/// - 每一行的时间文案由数据层格式化好再传进来，卡片不推算时间、不补「00:00」；
/// - 卡片上**没有任何会改数据的按钮**，点一行只是进详情看，与查询本身无关。
class AiListCard extends StatelessWidget {
  const AiListCard({
    super.key,
    required this.payload,
    this.onOpen,
  });

  final AiListPayload payload;

  /// 点一行时按 arrangementId 打开详情。为 null 时整张卡片不可点。
  final ValueChanged<String>? onOpen;

  @override
  Widget build(BuildContext context) {
    final List<AiListSection> sections = payload.sections
        .where((AiListSection s) => !s.isEmpty)
        .toList(growable: false);
    return AiResponseCard(
      icon: Icons.format_list_bulleted_rounded,
      title: payload.title,
      subtitle: payload.subtitle,
      footer: payload.footer == null
          ? null
          : Text(
              payload.footer!,
              style: AppTypography.caption(context),
            ),
      child: sections.isEmpty
          ? Text(
              payload.emptyText.isEmpty ? '没有查到内容。' : payload.emptyText,
              style: AppTypography.body(context),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int i = 0; i < sections.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.m),
                  _Section(section: sections[i], onOpen: onOpen),
                ],
              ],
            ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.section, this.onOpen});

  final AiListSection section;
  final ValueChanged<String>? onOpen;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          section.heading,
          style: AppTypography.overline(context).copyWith(
            fontSize: 11.5,
            letterSpacing: 0,
            color: palette.textSecondary,
          ),
        ),
        if (section.note != null) ...<Widget>[
          const SizedBox(height: 2),
          Text(section.note!, style: AppTypography.caption(context)),
        ],
        const SizedBox(height: AppSpacing.xs),
        for (int i = 0; i < section.rows.length; i++) ...<Widget>[
          if (i > 0) Divider(height: AppSpacing.l, color: palette.divider),
          _Row(row: section.rows[i], onOpen: onOpen),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row, this.onOpen});

  final AiListRow row;
  final ValueChanged<String>? onOpen;

  static StatusTone _toneOf(AiListTone tone) {
    switch (tone) {
      case AiListTone.neutral:
        return StatusTone.neutral;
      case AiListTone.info:
        return StatusTone.info;
      case AiListTone.warning:
        return StatusTone.warning;
      case AiListTone.danger:
        return StatusTone.danger;
      case AiListTone.success:
        return StatusTone.success;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final String? id = row.arrangementId;
    final bool tappable = id != null && onOpen != null;
    final Widget content = Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  row.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(context)
                      .copyWith(fontWeight: FontWeight.w500),
                ),
                if (row.meta.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(row.meta, style: AppTypography.caption(context)),
                ],
              ],
            ),
          ),
          if (row.badge != null) ...<Widget>[
            const SizedBox(width: AppSpacing.s),
            StatusTag(label: row.badge!, tone: _toneOf(row.tone)),
          ],
          if (tappable) ...<Widget>[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded,
                size: 18, color: palette.textHint),
          ],
        ],
      ),
    );
    if (!tappable) {
      return content;
    }
    return Semantics(
      button: true,
      label: '查看 ${row.title}',
      child: InkWell(
        onTap: () => onOpen!(id),
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: content,
      ),
    );
  }
}
