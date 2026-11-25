import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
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
import '../../../shared/models/arrangement.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import 'arrangement_presentation.dart';
import 'widgets/attachment_section.dart';

/// 安排详情（B4）。**三类共用这一个页面**。
///
/// ## 为什么不再走 `TaskDetailPage`
///
/// 那个页面吃 [Arrangement] 的旧投影 `TaskItem`，而 `TaskItem` 没有类型维度：
/// 一条考试安排进去后会显示成任务，标题写着「截止时间」——用户以为自己的
/// 考试被改成了作业。B3 验收时因此只能把「查看关联安排」限制在任务型上，
/// 考试与个人安排显示「请在日历中查看」。B4 把这条限制拆掉，三类统一进这里。
///
/// ## 它显示的字段
///
/// - 名称、类型、状态（待完成 / 已完成 / 已逾期或已过期）
/// - 时间（任务写「截止时间」，考试与个人安排写「时间」）
/// - 预计耗时、地点、备注（空着如实说「未设置」，不藏行）
/// - **来源**与**原文**：消息派生的安排与消息是同一条记录，所以这里直接
///   读同一份 `origin` / `originalText`，不是另建一条关联
/// - 来源与原文（如果有关联消息），没有来源就整块不出现
/// - 操作：标记完成 / 编辑 / 删除（可撤销）
/// - **只有任务**给「启动专注」：考试与个人安排不是「坐下来做两小时」的东西，
///   摆一个计时器按钮只会误导（B6 明确要求）
class ArrangementDetailPage extends StatefulWidget {
  const ArrangementDetailPage({super.key, this.args});

  final ArrangementDetailArgs? args;

  @override
  State<ArrangementDetailPage> createState() => _ArrangementDetailPageState();
}

class _ArrangementDetailPageState extends State<ArrangementDetailPage>
    with TodayAwareMixin<ArrangementDetailPage> {
  final ArrangementStore _store = ArrangementStore.instance;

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

  String? get _id => widget.args?.id;

  /// 只在它仍然有效时返回；被删掉的安排返回 null，页面给状态页，
  /// **不拿路由参数里的旧快照硬画**——那会让用户看到一个已经不存在的安排。
  Arrangement? get _arrangement {
    final String? id = _id;
    if (id == null) {
      return null;
    }
    final Arrangement? found = _store.byId(id);
    return (found != null && found.isActive) ? found : null;
  }

  Future<void> _delete(Arrangement arrangement) async {
    final bool? confirmed = await AppFeedback.confirmDelete(
      context,
      title: '安排',
      message: arrangement.hasMessage
          ? '「${arrangement.displayTitle}」和它对应的原消息会一起移入回收站，'
              '保留 30 天，期间可原样恢复。'
          : '「${arrangement.displayTitle}」会移入回收站，保留 30 天，'
              '期间可原样恢复。',
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final ({Arrangement snapshot, int index})? removed;
    try {
      removed = await _store.removeArrangementSnapshot(arrangement.id);
    } on LocalWriteException {
      // 没删掉就别关页面：用户还停在原处，能看清「没生效」并重试。
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    if (removed == null) {
      return;
    }
    final ({Arrangement snapshot, int index}) result = removed;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(arrangement.hasMessage
              ? '「${arrangement.displayTitle}」与原消息已一起移入回收站'
              : '「${arrangement.displayTitle}」已移入回收站'),
          duration: const Duration(seconds: 4),
          // 带 action 的 SnackBar 默认 persist = true，不写这行会一直挂着。
          persist: false,
          action: SnackBarAction(
            label: '撤销',
            onPressed: () => _undoDelete(messenger, result),
          ),
        ),
      );
  }

  /// 勾选 / 取消勾选。**落库成功才提示**。
  Future<void> _toggleCompletion(Arrangement arrangement) async {
    final bool wasCompleted = arrangement.isCompleted;
    try {
      final bool ok = await _store.toggle(arrangement.id);
      if (!mounted) {
        return;
      }
      if (!ok) {
        AppFeedback.message(context, '这条安排已经不在了');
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

  /// 撤销删除。写失败就在同一条提示条的位置说明「没生效」。
  Future<void> _undoDelete(
    ScaffoldMessengerState messenger,
    ({Arrangement snapshot, int index}) removed,
  ) async {
    try {
      await _store.restoreRemoved(removed.snapshot, index: removed.index);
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
        title: Text('安排详情', style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      body: SafeArea(child: _body(context)),
    );
  }

  Widget _body(BuildContext context) {
    final Arrangement? arrangement = _arrangement;
    if (arrangement == null) {
      return AppStateView(
        state: AppViewState.error,
        errorMessage: '这条安排已被删除，返回清单可以看到最新状态',
        onRetry: () => Navigator.of(context).pop(),
        child: const SizedBox.shrink(),
      );
    }
    return _content(context, arrangement);
  }

  Widget _content(BuildContext context, Arrangement arrangement) {
    final AppPalette palette = context.palette;
    final ArrangementStatus status = arrangementStatusOf(arrangement, now);
    final ArrangementType? type = arrangement.arrangementType;
    final String? duration = arrangementDurationLabel(arrangement.durationMinutes);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  arrangement.displayTitle,
                  style: AppTypography.sectionTitle(context).copyWith(
                    fontSize: 19,
                    decoration: status == ArrangementStatus.completed
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                  ),
                ),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    // 类型缺失（数据异常）时不补「个人安排」：宁可少一个标签，
                    // 也不能凭空替用户定义一个类型。
                    if (type != null)
                      StatusTag(
                        label: type.label,
                        tone: arrangementTypeTone(type),
                      ),
                    StatusTag(
                      label: arrangementStatusLabel(arrangement, status),
                      tone: arrangementStatusTone(status),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.l),
                _infoRow(
                  context,
                  arrangement.dueAt != null
                      ? Icons.schedule_rounded
                      : Icons.event_busy_outlined,
                  arrangementTimeFieldLabel(type),
                  // 字段名已经写着「截止时间」，值不再重复「截止」。
                  arrangementTimeLabel(arrangement, now, withPrefix: false),
                ),
                _infoRow(
                  context,
                  Icons.timelapse_rounded,
                  '预计耗时',
                  duration ?? '未设置预计耗时',
                ),
                // 地点只对考试 / 个人安排常见，但字段是通用的：
                // 填了就显示，没填就不出现——不摆一整行「未填写」。
                if (arrangement.location.trim().isNotEmpty)
                  _infoRow(
                    context,
                    Icons.place_outlined,
                    '地点',
                    arrangement.location.trim(),
                  ),
                _infoRow(
                  context,
                  Icons.notes_rounded,
                  '备注',
                  arrangement.note.trim().isEmpty ? '暂无备注' : arrangement.note,
                ),
              ],
            ),
          ),

          // 图片附件（P4b）：三类共用，按安排 ID 关联，
          // 所以从清单 / 概览 / 日历进来看到的是同一组图。
          const SizedBox(height: AppSpacing.sectionGap),
          AttachmentSection(arrangementId: arrangement.id),

          // 来源：手动创建的安排整块不出现（不写「来源未知」）。
          if (arrangement.origin != null) ...<Widget>[
            const SizedBox(height: AppSpacing.sectionGap),
            const SectionHeader(
              title: '来源信息',
              subtitle: '与消息页显示同一份来源，没有来源就不显示这一块',
            ),
            const SizedBox(height: AppSpacing.m),
            AppCard(child: MessageOriginBlock(origin: arrangement.origin!)),
          ],

          // 原文：消息派生的安排才有。摘要不在这里重复。
          if (arrangement.originalText.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.sectionGap),
            const SectionHeader(
              title: '原消息',
              subtitle: '这条安排是从下面这条消息转来的，原文不做删改',
            ),
            const SizedBox(height: AppSpacing.m),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SelectableText(
                    arrangement.originalText.trim(),
                    style: AppTypography.body(context),
                  ),
                  if (arrangement.receivedAt != null) ...<Widget>[
                    const SizedBox(height: AppSpacing.m),
                    Text(
                      '接收时间：'
                      '${AppDateUtils.fullDayLabel(arrangement.receivedAt!)} '
                      '${AppDateUtils.timeLabel(arrangement.receivedAt!)}',
                      style: AppTypography.caption(context)
                          .copyWith(color: palette.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
          ],

          const SizedBox(height: AppSpacing.sectionGap),
          const SectionHeader(
            title: '操作',
            subtitle: '三类安排共用同一套操作，改动会同步到清单和日历',
          ),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: _store.isWriting(arrangement.id)
                ? '正在保存…'
                : (arrangement.isCompleted ? '标记为未完成' : '标记为已完成'),
            icon: arrangement.isCompleted
                ? Icons.undo_rounded
                : Icons.check_circle_outline_rounded,
            // 提交中禁点：重复点会把同一状态来回翻两次。
            onPressed: _store.isWriting(arrangement.id)
                ? null
                : () => _toggleCompletion(arrangement),
          ),
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '编辑安排',
            icon: Icons.edit_outlined,
            // 与「添加」共用同一个面板：三类、截止语义、耗时口径全一致。
            onPressed: () => openEditArrangement(context, arrangement),
          ),
          // 启动专注只给任务：考试要到场答题、个人安排是占住一段时间，
          // 给它们摆一个「专注计时」按钮，用户会以为点下去会发生什么。
          if (type == ArrangementType.task) ...<Widget>[
            const SizedBox(height: AppSpacing.m),
            SecondaryButton(
              label: '启动专注',
              icon: Icons.timer_outlined,
              onPressed: () => AppFeedback.comingSoon(
                context,
                feature: '专注计时',
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.m),
          SecondaryButton(
            label: '删除安排',
            icon: Icons.delete_outline_rounded,
            dangerous: true,
            onPressed: () => _delete(arrangement),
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
