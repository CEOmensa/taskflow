import 'package:flutter/material.dart';

import '../../../design_system/components/status_tag.dart';
import '../../../shared/models/arrangement.dart';

/// 一条消息在当前状态下的「处理结果」文案与色调。
///
/// 只有这里定义一次：卡片、二级列表、详情面板三处必须说同一句话。
/// 旧的过程态（待识别 / 待确认 / 疑似重复 / 已生成任务 / 已归档）已经
/// 从用户界面彻底退役，即使数据层还留着 `legacyMessageStatus` 也不再读它。
enum MessageResultTone { pending, converted, processed, deleted, recycled }

typedef MessageResult = ({String label, MessageResultTone tone, IconData icon});

MessageResult messageResultOf(Arrangement message) {
  if (message.isRecycled) {
    return (
      label: '已进入回收站',
      tone: MessageResultTone.recycled,
      icon: Icons.delete_outline_rounded,
    );
  }
  switch (message.arrangementState) {
    case ArrangementState.active:
      return (
        label: '已转为清单',
        tone: MessageResultTone.converted,
        icon: Icons.playlist_add_check_rounded,
      );
    case ArrangementState.deleted:
      return (
        label: '关联安排已删除',
        tone: MessageResultTone.deleted,
        icon: Icons.link_off_rounded,
      );
    case ArrangementState.none:
      if (message.messageState == MessageState.pending) {
        return (
          label: '待处理',
          tone: MessageResultTone.pending,
          icon: Icons.radio_button_unchecked_rounded,
        );
      }
      return (
        label: '已转化为已处理',
        tone: MessageResultTone.processed,
        icon: Icons.check_circle_outline_rounded,
      );
  }
}

/// 处理结果 → 标签色调。卡片与详情共用，避免同一种状态两处颜色不同。
StatusTone statusToneOf(MessageResultTone tone) {
  switch (tone) {
    case MessageResultTone.converted:
      return StatusTone.success;
    case MessageResultTone.processed:
      return StatusTone.neutral;
    case MessageResultTone.deleted:
      return StatusTone.warning;
    case MessageResultTone.recycled:
      return StatusTone.danger;
    case MessageResultTone.pending:
      return StatusTone.brand;
  }
}
