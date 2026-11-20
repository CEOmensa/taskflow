import 'package:flutter/material.dart';

import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/inbox_message.dart';
import '../../../shared/models/task_item.dart';
import 'widgets/convert_to_arrangement_sheet.dart';
import 'widgets/message_detail_sheet.dart';

/// 消息域所有写操作的**唯一入口**（B3）。
///
/// 三个页面级入口（待处理卡片、已处理卡片、详情面板）都调这里，
/// 于是「什么状态允许做什么」只有一份实现。页面本身不再持有转换标记、
/// 不再自己判断状态——这是这一版最容易分叉的地方，必须收口。
///
/// 每条动作的实际写入都落在 [ArrangementStore]，这里只负责：
/// 门禁判断 → 弹面板 / 确认框 → 调 store → 给一句提示。
class InboxMessageActions {
  const InboxMessageActions._();

  static ArrangementStore get _store => ArrangementStore.instance;

  /// 转化为清单后留给卡片回弹归位的节拍（与 SwipeConfirmCard 的 220ms 对齐）。
  ///
  /// 不写这个等待，面板一关状态就落库，卡片会在同一帧凭空消失；
  /// 有了它，卡片先滑回原位，再被重新查询的列表筛掉。
  static const Duration leaveBeat = Duration(milliseconds: 260);

  /// 按 id 取最新记录：列表里拿到的可能是几帧之前的快照。
  static Arrangement? latest(Arrangement item) {
    return _store.byId(item.id) ??
        (item.hasMessage ? _store.byMessageId(item.messageId!) : null);
  }

  // ---------------------------------------------------------------------------
  // 门禁
  // ---------------------------------------------------------------------------

  /// 能不能把这条消息转为清单。返回 null 表示可以，否则返回给用户看的原因。
  ///
  /// 顺序就是状态机的优先级，不要合并分支：
  /// 回收站 → 已有安排 → 安排已删除 → 已转化为已处理 → 可以。
  static String? convertBlocker(Arrangement message) {
    if (!message.hasMessage) {
      return '这不是一条消息，不能转为清单';
    }
    if (message.isRecycled) {
      return '这条消息在回收站里，不能直接转为清单——请先恢复到清单';
    }
    if (message.isActive) {
      return '这条消息已经转为清单「${message.displayTitle}」，不能重复生成';
    }
    if (message.isArrangementDeleted) {
      return '关联安排已删除，需要先进入回收站再恢复到清单';
    }
    if (message.messageState == MessageState.processed) {
      return '这条消息已转化为已处理，不能再转为清单';
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // 详情
  // ---------------------------------------------------------------------------

  /// 打开消息详情；面板里选的动作回到这里执行。
  static Future<void> openDetail(BuildContext context, Arrangement item) async {
    final Arrangement? current = latest(item);
    if (current == null) {
      AppFeedback.message(context, '这条消息已经不存在了');
      return;
    }
    final MessageDetailAction? action =
        await MessageDetailSheet.show(context, message: current);
    if (!context.mounted || action == null) {
      return;
    }
    switch (action) {
      case MessageDetailAction.convert:
        await convert(context, current);
      case MessageDetailAction.markProcessed:
        await markProcessed(context, current);
      case MessageDetailAction.delete:
        await deleteWithConfirm(context, current);
      case MessageDetailAction.openArrangement:
        await openArrangement(context, current);
    }
  }

  // ---------------------------------------------------------------------------
  // 三条去路
  // ---------------------------------------------------------------------------

  /// 转为清单：`pending · none` → `processed · active`。
  ///
  /// 唯一合法入口是 [ArrangementStore.convert]，门禁也交给它再判一次
  /// （页面判断是为了给出人话提示，数据层的判断才是底线）。
  static Future<void> convert(BuildContext context, Arrangement item) async {
    final Arrangement? current = latest(item);
    if (current == null) {
      AppFeedback.message(context, '这条消息已经不存在了');
      return;
    }
    final String? blocker = convertBlocker(current);
    if (blocker != null) {
      AppFeedback.message(context, blocker);
      return;
    }
    final InboxMessage? message = current.toInboxMessage();
    if (message == null) {
      AppFeedback.message(context, '这条记录不是消息，不能转为清单');
      return;
    }
    final ArrangementDraft? draft =
        await ConvertToArrangementSheet.show(context, message: message);
    if (draft == null) {
      return;
    }
    // 先让卡片滑回原位，再落库——顺序反了会看到卡片凭空消失。
    await Future<void>.delayed(leaveBeat);
    final String? messageId = current.messageId;
    if (messageId == null) {
      return;
    }
    final Arrangement? created = _store.convert(
      messageId,
      type: draft.type,
      title: draft.title,
      dueAt: draft.dueAt,
      dueHasTime: draft.dueHasTime,
      durationMinutes: draft.durationMinutes,
      note: draft.note,
    );
    if (!context.mounted) {
      return;
    }
    if (created == null) {
      // 这 260ms 里状态被别处改掉了（理论上只可能来自测试或自动化脚本）：
      // 一个字都没写，如实告诉用户，而不是假装成功。
      AppFeedback.message(context, '创建失败：这条消息的状态已经变了，请刷新后再试');
      return;
    }
    AppFeedback.message(
      context,
      '已加入清单：「${created.displayTitle}」；概览和日历里也能看到',
    );
  }

  /// 转化为已处理：`pending · none` → `processed · none`，**不创建安排**。
  static Future<void> markProcessed(
    BuildContext context,
    Arrangement item,
  ) async {
    final Arrangement? current = latest(item);
    if (current == null) {
      AppFeedback.message(context, '这条消息已经不存在了');
      return;
    }
    final String? messageId = current.messageId;
    if (messageId == null) {
      return;
    }
    final bool ok = _store.markProcessed(messageId);
    if (!context.mounted) {
      return;
    }
    AppFeedback.message(
      context,
      ok ? '已转化为已处理：不进入清单，也不进入日历' : '这条消息现在不能转化为已处理',
    );
  }

  /// 删除前的二次确认。文案要说清去路：进回收站、留 7 天、能恢复。
  static Future<bool> confirmDelete(BuildContext context) async {
    final bool confirmed = await ConfirmDialog.show(
          context,
          title: '删除这条消息？',
          message: '删除后将移入回收站，保留 7 天，期间可以恢复到清单。',
          footnote: '本地演示数据：只在当前运行会话里保留，退出应用后恢复初始状态。',
          confirmLabel: '删除',
          cancelLabel: '取消',
          dangerous: true,
          icon: Icons.delete_outline_rounded,
        ) ??
        false;
    return confirmed;
  }

  /// 删除（已确认）：消息进回收站，关联安排保持原样。
  ///
  /// 「撤销」走 [ArrangementStore.undoRecycle]——把记录退回删除前的状态，
  /// **不是**重新插一条。重插会留下同 id 的两行，那是 B1 定的底线。
  static void recycle(BuildContext context, Arrangement item) {
    final String? messageId = item.messageId;
    if (messageId == null) {
      return;
    }
    final bool moved = _store.moveToRecycle(messageId);
    if (!moved) {
      AppFeedback.message(context, '删除失败，消息未改变');
      return;
    }
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已移入回收站，7 天后自动清除（演示数据）'),
        duration: const Duration(seconds: 4),
        // 带 action 的 SnackBar 默认永不自动消失，这里显式关掉。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            _store.undoRecycle(messageId);
          },
        ),
      ),
    );
  }

  /// 确认 + 删除（详情面板里那条路径）。
  static Future<void> deleteWithConfirm(
    BuildContext context,
    Arrangement item,
  ) async {
    final bool confirmed = await confirmDelete(context);
    if (!confirmed || !context.mounted) {
      return;
    }
    recycle(context, item);
  }

  // ---------------------------------------------------------------------------
  // 关联安排
  // ---------------------------------------------------------------------------

  /// 查看关联安排。
  ///
  /// 只有任务型安排有「清单详情」可看；考试 / 个人安排目前只画在日历上，
  /// 清单页（B4）与日历页（B6）统一之前，这里如实说明去哪儿看，
  /// 而不是推一个会显示「已删除」的详情页。
  static Future<void> openArrangement(
    BuildContext context,
    Arrangement item,
  ) async {
    final TaskItem? task = item.toTask();
    if (task == null || item.arrangementType != ArrangementType.task) {
      AppFeedback.message(context, '这条安排不在清单里，可以在日历中查看');
      return;
    }
    await Navigator.of(context).pushNamed(
      AppRoutes.taskDetail,
      arguments: TaskDetailArgs(task: task),
    );
  }
}
