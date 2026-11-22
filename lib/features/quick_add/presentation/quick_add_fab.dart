import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/spacing.dart';
import '../../../core/constants/app_strings.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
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
        // 不写「快速添加任务」：这个面板能建三类，写死「任务」会让读屏用户
        // 以为只能记待办（清单三类的说法见 ArrangementType）。
        label: '快速添加安排',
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
/// 三类结果的写入暂时各走各的适配器（两个适配器都在写中央 Store）：
/// - **任务** → [DemoTaskStore]（B1 留下的任务投影）；
/// - **考试 / 个人安排** → 中央 Store 的 `createArrangement`（三类同一条路）。
///
/// ⚠️ **V2.7 B4 起三类都会出现在清单里。** 清单页直接读中央
/// `ArrangementStore` 的 active 安排，不再只认任务型——所以这段注释以前
/// 写的「考试不进任务页」已经作废。考试进清单，只是它**不催你交东西**，
/// 勾完成表示「考过了」。
///
/// 把两个适配器合并成一次 `createArrangement` 排到 B5 之后统一做：
/// B4 已经动了清单页与详情页，再顺手改写入路径会把这次改动摊得太开。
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
            ? '已添加任务「${result.title}」· 已保存到本机'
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

/// 打开「编辑任务」面板，把结果写回 [DemoTaskStore]。
///
/// **为什么编辑也走这个面板**：截止时间的「只到日」语义、逾期判定口径、
/// 分类枚举、耗时档位全在 [QuickAddSheet] 这一套代码里。另写一个编辑页，
/// 短则一个版本、长则两个版本，两边一定会在某个判断上分叉（例如编辑页
/// 忘了处理 `dueHasTime`，改完日期任务立刻变红）。
///
/// 返回 `true` 表示确实保存了。调用方不需要自己再刷新界面——
/// [DemoTaskStore] 是 [ChangeNotifier]，列表页与详情页都订阅了它。
Future<bool> openEditTask(BuildContext context, TaskItem task) async {
  // 回数据源取最新值：调用方手里的可能是详情页打开那一刻的副本。
  final TaskItem current = DemoTaskStore.instance.byId(task.id) ?? task;

  final QuickAddResult? result = await QuickAddSheet.show(
    context,
    title: '编辑任务',
    showKindSelector: false,
    editingTask: current,
  );
  if (result == null || !context.mounted) {
    return false;
  }

  // 显式构造而不是 copyWith：编辑到底改了哪些字段，在这里一眼能看全。
  // - `isCompleted` / `origin` 不在表单里，原样带过去（改标题不能把
  //   完成状态或消息来源弄丢）；
  // - `startAt` 置空：面板没有「开始时间」字段，留着旧值会让日历时间块
  //   停在旧日期上。清空后日历按「截止 − 预计耗时」重新派生。
  // - `dueAt == null` 表示用户点了「清空」，必须真的清空；
  //   `copyWith` 无法表达置空，这也是这里不走 copyWith 的原因之一。
  final TaskItem updated = TaskItem(
    id: current.id,
    title: result.title,
    dueAt: result.dueAt,
    dueHasTime: result.dueAt == null ? true : result.dueHasTime,
    // 优先级不在表单里（V2.5 已从界面移除），必须原样带回：
    // 不传就会落到 TaskItem 的默认值 medium，等于「编辑一次标题就把
    // 旧数据的优先级改掉」——界面看不见，但数据不该被悄悄改。
    priority: current.priority,
    category: result.category,
    isCompleted: current.isCompleted,
    note: result.note,
    durationMinutes: result.durationMinutes,
    startAt: null,
    origin: current.origin,
  );

  final bool savedTask;
  try {
    savedTask = await DemoTaskStore.instance.update(updated);
  } on LocalWriteException {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(AppStrings.writeFailed),
            duration: Duration(seconds: 4),
          ),
        );
    }
    return false;
  }
  if (!savedTask) {
    // 面板停留期间这条任务被别处删掉了：不静默失败，也不假装保存成功。
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('这条任务已经不在列表里了，改动没有保存')),
        );
    }
    return false;
  }

  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return true;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text('已保存「${updated.title}」到本机'),
      duration: const Duration(seconds: 4),
      persist: false,
      action: SnackBarAction(
        label: '撤销',
        // 撤销就是把整条旧任务放回去：比逐字段回滚更不容易漏。
        onPressed: () => DemoTaskStore.instance.update(current),
      ),
    ),
  );
  return true;
}

/// 打开「编辑安排」面板，把结果写回中央 [ArrangementStore]（B4，三类通用）。
///
/// 与 [openEditTask] 的分工：
/// - [openEditTask] 是任务详情页（`TaskDetailPage`）的旧入口，仍然吃 `TaskItem`；
/// - 这个入口直接吃 [Arrangement]，**允许改类型**——清单里三类平权之后，
///   把一场考试改成个人安排是正常操作，不该逼用户「删掉重建」。
///
/// 返回 `true` 表示确实保存了。清单页与详情页都订阅了中央 Store，不用手动刷新。
Future<bool> openEditArrangement(
  BuildContext context,
  Arrangement arrangement,
) async {
  // 回数据源取最新值：调用方手里的可能是页面打开那一刻的副本。
  final Arrangement? current = ArrangementStore.instance.byId(arrangement.id);
  if (current == null || !current.isActive) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('这条安排已经不在清单里了，改动没有保存')),
        );
    }
    return false;
  }

  final QuickAddResult? result = await QuickAddSheet.show(
    context,
    title: '编辑安排',
    editingArrangement: current,
  );
  if (result == null || !context.mounted) {
    return false;
  }

  final bool saved;
  try {
    saved = await ArrangementStore.instance.updateArrangement(
      current.id,
      type: _typeOf(result.kind),
      title: result.title,
      dueAt: result.dueAt,
      dueHasTime: result.dueAt == null ? true : result.dueHasTime,
      durationMinutes: result.durationMinutes,
      note: result.note,
    );
  } on LocalWriteException {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(AppStrings.writeFailed),
            duration: Duration(seconds: 4),
          ),
        );
    }
    return false;
  }
  if (!saved) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('这条安排已经不在清单里了，改动没有保存')),
        );
    }
    return false;
  }

  // 旧值是撤销的依据：类型也算在内，否则「把考试改成任务」撤销不回来。
  final ArrangementType previousType =
      current.arrangementType ?? _typeOf(result.kind);

  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return true;
  }
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text('已保存「${result.title}」到本机'),
      duration: const Duration(seconds: 4),
      // 带 action 的 SnackBar 默认 persist = true，不写这行会一直挂着。
      persist: false,
      action: SnackBarAction(
        label: '撤销',
        onPressed: () => ArrangementStore.instance.updateArrangement(
          current.id,
          type: previousType,
          title: current.arrangementTitle ?? '',
          dueAt: current.dueAt,
          dueHasTime: current.dueHasTime,
          durationMinutes: current.durationMinutes,
          note: current.note,
        ),
      ),
    ),
  );
  return true;
}

ArrangementType _typeOf(QuickAddKind kind) {
  switch (kind) {
    case QuickAddKind.task:
      return ArrangementType.task;
    case QuickAddKind.exam:
      return ArrangementType.exam;
    case QuickAddKind.personal:
      return ArrangementType.personal;
  }
}

void _addTask(String id, QuickAddResult result) {
  DemoTaskStore.instance.add(
    TaskItem(
      id: id,
      title: result.title,
      dueAt: result.dueAt,
      dueHasTime: result.dueHasTime,
      category: result.category,
      // 预计耗时现在是真字段：日历的时间块高度就用它，不再只写进备注。
      durationMinutes: result.durationMinutes,
      // 备注写用户自己填的那句；他没填就留空，不塞「快速添加 · 演示数据」
      // 这种系统文案——详情页的「备注」应该只装用户写的东西。
      note: result.note,
    ),
  );
}

/// 考试 / 个人安排：直接写进中央 Store（B6 起不再经过日历事件）。
///
/// 只到日的（没选具体时刻）标成 `dueHasTime = false`，投影出来就是「全天」；
/// 选了时刻的带 [QuickAddResult.durationMinutes]，日历按真实跨度画块。
///
/// 为什么不再造一个 `CalendarEvent` 再转存：中间那一层会把「几点开始」
/// 拆成字符串再拼回来，拼错一个分号块就整体平移。三类走同一条写入路径，
/// 谁也不会漏掉某个字段。
void _addCalendarEvent(String id, QuickAddResult result) {
  final DateTime day = result.dueAt ?? AppClock.now();
  final bool hasTime = result.dueAt != null && result.dueHasTime;

  ArrangementStore.instance.createArrangement(
    id: 'quick-$id',
    type: result.kind == QuickAddKind.exam
        ? ArrangementType.exam
        : ArrangementType.personal,
    title: result.title,
    dueAt: hasTime ? day : DateTime(day.year, day.month, day.day),
    dueHasTime: hasTime,
    durationMinutes: hasTime ? (result.durationMinutes ?? 60) : null,
    note: result.note,
  );
}

/// 页面里给 FAB 留出的底部空白，避免列表最后一条被按钮压住。
class QuickAddFabSpacer extends StatelessWidget {
  const QuickAddFabSpacer({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(height: 96);
}
