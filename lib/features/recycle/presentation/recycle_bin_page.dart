import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/message_origin_view.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/message_origin.dart';
import '../../../shared/models/task_item.dart';
import '../../quick_add/presentation/quick_add_sheet.dart';
import 'widgets/recycle_card.dart';

/// 回收站（V2.7 B2，V2.11 扩成两类来源）。
///
/// 口径按来源分，界面必须说清是哪一类：
/// 1. **清单删除**（[RecycleSource.checklist]）：三类安排都能进，有消息来源的
///    与安排是同一条关联记录；恢复原样回清单，永久删除两者一起没。
/// 2. **消息页删除**（[RecycleSource.message]）：若还挂着有效安排，永久删除
///    只删消息这一半、安排继续留在清单（用户 B2 第 10 条）。
/// 3. **历史记录**（[RecycleSource.legacy]）：来源无从判断，**不自动清理**，
///    只能由用户在这里手动恢复 / 永久删除。
///
/// **项目三补验：新删除统一 7 天；旧清单项沿用原 30 天；来源不明不自动清理。**
/// 数字只从 `Arrangement.recycleRetentionDays` / `recycleRetentionPolicy` 来，
/// 这里不另存一份。
/// 每个最终去路都在二次确认里写明后果，不给「看起来删了一条、其实还剩一半」。
///
/// 清理在两个时机跑：应用启动（`main.dart`）和进入本页（[initState] 之后）。
/// 应用可能开着好几天，只在启动时清一次会留下「明明超过 7 天却还在」的记录。
class RecycleBinPage extends StatefulWidget {
  const RecycleBinPage({super.key});

  @override
  State<RecycleBinPage> createState() => _RecycleBinPageState();
}

/// 详情面板只能 pop 一个动作，不能自己再叠一层弹窗——两层路由同时在场的
/// 时候，系统返回键会先关掉错的那一层（同 `inbox_page` 的处理方式）。
enum _DetailAction { restore, purge }

class _RecycleBinPageState extends State<RecycleBinPage> {
  final ArrangementStore _store = ArrangementStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onChanged);
    // 进页面清一次。放在首帧之后：initState 里不能碰 ScaffoldMessenger，
    // 而清理结果要用提示条告诉用户「刚才有几条被自动删掉了」。
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_purgeExpired()));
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

  /// 进入页面时的过期清理。返回清理条数用于提示。
  ///
  /// 每条清理都是一次独立事务，写失败只影响那一条；整体失败就静默记日志
  /// （这不是用户主动发起的操作，不该弹「保存失败」打断他）。
  Future<void> _purgeExpired() async {
    final int removed;
    try {
      removed = await _store.purgeExpired(now: AppClock.now());
    } on LocalWriteException {
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {});
    if (removed > 0) {
      AppFeedback.message(context, '已自动清理 $removed 条超过保留期的记录');
    }
  }

  /// 打开一条回收站记录的详情。
  ///
  /// 卡片上不放大段正文，完整原文只在这里出现——和消息详情同一套做法。
  /// 按钮不变（恢复 / 永久删除），但说明必须按来源写：用户得知道点下去
  /// 会动到安排、消息还是两者。
  Future<void> _openDetail(Arrangement item) async {
    final AppPalette palette = context.palette;
    final DateTime now = AppClock.now();
    final bool fromChecklist = item.recycleSource == RecycleSource.checklist;
    final bool linked = fromChecklist && item.hasMessage;
    final bool legacy = item.recycleSource == RecycleSource.legacy ||
        item.recycleSource == null;
    final _DetailAction? action = await AppBottomSheet.show<_DetailAction>(
      context,
      title: item.displayTitle,
      subtitle: item.hasMessage
          ? (item.origin?.compactLabel ?? '来源未知')
          : '手动创建 · 无消息来源',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (item.hasMessage) ...<Widget>[
            Text(
              '原消息',
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
            const SizedBox(height: AppSpacing.s),
            if (item.originalText.trim().isNotEmpty)
              SelectableText(
                item.originalText.trim(),
                style: AppTypography.body(context),
              )
            else
              Text(
                '暂无原文',
                style: AppTypography.body(context)
                    .copyWith(color: palette.textHint),
              ),
            const SizedBox(height: AppSpacing.l),
            Text(
              '来源信息',
              style: AppTypography.overline(context).copyWith(letterSpacing: 0),
            ),
            const SizedBox(height: AppSpacing.s),
            MessageOriginBlock(origin: item.origin ?? MessageOrigin.unknown),
            const SizedBox(height: AppSpacing.l),
          ],
          _InfoLine(
            icon: Icons.schedule_rounded,
            text: item.deletedAt == null
                ? '删除时间未知'
                : '删除于 ${AppDateUtils.relativeLabel(item.deletedAt!, now)}'
                    '${legacy ? '（历史记录，不自动删除）' : '（还剩 ${item.remainingDays(now)} 天自动删除）'}',
          ),
          const SizedBox(height: AppSpacing.s),
          _InfoLine(
            icon: linked
                ? Icons.link_rounded
                : (fromChecklist ? Icons.edit_calendar_rounded : Icons.info_outline_rounded),
            text: linked
                ? '关联记录：安排与原消息一起恢复、一起永久删除，不会只处理一半'
                : fromChecklist
                    ? '这条手动安排恢复后原样回到清单，不新建第二条'
                    : legacy
                        ? '历史记录：来源无从判断，不会自动清理，请自行恢复或永久删除'
                        : item.isActive
                            ? '有关联安排：${item.displayTitle}'
                                '——恢复只会把它撤回清单，不会新建第二条'
                            : (item.isArrangementDeleted
                                ? '关联安排已被删除——恢复时可以重新设置后建成一条新安排'
                                : '这条消息从未生成过安排——恢复时可以设置类型、时间等'),
          ),
          const SizedBox(height: AppSpacing.l),
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '永久删除',
                  icon: Icons.delete_forever_rounded,
                  dangerous: true,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () =>
                      Navigator.of(context).pop(_DetailAction.purge),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  label: '恢复到清单',
                  icon: Icons.restore_rounded,
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () =>
                      Navigator.of(context).pop(_DetailAction.restore),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Text(
            linked
                ? '永久删除会同时删除这条安排及其关联原消息，图片附件一并清除，无法恢复。'
                : fromChecklist
                    ? '永久删除会删除这条安排及其图片附件，无法恢复。'
                    : legacy
                        ? '历史记录不会自动清理；永久删除会移除这条记录及其附件，无法恢复。'
                        : item.isActive
                            ? '永久删除会连消息带回收站记录一起移除，无法恢复；'
                                '如果它还挂着清单安排，安排本身会保留，只是不再与这条消息关联。'
                            : '永久删除会连消息带回收站记录一起移除，无法恢复。',
            style: AppTypography.caption(context),
          ),
        ],
      ),
    );
    if (!mounted || action == null) {
      return;
    }
    switch (action) {
      case _DetailAction.restore:
        await _restore(item);
      case _DetailAction.purge:
        await _purge(item);
    }
  }

  /// 恢复到清单。
  ///
  /// - 清单侧删的（含关联项与手动安排）：整条原样恢复，**不开表单**——
  ///   类型、时间、完成态、原文、来源、附件都在原记录里，让用户重填一遍
  ///   既改不了什么，又会让他以为恢复失败了；
  /// - 消息页删的、还挂着有效安排：同样整条撤回，沿用原安排；
  /// - 消息页删的、没有安排 / 安排已删除：打开统一的安排设置面板。
  Future<void> _restore(Arrangement item) async {
    final bool wholeRecord =
        item.recycleSource == RecycleSource.checklist || item.isActive;
    if (wholeRecord) {
      try {
        final bool restored =
            await _store.restoreRecycledArrangement(item.id);
        if (!mounted) {
          return;
        }
        AppFeedback.message(
          context,
          restored
              ? '已恢复到清单：沿用原来的安排，没有新建第二条'
              : '恢复失败，记录仍在回收站',
        );
      } on LocalWriteException {
        if (mounted) {
          AppFeedback.writeFailed(context);
        }
      }
      return;
    }

    final String? messageId = item.messageId;
    if (messageId == null) {
      return;
    }
    final QuickAddResult? draft = await QuickAddSheet.show(
      context,
      title: '恢复到清单',
      subtitle: '确认后生成一条安排；这条消息会从回收站移到已处理',
      initialKind: _kindOf(item.arrangementType),
      showKindSelector: true,
      submitLabel: '恢复',
      // 预填用 suggestedTitle（不含「（无名称）」占位符）：占位符是给人看的，
      // 抄进输入框就会变成一条真叫「（无名称）」的安排。
      editingTask: TaskItem(
        id: item.id,
        title: item.suggestedTitle,
        dueAt: item.dueAt,
        dueHasTime: item.dueHasTime,
        durationMinutes: item.durationMinutes,
        note: item.note,
        isCompleted: item.isCompleted,
        category: item.legacyCategory,
      ),
    );
    if (!mounted || draft == null) {
      return;
    }
    final Arrangement? restored;
    try {
      restored = await _store.restoreFromRecycle(
        messageId,
        type: _typeOf(draft.kind),
        title: draft.title,
        dueAt: draft.dueAt,
        dueHasTime: draft.dueHasTime,
        durationMinutes: draft.durationMinutes,
        note: draft.note,
      );
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    AppFeedback.message(
      context,
      restored == null ? '恢复失败，消息仍在回收站' : '已恢复到清单',
    );
  }

  /// 永久删除：**必须先二次确认**，且要说清到底会删掉哪些东西。
  Future<void> _purge(Arrangement item) async {
    final bool fromChecklist = item.recycleSource == RecycleSource.checklist;
    final bool linked = fromChecklist && item.hasMessage;
    final bool confirmed = await ConfirmDialog.show(
          context,
          title: linked
              ? '永久删除这条关联记录？'
              : (fromChecklist ? '永久删除这条安排？' : '永久删除这条消息？'),
          message: linked
              ? '会同时删除安排「${item.displayTitle}」及其关联原消息，'
                  '图片附件一并清除，无法恢复。'
              : fromChecklist
                  ? '「${item.displayTitle}」及其图片附件会被彻底移除，无法恢复。'
                  : item.isActive
                      ? '消息会从回收站彻底移除，无法恢复。它关联的安排「'
                          '${item.displayTitle}」会保留在清单里，'
                          '但不再与这条消息关联。'
                      : '消息会从回收站彻底移除，无法恢复。',
          footnote: '此操作会写入本机加密数据库，无法撤销。',
          confirmLabel: '永久删除',
          cancelLabel: '取消',
          dangerous: true,
          icon: Icons.delete_forever_rounded,
        ) ??
        false;
    if (!confirmed || !mounted) {
      return;
    }
    final bool purged;
    try {
      // 清单侧项（含手动安排）整条删除；消息页项若还挂着有效安排，
      // 沿用既有「只删消息、安排保留」的语义。
      purged = fromChecklist || !item.isActive
          ? await _store.purgeRecycledArrangement(item.id)
          : await _store.purgeMessage(item.messageId!);
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
    if (!purged) {
      AppFeedback.message(context, '删除失败，记录仍在回收站');
      return;
    }
    AppFeedback.message(
      context,
      linked ? '安排与原消息已一起永久删除' : '已永久删除',
    );
  }

  static QuickAddKind _kindOf(ArrangementType? type) {
    switch (type) {
      case ArrangementType.exam:
        return QuickAddKind.exam;
      case ArrangementType.personal:
        return QuickAddKind.personal;
      // 从未生成过安排 / 安排已删除：默认「任务」。
      // 这里不选「个人安排」——按钮写的是「恢复到清单」，而清单收的就是任务；
      // 默认落到别处会让人以为恢复失败了。用户当然可以改成考试或个人安排。
      case ArrangementType.task:
      case null:
        return QuickAddKind.task;
    }
  }

  static ArrangementType _typeOf(QuickAddKind kind) {
    switch (kind) {
      case QuickAddKind.exam:
        return ArrangementType.exam;
      case QuickAddKind.task:
        return ArrangementType.task;
      case QuickAddKind.personal:
        return ArrangementType.personal;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final DateTime now = AppClock.now();
    // store.recycled 已经是「按删除时间从晚到早」，这里不再排一次。
    final List<Arrangement> items = _store.recycled;

    // 这里用真正的 [Scaffold] + [AppBar]，不套 AppScaffold：
    // 回收站是被 push 进来的独立页面，需要一个返回按钮，也需要自己的
    // Scaffold 才能弹提示条（AppScaffold 只是布局壳，没有 Scaffold）。
    // 写法与 `import_message_page` 一致。
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: palette.textPrimary),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('回收站', style: AppTypography.cardTitle(context)),
            const SizedBox(height: 2),
            Text(
              items.isEmpty
                  ? '新删除保留 7 天 · 旧清单项按原 30 天'
                  : '${items.length} 条 · 新删除 7 天 / 旧清单 30 天',
              style: AppTypography.caption(context)
                  .copyWith(fontSize: 11, color: palette.textHint),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
          child: items.isEmpty ? _empty(context) : _list(items, now),
        ),
      ),
    );
  }

  Widget _list(List<Arrangement> items, DateTime now) {
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      itemCount: items.length + 1,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: AppSpacing.s),
      itemBuilder: (BuildContext context, int index) {
        if (index == 0) {
          return _note(context);
        }
        final Arrangement item = items[index - 1];
        return RecycleCard(
          key: ValueKey<String>(item.id),
          arrangement: item,
          now: now,
          onTap: () => _openDetail(item),
        );
      },
    );
  }

  /// 顶部说明：新 7 天 / 旧清单 30 天 / 来源不明不自动清理。
  Widget _note(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        '按删除时间从新到旧排列；新删除的安排与消息保留 7 天，'
        '升级前已在回收站的清单项沿用原 30 天，期间都可原样恢复。'
        '来源不明的历史记录不自动清理，需手动处理。'
        '回收站与删除时间都存在本机加密数据库里，重启后仍保留。',
        style: AppTypography.caption(context).copyWith(color: palette.textHint),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final AppPalette palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.delete_outline_rounded,
              size: 44,
              color: palette.textHint,
            ),
            const SizedBox(height: AppSpacing.m),
            Text('回收站是空的', style: AppTypography.bodyStrong(context)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '新删除的安排与消息保留 7 天，期间都可以原样恢复到清单。',
              textAlign: TextAlign.center,
              style: AppTypography.caption(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// 详情里的一行「图标 + 说明」。
class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: AppSpacing.iconSmall, color: palette.textSecondary),
        const SizedBox(width: AppSpacing.s),
        Expanded(
          child: Text(
            text,
            style: AppTypography.caption(context)
                .copyWith(color: palette.textSecondary),
          ),
        ),
      ],
    );
  }
}
