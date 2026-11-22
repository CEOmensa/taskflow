import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_state_view.dart';
import '../../../design_system/components/message_origin_view.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/task_item.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../data/demo_task_store.dart';

/// 任务详情页。
///
/// 与列表页共用 [DemoTaskStore]：
/// - 页面上的任务来自数据源最新快照，不是路由参数里的旧副本；
/// - 「删除任务」是**真的删除**，和左滑一致，并且同样可以撤销；
/// - 截止时间随 [TodayAwareMixin] 每分钟刷新，不会停在打开那一刻。
class TaskDetailPage extends StatefulWidget {
  const TaskDetailPage({super.key, required this.args});

  final TaskDetailArgs? args;

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage>
    with TodayAwareMixin<TaskDetailPage> {
  final DemoTaskStore _store = DemoTaskStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 最新任务：优先取数据源里的当前版本，取不到退回路由参数里的快照。
  TaskItem? get _task {
    final TaskDetailArgs? args = widget.args;
    if (args == null) {
      return null;
    }
    return _store.byId(args.task.id) ?? args.task;
  }

  /// 是否已被删除（列表里已经找不到这条）。
  bool get _isDeleted {
    final TaskDetailArgs? args = widget.args;
    return args != null && _store.byId(args.task.id) == null;
  }

  /// 删除：与列表左滑走同一条路径，主键相同、撤销方式相同。
  Future<void> _delete(TaskItem task) async {
    final bool? confirmed = await AppFeedback.confirmDelete(
      context,
      title: '任务',
      message: '「${task.title}」将从列表移除，可在提示条上撤销。',
    );
    if (confirmed != true || !mounted) {
      return;
    }
    // SnackBar 由 MaterialApp 级的 ScaffoldMessenger 接管，
    // 先拿到引用再 pop，回到列表页后提示条仍在。
    final int index;
    try {
      index = await DemoTaskStore.instance.removeById(task.id);
    } on LocalWriteException {
      // 没删掉就不关页面：留在原处说明「没生效」，用户可以直接重试。
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    // SnackBar 由 MaterialApp 级的 ScaffoldMessenger 接管，
    // 先拿到引用再 pop，回到列表页后提示条仍在。
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    if (index < 0) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已删除「${task.title}」'),
          duration: const Duration(seconds: 4),
          persist: false,
          action: SnackBarAction(
            label: '撤销',
            // 撤销同样要落库；失败就说没生效，不假装救回来了。
            onPressed: () => _undoDelete(messenger, index, task),
          ),
        ),
      );
  }

  /// 勾选 / 取消勾选。**落库成功才提示**。
  Future<void> _toggleCompletion(TaskItem task) async {
    final bool wasCompleted = task.isCompleted;
    try {
      final bool ok = await _store.toggle(task.id);
      if (!mounted) {
        return;
      }
      if (!ok) {
        AppFeedback.message(context, '这条任务已经不在了');
        return;
      }
      AppFeedback.message(
        context,
        wasCompleted ? '已恢复为待完成' : '已标记完成',
      );
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
    }
  }

  /// 撤销删除：写失败时在提示条位置说明「没生效」。
  Future<void> _undoDelete(
    ScaffoldMessengerState messenger,
    int index,
    TaskItem task,
  ) async {
    try {
      await DemoTaskStore.instance.restore(index, task);
    } on LocalWriteException {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text(AppStrings.writeFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text('任务详情', style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      body: SafeArea(
        child: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final TaskItem? task = _task;
    if (task == null || _isDeleted) {
      return AppStateView(
        state: AppViewState.error,
        errorMessage: _isDeleted
            ? '这条任务已被删除，返回列表可以看到最新状态'
            : '未找到该任务的数据，请返回列表重新选择',
        onRetry: () => Navigator.of(context).pop(),
        child: const SizedBox.shrink(),
      );
    }
    return _content(context, task);
  }

  Widget _content(BuildContext context, TaskItem task) {
    final TaskStatus status = task.status(now);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        task.title,
                        style: AppTypography.sectionTitle(context).copyWith(
                          fontSize: 19,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    StatusTag(
                      label: status == TaskStatus.overdue
                          ? '已逾期'
                          : status == TaskStatus.completed
                              ? '已完成'
                              : '待完成',
                      tone: status == TaskStatus.overdue
                          ? StatusTone.danger
                          : status == TaskStatus.completed
                              ? StatusTone.success
                              : StatusTone.info,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.l),
                _infoRow(
                  context,
                  task.hasDue
                      ? Icons.schedule_rounded
                      : Icons.event_busy_outlined,
                  '截止时间',
                  task.dueLabelAt(now),
                ),
                // 没设耗时时**如实写「未设置」**，不要整行藏掉。
                //
                // 藏掉会让「没设」和「这个字段不存在」看起来一样，也跟紧邻的
                // 备注行（空着写「暂无备注」）自相矛盾。V2.5 把耗时改成可自定义
                // 之后，不填是完全合法的状态，详情页应当把它作为一个状态说出来，
                // 而不是沉默——但绝不许拿 60 分钟之类的默认值顶上。
                _infoRow(
                  context,
                  Icons.timelapse_rounded,
                  '预计耗时',
                  task.durationLabel ?? '未设置预计耗时',
                ),
                _infoRow(
                  context,
                  Icons.notes_rounded,
                  '备注',
                  task.note.isEmpty ? '暂无备注' : task.note,
                ),
              ],
            ),
          ),
          // 由消息转化来的任务才显示来源卡片；手动创建的任务（origin 为 null）
          // 这一块**整块不出现**——不虚构来源，也不摆一行「来源未知」让人以为
          // 数据丢了。来源未知的老消息转成的任务仍然显示（四个字段写「未知」）。
          if (task.hasOrigin) ...<Widget>[
            const SizedBox(height: AppSpacing.sectionGap),
            const SectionHeader(
              title: '来源信息',
              subtitle: '由收集箱消息生成，与消息栏显示同一份来源',
            ),
            const SizedBox(height: AppSpacing.m),
            AppCard(child: MessageOriginBlock(origin: task.origin!)),
          ],
          const SizedBox(height: AppSpacing.sectionGap),
          const SectionHeader(title: '操作', subtitle: '与任务列表共用同一份演示数据'),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: task.isCompleted ? '标记为未完成' : '标记为已完成',
            icon: task.isCompleted
                ? Icons.undo_rounded
                : Icons.check_circle_outline_rounded,
            onPressed: () => _toggleCompletion(task),
          ),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '编辑任务',
            icon: Icons.edit_outlined,
            // 与「添加任务」共用同一个面板：字段、截止语义、逾期口径全一致。
            // 保存后本页靠 store 的监听自动刷新，不需要手动 setState。
            onPressed: () => openEditTask(context, task),
          ),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '删除任务',
            icon: Icons.delete_outline_rounded,
            dangerous: true,
            onPressed: () => _delete(task),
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

  Widget _infoRow(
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
}
