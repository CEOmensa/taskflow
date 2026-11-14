import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';

/// 首页快捷操作 2×2 入口，每个入口都有明确行为。
class QuickActions extends StatelessWidget {
  const QuickActions({
    super.key,
    required this.onNewTask,
    required this.onImport,
    required this.onCalendar,
    required this.onAssistant,
  });

  final VoidCallback onNewTask;
  final VoidCallback onImport;
  final VoidCallback onCalendar;
  final VoidCallback onAssistant;

  @override
  Widget build(BuildContext context) {
    final List<_Action> actions = <_Action>[
      _Action(
        icon: Icons.add_task_rounded,
        label: '新建任务',
        hint: '打开表单',
        onTap: onNewTask,
      ),
      _Action(
        icon: Icons.input_rounded,
        label: '导入消息',
        hint: '收集箱',
        onTap: onImport,
      ),
      _Action(
        icon: Icons.calendar_month_outlined,
        label: '打开日历',
        hint: '查看安排',
        onTap: onCalendar,
      ),
      _Action(
        icon: Icons.auto_awesome_outlined,
        label: 'AI 助手',
        hint: '后续开放',
        onTap: onAssistant,
      ),
    ];
    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _tile(context, actions[0])),
            const SizedBox(width: AppSpacing.cardGap),
            Expanded(child: _tile(context, actions[1])),
          ],
        ),
        const SizedBox(height: AppSpacing.cardGap),
        Row(
          children: <Widget>[
            Expanded(child: _tile(context, actions[2])),
            const SizedBox(width: AppSpacing.cardGap),
            Expanded(child: _tile(context, actions[3])),
          ],
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, _Action action) {
    final AppPalette palette = context.palette;
    return AppCard(
      onTap: action.onTap,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.l,
        vertical: AppSpacing.l,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(AppSpacing.s),
            ),
            child: Icon(action.icon, size: 18, color: palette.brand),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context)
                      .copyWith(fontSize: 13.5),
                ),
                const SizedBox(height: 2),
                Text(
                  action.hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.overline(context).copyWith(
                    fontSize: 10.5,
                    letterSpacing: 0,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Action {
  const _Action({
    required this.icon,
    required this.label,
    required this.hint,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String hint;
  final VoidCallback onTap;
}
