import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/inbox_message.dart';
import '../mock/inbox_mock_data.dart';
import 'widgets/inbox_message_card.dart';

/// 收集箱筛选维度。
enum InboxFilter {
  all('全部'),
  pending('待处理'),
  recognized('已识别'),
  converted('已转任务'),
  archived('已归档');

  const InboxFilter(this.label);

  final String label;
}

/// 收集箱：项目一不监听通知、不接收分享、不做 AI 识别，
/// 但搜索、分类筛选、卡片详情、手动导入与空状态都是真实交互。
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  final TextEditingController _searchController = TextEditingController();
  late final DateTime _now = DateTime.now();
  late final List<InboxMessage> _messages = InboxMockData.items(_now);
  String _query = '';
  InboxFilter _filter = InboxFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(InboxMessage message) {
    switch (_filter) {
      case InboxFilter.all:
        break;
      case InboxFilter.pending:
        if (message.status != MessageStatus.pending) {
          return false;
        }
      case InboxFilter.recognized:
        if (message.status != MessageStatus.recognized) {
          return false;
        }
      case InboxFilter.converted:
        if (message.status != MessageStatus.converted) {
          return false;
        }
      case InboxFilter.archived:
        if (message.status != MessageStatus.archived) {
          return false;
        }
    }
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    return '${message.summary} ${message.detail} ${message.sourceLabel}'
        .toLowerCase()
        .contains(q);
  }

  void _resetFilter() {
    _searchController.clear();
    setState(() {
      _query = '';
      _filter = InboxFilter.all;
    });
  }

  void _openDetail(InboxMessage message) {
    AppBottomSheet.show<void>(
      context,
      title: message.sourceLabel,
      subtitle: message.receivedLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(message.summary, style: AppTypography.cardTitle(context)),
          const SizedBox(height: AppSpacing.m),
          Text(message.detail, style: AppTypography.body(context)),
          const SizedBox(height: AppSpacing.l),
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '转为任务',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () {
                    Navigator.of(context).pop();
                    AppFeedback.comingSoon(context, feature: '消息转任务');
                  },
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  label: '归档',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () {
                    Navigator.of(context).pop();
                    AppFeedback.comingSoon(context, feature: '消息归档');
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Text(AppStrings.demoOnly,
              style: AppTypography.caption(context)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<InboxMessage> visible =
        _messages.where(_matches).toList(growable: false);
    final int pendingCount = _messages
        .where((InboxMessage m) => m.status == MessageStatus.pending)
        .length;

    return AppScaffold(
      title: AppStrings.inbox,
      subtitle: '把散落的信息先收进来',
      trailing: _importButton(context, palette),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _StatTile(
                  label: '消息总数',
                  value: '${_messages.length}',
                  icon: Icons.all_inbox_rounded,
                ),
              ),
              const SizedBox(width: AppSpacing.cardGap),
              Expanded(
                child: _StatTile(
                  label: '待处理',
                  value: '$pendingCount',
                  icon: Icons.markunread_outlined,
                  accent: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.l),
          AppTextField(
            controller: _searchController,
            hintText: '搜索消息内容或来源',
            prefixIcon: Icons.search_rounded,
            onChanged: (String value) =>
                setState(() => _query = value),
            suffix: _query.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close_rounded,
                        size: 18, color: palette.textHint),
                    onPressed: _resetFilter,
                    tooltip: '清空搜索',
                  ),
          ),
          const SizedBox(height: AppSpacing.m),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final InboxFilter filter in InboxFilter.values) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.s),
                    child: AppFilterChip(
                      label: filter.label,
                      selected: _filter == filter,
                      onTap: () => setState(() => _filter = filter),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: '消息列表',
            subtitle: '当前显示 ${visible.length} 条',
          ),
          const SizedBox(height: AppSpacing.m),
          if (visible.isEmpty)
            AppCard(
              child: EmptyState(
                compact: true,
                icon: Icons.search_off_rounded,
                title: '没有匹配的消息',
                message: '换个关键词，或清除筛选条件',
                actionLabel: '清除筛选',
                onAction: _resetFilter,
              ),
            )
          else
            Column(
              children: <Widget>[
                for (int i = 0; i < visible.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                  InboxMessageCard(
                    message: visible[i],
                    now: _now,
                    onTap: () => _openDetail(visible[i]),
                  ),
                ],
              ],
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

  Widget _importButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '手动导入消息',
      child: InkWell(
        onTap: () =>
            Navigator.of(context).pushNamed(AppRoutes.importMessage),
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(Icons.add_rounded,
              size: AppSpacing.icon, color: palette.brand),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    this.accent = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color color = accent ? palette.warning : palette.brand;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption(context),
            ),
          ),
          Text(
            value,
            style: AppTypography.numberSmall(context)
                .copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
