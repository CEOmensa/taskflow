import 'package:flutter/material.dart';

import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/state_views.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../tasks/presentation/widgets/arrangement_card.dart';

/// 点击月视图某一天后弹出的**当日详情半屏面板**。
///
/// 策划案 5.2 要求「点击日期打开当日详情」，而 V2.0 初版只是把下方列表换个
/// 日期——用户点完不知道发生了什么，尤其在事件多的时候得往下滚才能看到结果。
///
/// 面板里按**类型分组**（考试 / 任务 / 个人安排），因为用户点开某天
/// 想知道的往往是「这天有没有考试」，而不是「一共几件事」。
///
/// B6 起面板吃 [Arrangement] 而不是日历事件：卡片、详情、清单是同一张卡，
/// 点进去是同一个详情页。传给面板的列表是**正式安排**——AI 建议不进
/// 当日面板（它还没被认下，混进「这天有几件事」会让统计撒谎）。
class DayDetailSheet extends StatelessWidget {
  const DayDetailSheet({
    super.key,
    required this.day,
    required this.arrangements,
    required this.onTapArrangement,
    required this.now,
    this.onAdd,
    this.today,
  });

  final DateTime day;
  final List<Arrangement> arrangements;
  final ValueChanged<Arrangement> onTapArrangement;

  /// 「现在」，卡片据此判断逾期 / 已完成。
  final DateTime now;

  final VoidCallback? onAdd;

  /// 「今天」的参照时间，用于给日期加「今天 / 明天」标签。
  final DateTime? today;

  /// 打开面板。返回值无意义，交互全在面板内完成。
  static Future<void> show(
    BuildContext context, {
    required DateTime day,
    required List<Arrangement> arrangements,
    required ValueChanged<Arrangement> onTapArrangement,
    required DateTime now,
    VoidCallback? onAdd,
    DateTime? today,
  }) {
    return AppBottomSheet.show<void>(
      context,
      title: '${day.month}月${day.day}日',
      subtitle: _subtitleOf(day, today),
      child: DayDetailSheet(
        day: day,
        arrangements: arrangements,
        onTapArrangement: onTapArrangement,
        now: now,
        onAdd: onAdd,
        today: today,
      ),
    );
  }

  static String _subtitleOf(DateTime day, DateTime? today) {
    final String weekday = '周${AppDateUtils.weekdayLabels[day.weekday - 1]}';
    if (today == null) {
      return weekday;
    }
    final int diff = AppDateUtils.daysUntil(day, today);
    final String relative = switch (diff) {
      0 => '今天',
      1 => '明天',
      -1 => '昨天',
      _ => '',
    };
    return relative.isEmpty ? weekday : '$weekday · $relative';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    if (arrangements.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          EmptyState(
            compact: true,
            icon: Icons.event_available_outlined,
            title: '这一天还没有安排',
            message: '可以用右下角的「+」加一条，任务、考试、个人安排都能记。',
          ),
          if (onAdd != null) ...<Widget>[
            const SizedBox(height: AppSpacing.m),
            TextButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('给这天加一条'),
            ),
          ],
        ],
      );
    }

    // 按类型分组，固定顺序：考试 → 任务 → 个人安排。
    // 顺序固定是有意的：每天打开都按同一个次序，用户才能形成扫读习惯。
    const List<ArrangementType> ordered = <ArrangementType>[
      ArrangementType.exam,
      ArrangementType.task,
      ArrangementType.personal,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final ArrangementType type in ordered)
          ..._group(context, palette, type),
        const SizedBox(height: AppSpacing.s),
        Row(
          children: <Widget>[
            Icon(Icons.info_outline_rounded, size: 14, color: palette.textHint),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Text(
                '共 ${arrangements.length} 项 · 演示数据，改动会同步到清单与日历',
                style: AppTypography.caption(context)
                    .copyWith(color: palette.textHint),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _group(
    BuildContext context,
    AppPalette palette,
    ArrangementType type,
  ) {
    final List<Arrangement> group = arrangements
        .where((Arrangement a) => a.arrangementType == type)
        .toList();
    if (group.isEmpty) {
      return const <Widget>[];
    }
    return <Widget>[
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
        child: Row(
          children: <Widget>[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: _colorOf(type, palette),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              '${type.label}（${group.length}）',
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
          ],
        ),
      ),
      for (final Arrangement a in group) ...<Widget>[
        // 复用安排的统一卡片：面板里和页面列表里长得一样，
        // 用户不需要认两套卡片；点进去也是同一个详情页。
        ArrangementCard(
          arrangement: a,
          now: now,
          onTap: () => onTapArrangement(a),
          // 这一天面板里的卡片全是同一天，左侧日期块是本行的噪音。
          showDateBlock: false,
        ),
        const SizedBox(height: AppSpacing.s),
      ],
      const SizedBox(height: AppSpacing.xs),
    ];
  }

  /// 分组圆点取色：与月视图、时间块、卡片标签同一份来源。
  Color _colorOf(ArrangementType type, AppPalette palette) {
    switch (type) {
      case ArrangementType.exam:
        return palette.examInk;
      case ArrangementType.task:
        return palette.brandInk;
      case ArrangementType.personal:
        return palette.personalInk;
    }
  }
}
