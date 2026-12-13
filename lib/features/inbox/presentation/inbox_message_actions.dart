import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../data/attachments/attachment_picker.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../features/quick_add/presentation/picked_image_persistence.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/inbox_message.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../../ai_takeover/domain/takeover_change_matcher.dart';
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
  ///
  /// B7 起会把 AI 接管的草稿一并带进面板：接管开着、消息待处理时，
  /// [AiTakeoverStore.ensureDraft] 会补一份（已有点则直接复用），
  /// 用户就能在详情里看到「AI 判成什么、凭什么、时间填了什么」。
  static Future<void> openDetail(BuildContext context, Arrangement item) async {
    final Arrangement? current = latest(item);
    if (current == null) {
      AppFeedback.message(context, '这条消息已经不存在了');
      return;
    }
    final AiDraft? draft = AiTakeoverStore.instance.ensureDraft(current);
    final possibleChange = TakeoverChangeMatcher.uniqueMatch(
      current.originalText,
      ArrangementStore.instance.confirmedArrangements,
    );
    final MessageDetailAction? action = await MessageDetailSheet.show(
      context,
      message: current,
      draft: draft,
      possibleChange: possibleChange,
    );
    if (!context.mounted || action == null) {
      return;
    }
    switch (action) {
      case MessageDetailAction.convert:
      case MessageDetailAction.confirmDraft:
        // 两条路都进同一个转换面板：confirmDraft 只是多带了 AI 预填值。
        await convert(context, current);
      case MessageDetailAction.markProcessed:
        await markProcessed(context, current);
      case MessageDetailAction.delete:
        await deleteWithConfirm(context, current);
      case MessageDetailAction.openArrangement:
        await openArrangement(context, current);
      case MessageDetailAction.openPossibleChange:
        if (possibleChange != null) {
          final latestMatch = TakeoverChangeMatcher.uniqueMatch(
            current.originalText,
            ArrangementStore.instance.confirmedArrangements,
          );
          if (latestMatch?.id == possibleChange.id) {
            await openArrangement(context, latestMatch!);
          }
        }
      case MessageDetailAction.discardDraft:
        await discardDraft(context, current);
    }
  }

  /// 不采用 AI 给的内容：**只删草稿**，消息仍是待处理。
  ///
  /// 特意不叫「取消转换」：这一步没有发生任何写入，只是把 AI 的判断丢掉。
  /// 草稿删除后清单、概览、日历都不会有任何变化。
  static Future<void> discardDraft(
    BuildContext context,
    Arrangement item,
  ) async {
    final String? messageId = item.messageId;
    if (messageId == null) {
      return;
    }
    try {
      await AiTakeoverStore.instance.discardDraft(messageId);
      if (context.mounted) AppFeedback.message(context, '已取消这份 AI 内容，消息仍在待处理');
    } catch (_) {
      if (context.mounted) AppFeedback.message(context, '保存失败，AI 内容仍保留，请重试');
    }
  }

  // ---------------------------------------------------------------------------
  // 三条去路
  // ---------------------------------------------------------------------------

  /// 转为清单：`pending · none` → `processed · active`。
  ///
  /// 唯一合法入口是 [ArrangementStore.convert]，门禁也交给它再判一次
  /// （页面判断是为了给出人话提示，数据层的判断才是底线）。
  static Future<void> convert(
    BuildContext context,
    Arrangement item, {
    AttachmentGateway? attachments,
    AttachmentPicker? imagePicker,
    DiscardTempFile? discardTemp,
  }) async {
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
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final AttachmentGateway? gateway =
        attachments ?? AttachmentService.maybeRuntime;
    final DiscardTempFile discard = discardTemp ?? deletePickedTempFile;

    // AI 接管开着时，面板用草稿里的类型 / 名称 / 时间 / 耗时预填——
    // 用户要做的只是核对与修改，不是从头再填一遍。
    final AiDraft? draft = AiTakeoverStore.instance.draftOf(message.id);
    final ConvertSubmitOutcome? outcome = await ConvertToArrangementSheet.show(
      context,
      message: message,
      preset: draft,
      picker: imagePicker,
      attachable: attachments == null ? null : true,
      discardTemp: discardTemp,
      // 系统通知来的消息：缺的字段是「系统未提供」，与手动录入的「未知」区分。
      originMissingSuffix: current.captureChannel == CaptureChannel.notification
          ? '未提供'
          : '未知',
      submit: (ArrangementDraft values, {required bool retryOnlyImages}) async {
        final Arrangement? fresh = latest(current);
        if (fresh == null) {
          throw const ConvertSubmitFailure('这条消息已经不存在了，请刷新后再试');
        }
        final String? messageId = fresh.messageId;
        if (messageId == null) {
          throw const ConvertSubmitFailure('这条记录不是消息，不能转为清单');
        }
        final Arrangement created;
        if (retryOnlyImages) {
          // 上一次已经把安排建好了：这次只补存失败的图片，绝不重跑转换。
          if (!fresh.isActive) {
            throw const ConvertSubmitFailure('这条安排已经不在了，暂时无法补存图片');
          }
          created = fresh;
        } else {
          final String? gate = convertBlocker(fresh);
          if (gate != null) {
            throw ConvertSubmitFailure(gate);
          }
          if (values.images.isNotEmpty && gateway == null) {
            // 没有附件网关就没有稳定 ID 可挂，先别建安排，免得留下半成品。
            throw const ConvertSubmitFailure('图片功能当前不可用，无法保存所选图片；请稍后重试');
          }
          // 先让卡片滑回原位，再落库——顺序反了会看到卡片凭空消失。
          await Future<void>.delayed(leaveBeat);
          try {
            final Arrangement? saved = await _store.convert(
              messageId,
              type: values.type,
              title: values.title,
              dueAt: values.dueAt,
              dueHasTime: values.dueHasTime,
              durationMinutes: values.durationMinutes,
              note: values.note,
            );
            if (saved == null) {
              throw const ConvertSubmitFailure('创建失败：这条消息的状态已经变了，请刷新后再试');
            }
            created = saved;
          } on LocalWriteException {
            throw ConvertSubmitFailure(AppStrings.writeFailed);
          }
        }
        // 只要安排真的建好了，AI 草稿就完成了——后面只是补存图片。
        AiTakeoverStore.instance.clearDraft(messageId);
        final PickedImageImportReport report = await importPickedImages(
          gateway: gateway,
          arrangementId: created.id,
          images: values.images,
          discardTemp: discard,
          // 面板会保留失败项供重试，失败图的临时明文不能在这里删。
          discardFailed: false,
        );
        return ConvertSubmitOutcome(
          arrangement: created,
          imageReport: report,
          reusedExisting: retryOnlyImages,
        );
      },
    );
    if (outcome == null) {
      // 用户取消。面板已在「安排已建、图片没全存上」时给出过明确交代。
      return;
    }
    _feedback(
      messenger,
      describeImageImport(
        '已加入清单：「${outcome.arrangement.displayTitle}」；日历里也能看到',
        outcome.imageReport,
      ),
    );
  }

  /// 消息域的提示条出口：页面 pop 后 messenger 仍然可用。
  static void _feedback(ScaffoldMessengerState? messenger, String message) {
    final ScaffoldMessengerState? m = messenger;
    if (m == null || !m.mounted) {
      return;
    }
    m
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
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
    final bool ok;
    try {
      ok = await _store.markProcessed(messageId);
    } on LocalWriteException {
      if (context.mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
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
    final bool confirmed =
        await ConfirmDialog.show(
          context,
          title: '删除这条消息？',
          message: '删除后将移入回收站，保留 7 天，期间可以恢复到清单。',
          footnote: '删除会写入本机加密数据库；7 天内可在回收站恢复。',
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
  static Future<void> recycle(BuildContext context, Arrangement item) async {
    final String? messageId = item.messageId;
    if (messageId == null) {
      return;
    }
    final bool moved;
    try {
      moved = await _store.moveToRecycle(messageId);
    } on LocalWriteException {
      if (context.mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!context.mounted) {
      return;
    }
    if (!moved) {
      AppFeedback.message(context, '删除失败，消息未改变');
      return;
    }
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        // 「已移入回收站」是**提交成功之后**说的。
        content: const Text('已移入回收站，7 天后自动清除'),
        duration: const Duration(seconds: 4),
        // 带 action 的 SnackBar 默认永不自动消失，这里显式关掉。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _undoRecycle(messenger, messageId),
        ),
      ),
    );
  }

  /// 撤销删除。写失败就在提示条位置说明「没生效」。
  static Future<void> _undoRecycle(
    ScaffoldMessengerState messenger,
    String messageId,
  ) async {
    try {
      await _store.undoRecycle(messageId);
    } on LocalWriteException {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text(AppStrings.writeFailed)));
    }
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
  /// B4 起**三类统一进安排详情页**：清单里考试、任务、个人安排平权，
  /// 三类都有同一个 `ArrangementDetailPage`。所以这里不再按类型分流，
  /// 也不会再出现「考试，请在日历中查看」这种让用户以为点不动的提示。
  ///
  /// 前提是这条记录真的还挂着有效安排；调用方（详情面板）只在 `active`
  /// 时给这个入口，这里再判一次是防御——门禁必须落在真正导航的地方。
  static Future<void> openArrangement(
    BuildContext context,
    Arrangement item,
  ) async {
    if (!item.isActive) {
      AppFeedback.message(context, '关联安排已删除，原消息仍然保留');
      return;
    }
    await Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: item.id),
    );
  }
}
