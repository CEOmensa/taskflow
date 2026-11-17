import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/spacing.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/data/demo_calendar_store.dart';
import '../../tasks/data/demo_task_store.dart';
import 'quick_add_sheet.dart';

/// 全局快速添加按钮（策划案 3.2 / 第七章）。
///
/// 工作台与日历共用同一个：同一个动作在两个页面长得不一样，用户会以为是
/// 两件不同的事。按钮自己负责「开面板 → 落库 → 给撤销」，
/// 页面只需要把它摆到右下角。
class QuickAddFab extends StatelessWidget {
  const QuickAddFab({super.key, this.bottom = AppSpacing.xl});

  /// 距底部的距离。页面里有额外底部元素（例如日历的说明）时可以调大。
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Semantics(
        button: true,
        label: '快速添加任务',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => _open(context),
            customBorder: const CircleBorder(),
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: palette.brandFill,
                shape: BoxShape.circle,
                // 深色主题禁用阴影（靠色阶区分层级），浅色才给一点浮起来的重量。
                boxShadow: dark
                    ? null
                    : <BoxShadow>[
                        BoxShadow(
                          color: palette.brand.withValues(alpha: 0.30),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
              ),
              child: Icon(Icons.add_rounded, size: 28, color: palette.onBrand),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context) async {
    await openQuickAdd(context);
  }
}

/// 打开快速添加面板，并把结果写进**对应的**演示数据源。
///
/// 抽成顶层函数是因为入口不止一个：右下角 FAB、概览页的「快捷操作」宫格
/// 都要开同一个面板。各写一份必然长歪，最后变成两个面板行为不一致。
///
/// 三类结果的归宿不同，这是有意的：
/// - **任务** → [DemoTaskStore]（进任务页、进概览进度环、也进日历）；
/// - **考试 / 个人安排** → [DemoCalendarStore]（只进日历，**不进任务页**）。
///
/// 考试不是待办：到了那天你要去考场，不需要「勾完成」。个人安排同理。
/// 把它们塞进任务列表会让「待办」这个词失去意义。
Future<bool> openQuickAdd(
  BuildContext context, {
  QuickAddKind kind = QuickAddKind.task,
  String initialTitle = '',
  String sheetTitle = '快速添加',
  bool showKindSelector = true,
}) async {
  final QuickAddResult? result = await QuickAddSheet.show(
    context,
    initialKind: kind,
    initialTitle: initialTitle,
    title: sheetTitle,
    showKindSelector: showKindSelector,
  );
  if (result == null || !context.mounted) {
    return false;
  }

  final String id = 'quick-${AppClock.now().microsecondsSinceEpoch}';

  switch (result.kind) {
    case QuickAddKind.task:
      _addTask(id, result);
    case QuickAddKind.exam:
    case QuickAddKind.personal:
      _addCalendarEvent(id, result);
  }

  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return true;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        result.kind == QuickAddKind.task
            ? '已添加任务「${result.title}」· 退出后不保存'
            : '已加入日历「${result.title}」（${result.kind.label}）',
      ),
      duration: const Duration(seconds: 4),
      // 带 action 的 SnackBar 默认 persist = true，不写这行会一直挂着。
      persist: false,
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (result.kind == QuickAddKind.task) {
            DemoTaskStore.instance.removeById(id);
          } else {
            DemoCalendarStore.instance.removeOwnById('quick-$id');
          }
        },
      ),
    ),
  );
  return true;
}

void _addTask(String id, QuickAddResult result) {
  DemoTaskStore.instance.add(
    TaskItem(
      id: id,
      title: result.title,
      dueAt: result.dueAt,
      dueHasTime: result.dueHasTime,
      priority: result.priority,
      category: result.category,
      // 预计耗时现在是真字段：日历的时间块高度就用它，不再只写进备注。
      durationMinutes: result.durationMinutes,
      // 备注写用户自己填的那句；他没填就留空，不塞「快速添加 · 演示数据」
      // 这种系统文案——详情页的「备注」应该只装用户写的东西。
      note: result.note,
    ),
  );
}

/// 考试 / 个人安排：写进日历。
///
/// 只到日的（没选具体时刻）标成「全天」；选了时刻的按 [durationMinutes] 画块。
void _addCalendarEvent(String id, QuickAddResult result) {
  final DateTime day = result.dueAt ?? AppClock.now();
  final bool hasTime = result.dueAt != null && result.dueHasTime;
  final int startMinutes = day.hour * 60 + day.minute;

  DemoCalendarStore.instance.addEvent(
    CalendarEvent(
      id: 'quick-$id',
      title: result.title,
      date: DateTime(day.year, day.month, day.day),
      startLabel: hasTime ? ClockLabel.of(startMinutes) : '全天',
      endLabel: hasTime
          ? ClockLabel.of(startMinutes + result.durationMinutes)
          : '',
      type: result.kind == QuickAddKind.exam
          ? EventType.exam
          : EventType.personal,
      note: result.note,
    ),
  );
}

/// 页面里给 FAB 留出的底部空白，避免列表最后一条被按钮压住。
class QuickAddFabSpacer extends StatelessWidget {
  const QuickAddFabSpacer({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(height: 96);
}
