import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../data/attachments/attachment_picker.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../data/models/persistence_models.dart';
import '../../../data/security/attachment_cipher.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/spacing.dart';
import '../../../core/constants/app_strings.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/data/demo_calendar_store.dart';
import '../../tasks/data/demo_task_store.dart';
import 'quick_add_sheet.dart';

/// 统一的提示条出口（项目二收口）。
///
/// 只持有 [ScaffoldMessengerState]，不持有 [BuildContext]：提示条由
/// MaterialApp 级的 messenger 管理，页面被 pop 掉之后它还在。反过来，
/// 如果整个 UI 已经卸载（`mounted == false`），就**只跳过提示**，
/// 数据操作一律照常做完，绝不因为「没地方显示」而回滚或跳过写入。
void _feedback(
  ScaffoldMessengerState? messenger,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final ScaffoldMessengerState? m = messenger;
  if (m == null || !m.mounted) {
    return;
  }
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        // 带 action 的 SnackBar 默认 persist = true，不写这行会一直挂着。
        persist: false,
        action: actionLabel == null
            ? null
            : SnackBarAction(label: actionLabel, onPressed: onAction!),
      ),
    );
}

/// 一次「撤销」动作的执行器（项目二收口，V2.9.8 加冲突分流）。
///
/// 五条硬要求，新建撤销 / 任务编辑撤销 / 安排编辑撤销共用这一份实现：
/// 1. `await` 写入完成后才给成功反馈，落库前不说「已保存」；
/// 2. 写入失败明确提示，并给「重试撤销」入口，绝不静默失败；
/// 3. 重复点击只执行一次，不重复删除、不重复创建；
/// 4. 只用 messenger 反馈，页面关闭后数据操作仍正确完成；
/// 5. **冲突（后续改动已发生）只提示无法安全撤销，绝不说「已撤销」**。
class _UndoRunner {
  _UndoRunner({
    required this.messenger,
    required this.write,
    required this.successText,
    required this.missingText,
    required this.conflictText,
  });

  final ScaffoldMessengerState? messenger;

  /// 返回 [UndoResult]：新建撤销只会给 done / missing；编辑撤销另给 conflict。
  final Future<UndoResult> Function() write;
  final String successText;
  final String missingText;
  final String conflictText;

  bool _running = false;

  void call() {
    if (_running) {
      return;
    }
    _running = true;
    _perform().whenComplete(() {
      _running = false;
    });
  }

  Future<void> _perform() async {
    try {
      final UndoResult result = await write();
      switch (result) {
        case UndoResult.done:
          _feedback(messenger, successText);
        case UndoResult.conflict:
          // 一个字节都没写，不能说「已撤销」，也不给重试（重试仍会冲突）。
          _feedback(messenger, conflictText);
        case UndoResult.missing:
          _feedback(messenger, missingText);
      }
    } catch (_) {
      // 落库失败（LocalWriteException）以及仓储抛出的其它异常走同一条路：
      // 明确告诉用户没生效、原记录仍在，并留一次重试入口。
      _feedback(
        messenger,
        '${AppStrings.writeFailed}；撤销没有生效，记录仍在',
        actionLabel: '重试撤销',
        onAction: call,
      );
    }
  }
}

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
            // 稳定 key：清单页的快速输入栏也用 `add_rounded` 作前缀，
            // 测试与自动化无法只靠图标区分哪个是全局 FAB。
            key: const Key('quick-add-fab'),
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
/// 抽成顶层函数是因为入口不止一个：右下角 FAB、清单页的「添加安排」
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
///
/// **项目二收口**：写入必须 `await` 完成才给「已保存到本机」；门禁拒绝或
/// 落库抛 [LocalWriteException] 都返回 false 并明确提示，不弹成功、不留撤销。
/// 撤销用最终落库记录的 id，且同样等写入完成才反馈。
Future<bool> openQuickAdd(
  BuildContext context, {
  QuickAddKind kind = QuickAddKind.task,
  String initialTitle = '',
  String sheetTitle = '快速添加',
  bool showKindSelector = true,
  AttachmentGateway? attachments,
  AttachmentPicker? imagePicker,
  DiscardTempFile? discardTemp,
}) async {
  final QuickAddResult? result = await QuickAddSheet.show(
    context,
    initialKind: kind,
    initialTitle: initialTitle,
    title: sheetTitle,
    showKindSelector: showKindSelector,
    picker: imagePicker,
    // 注入了网关就等于「附件可用」，不必依赖运行时的数据库实例。
    attachable: attachments == null ? null : true,
    discardTemp: discardTemp,
  );
  if (result == null) {
    return false;
  }
  if (!context.mounted) {
    // 面板关了、界面也没了：数据还没写，先把选好的临时明文清掉。
    await _discardPickedImages(result.images, discardTemp);
    return false;
  }

  final String id = 'quick-${AppClock.now().microsecondsSinceEpoch}';
  // 先拿住 MaterialApp 级的 messenger：面板/页面随后可能已经关掉，
  // 数据操作仍要正确完成，提示只在 UI 还活着时显示。
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  final AttachmentGateway? gateway = attachments ?? AttachmentService.maybeRuntime;

  final Future<UndoResult> Function() removeSaved;
  final String savedId;
  try {
    if (result.kind == QuickAddKind.task) {
      final TaskItem? saved = await _addTask(id, result);
      if (saved == null) {
        // 门禁拒绝：一条都没写进去，不能假装保存成功，也不能给撤销入口。
        // 图片同样一张都不能入库——没有安排可以挂。
        await _discardPickedImages(result.images, discardTemp);
        _feedback(messenger, '这条任务没能保存，本机数据没有改动');
        return false;
      }
      savedId = saved.id;
      removeSaved = () async =>
          (await DemoTaskStore.instance.removeById(savedId)) >= 0
              ? UndoResult.done
              : UndoResult.missing;
    } else {
      final Arrangement saved = await _addCalendarEvent(id, result);
      savedId = saved.id;
      // 撤销「刚新建」= 当作从来没加过，不能留下一条回收站记录。
      removeSaved = () async =>
          await DemoCalendarStore.instance.removeOwnById(savedId, toRecycle: false)
              ? UndoResult.done
              : UndoResult.missing;
    }
  } on LocalWriteException {
    // 落库失败：store 不会发布内存变更，这里也绝不给成功反馈。
    await _discardPickedImages(result.images, discardTemp);
    _feedback(messenger, AppStrings.writeFailed);
    return false;
  }

  // 安排已经落库、拿到稳定 ID，图片才可能挂上去（附件只认安排 ID）。
  final _ImageImportOutcome imported = await _importPickedImages(
    gateway,
    savedId,
    result.images,
    discardTemp,
  );

  final _UndoRunner undo = _UndoRunner(
    messenger: messenger,
    write: () async {
      final UndoResult outcome = await removeSaved();
      if (outcome == UndoResult.done) {
        // 撤销这次新建 = 这条安排从来没存在过，图片也要跟着消失，
        // 否则会留下界面上再也点不到的孤儿密文。
        // 只处理这一条安排的附件：它是刚建的，里面只可能有这批图。
        await _purgeAttachments(gateway, savedId);
      }
      return outcome;
    },
    successText: '已撤销，这次添加没有保留',
    missingText: '这条安排已经不在了，无需撤销',
    // 新建撤销不会产生 conflict；统一传入，文案集中在这里。
    conflictText: '内容已发生变化，本次撤销没有生效',
  );
  _feedback(
    messenger,
    _savedMessage(result, imported),
    actionLabel: '撤销',
    onAction: undo.call,
  );
  return true;
}

/// 图片入库结果。
///
/// [failed] 记的是**序号（从 1 开始）**，因为用户在界面上数的是「第几张」，
/// 而不是文件名——文件名里可能带相册里的原始信息，不适合播报。
typedef _ImageImportOutcome = ({int total, List<int> failed});

/// 把选好的图逐张加密入库，**每一张都如实记账**。
///
/// 三条必须守住的边界：
/// 1. 一张失败不影响其它张：能存的都存，最终按序号汇报哪几张没存上；
/// 2. 无论成功失败，临时明文都要删（删不掉由下次启动的 sweepCache 兜底）；
/// 3. 不重试、不重建安排：安排已经保存成功，重试只该发生在附件层
///    （用户可以在这条安排的详情页重新添加）。
Future<_ImageImportOutcome> _importPickedImages(
  AttachmentGateway? gateway,
  String arrangementId,
  List<PickedImage> images,
  DiscardTempFile? discardTemp,
) async {
  final DiscardTempFile discard = discardTemp ?? deletePickedTempFile;
  if (images.isEmpty) {
    return (total: 0, failed: const <int>[]);
  }
  final List<int> failed = <int>[];
  for (int i = 0; i < images.length; i++) {
    final PickedImage image = images[i];
    try {
      if (gateway == null) {
        // 附件服务没起来（数据库打不开等）：不能假装存上了。
        throw const AttachmentException(
          AttachmentFailure.database,
          '附件功能当前不可用',
        );
      }
      await gateway.importImage(
        sourcePath: image.path,
        fileName: image.fileName,
        mimeType: image.mimeType,
        arrangementId: arrangementId,
      );
    } catch (_) {
      failed.add(i + 1);
    } finally {
      await discard(image.path);
    }
  }
  return (total: images.length, failed: failed);
}

/// 只删临时明文，不动任何数据（安排都没写进去时用）。
Future<void> _discardPickedImages(
  List<PickedImage> images,
  DiscardTempFile? discardTemp,
) async {
  final DiscardTempFile discard = discardTemp ?? deletePickedTempFile;
  for (final PickedImage image in images) {
    await discard(image.path);
  }
}

/// 清掉某条安排名下的全部附件（撤销新建时用）。
///
/// 走窄接口 `listFor + delete`，不碰运维级的按安排批量删除：这里只需要
/// 「把刚才那几张删掉」，不需要清理策略。
Future<void> _purgeAttachments(
  AttachmentGateway? gateway,
  String arrangementId,
) async {
  if (gateway == null) {
    return;
  }
  try {
    final List<AttachmentRecord> records = await gateway.listFor(arrangementId);
    for (final AttachmentRecord record in records) {
      await gateway.delete(record);
    }
  } catch (_) {
    // 删不掉不阻塞撤销：安排已经删了，残图由启动时的孤儿清理兜底。
  }
}

/// 保存成功的提示语：图片的成败必须说清楚，不能一句「已保存」带过。
String _savedMessage(QuickAddResult result, _ImageImportOutcome imported) {
  final String base = result.kind == QuickAddKind.task
      ? '已添加任务「${result.title}」· 已保存到本机'
      : '已加入日历「${result.title}」（${result.kind.label}）';
  if (imported.total == 0) {
    return base;
  }
  if (imported.failed.isEmpty) {
    return '$base · ${imported.total} 张图片已加密保存';
  }
  final String which = imported.failed.length == 1
      ? '第 ${imported.failed.single} 张'
      : '第 ${imported.failed.join('、')} 张';
  return '$base；但$which图片没存上（共 ${imported.total} 张），'
      '可以在这条安排的详情页重新添加';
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
  // V2.9.9：**基线必须在打开面板时取到**。面板开着时别的入口可能完成、
  // 回收消息、改时间；没有这条基线，保存和撤销都无从判断冲突。
  // 它不是「撤销时无条件写回的旧状态」，而是"编辑开始时记录是什么样"的
  // 比对依据，撤销能否写回还要看保存后的乐观锁。
  final Arrangement? baseline = ArrangementStore.instance.byId(current.id);
  if (baseline == null || !baseline.isActive) {
    _feedback(
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null,
      AppStrings.arrangementGone,
    );
    return false;
  }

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

  final EditSaveResult outcome;
  try {
    outcome = await ArrangementStore.instance.saveTaskEdit(
      task: updated,
      expected: baseline,
    );
  } on LocalWriteException {
    if (context.mounted) {
      _feedback(ScaffoldMessenger.maybeOf(context), AppStrings.writeFailed);
    }
    return false;
  }
  if (outcome != EditSaveResult.saved) {
    // 冲突：面板打开期间已有别的写入，本次一个字节都没落库，也不给撤销；
    // missing：记录被删掉了。两种都不能说「已保存」。
    _feedback(
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null,
      outcome == EditSaveResult.conflict
          ? AppStrings.editDuringConflict
          : AppStrings.arrangementGone,
    );
    return false;
  }

  // 乐观锁基线：这次编辑刚落库时的完整快照。同步读取，中间没有 await，
  // 不会有其它写入插进来；之后用户再做完成 / 改时间 / 再编辑 / 消息回收，
  // 当前记录就会与它不一致，撤销会被 store 在同一事务边界里拒绝。
  final Arrangement? saved = ArrangementStore.instance.byId(current.id);

  // 面板关闭与落库是并发的：await 之后 context 可能已经失效。
  // 数据写入已经完成，绝不回滚；这里只决定是否还有地方显示提示。
  final ScaffoldMessengerState? messenger =
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null;
  final _UndoRunner undo = _UndoRunner(
    messenger: messenger,
    // 只有保存成功才给撤销。before 是打开面板时的基线，saved 是刚落库的
    // 状态；期间的任何其它写入都会让保存阶段直接冲突，走不到这里。
    write: () async {
      if (saved == null) {
        return UndoResult.missing;
      }
      return ArrangementStore.instance.undoEdit(
        before: baseline,
        saved: saved,
      );
    },
    successText: '已撤销，改动已恢复',
    missingText: '这条任务已经不在了，撤销没有生效',
    conflictText: '内容已发生变化，本次编辑无法安全撤销',
  );
  _feedback(
    messenger,
    '已保存「${updated.title}」到本机',
    actionLabel: '撤销',
    onAction: undo.call,
  );
  return true;
}

/// 打开「编辑安排」面板，把结果写回中央 [ArrangementStore]（B4，三类通用）。
///
/// 与 [openEditTask] 的分工：
/// - [openEditTask] 吃 `TaskItem`，供旧的兼容入口使用；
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
    _feedback(
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null,
      AppStrings.arrangementGone,
    );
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

  final EditSaveResult outcome;
  try {
    // current 是打开面板那一刻的快照，作为保存的比对基线；
    // 不是撤销时可以无条件写回的旧状态。
    outcome = await ArrangementStore.instance.saveArrangementEdit(
      current.id,
      expected: current,
      type: _typeOf(result.kind),
      title: result.title,
      dueAt: result.dueAt,
      dueHasTime: result.dueAt == null ? true : result.dueHasTime,
      durationMinutes: result.durationMinutes,
      note: result.note,
    );
  } on LocalWriteException {
    if (context.mounted) {
      _feedback(ScaffoldMessenger.maybeOf(context), AppStrings.writeFailed);
    }
    return false;
  }
  if (outcome != EditSaveResult.saved) {
    // 面板打开期间的其它写入让这次保存被拒绝：明确提示，不落库、不给撤销。
    _feedback(
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null,
      outcome == EditSaveResult.conflict
          ? AppStrings.editDuringConflict
          : AppStrings.arrangementGone,
    );
    return false;
  }

  // 乐观锁基线：保存刚落库时的记录（同步读，无 await 插入）。
  final Arrangement? savedSnapshot = ArrangementStore.instance.byId(current.id);

  // 同上：写入已完成，页面关了也照常保存，只跳过提示。
  final ScaffoldMessengerState? messenger =
      context.mounted ? ScaffoldMessenger.maybeOf(context) : null;
  final _UndoRunner undo = _UndoRunner(
    messenger: messenger,
    // 打开面板时的快照 + 保存后的基线一起交给 store：它在同一事务边界内
    // 比对当前状态，有任何后续改动就拒绝撤销，绝不覆盖用户之后做的事。
    write: () async {
      if (savedSnapshot == null) {
        return UndoResult.missing;
      }
      return ArrangementStore.instance.undoEdit(
        before: current,
        saved: savedSnapshot,
      );
    },
    successText: '已撤销，改动已恢复',
    missingText: '这条安排已经不在了，撤销没有生效',
    conflictText: '内容已发生变化，本次编辑无法安全撤销',
  );
  _feedback(
    messenger,
    '已保存「${result.title}」到本机',
    actionLabel: '撤销',
    onAction: undo.call,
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

/// 返回最终落库的那条任务（可能为 null = 被门禁拒绝、一个字都没写）。
Future<TaskItem?> _addTask(String id, QuickAddResult result) {
  return DemoTaskStore.instance.add(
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
Future<Arrangement> _addCalendarEvent(String id, QuickAddResult result) {
  final DateTime day = result.dueAt ?? AppClock.now();
  final bool hasTime = result.dueAt != null && result.dueHasTime;

  return ArrangementStore.instance.createArrangement(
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
