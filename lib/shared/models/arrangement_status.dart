import '../../core/utils/date_utils.dart';
import 'arrangement.dart';

/// 一条安排的展示状态（由时间与完成标记派生，不落库）。
///
/// 与旧的 `TaskStatus` 是同一套判断，但**不依赖 `TaskItem`**：
/// B4 起清单直接吃 [Arrangement]，考试与个人安排没有 `TaskItem` 这个中间态，
/// 再借旧模型判状态等于又把它们投影成任务。
///
/// V2.10 从 `arrangement_presentation.dart` 搬到共享层：今日进度
/// （[todayProgress]）要在数据层按同一口径判逾期，不能再反向依赖展示层。
/// 原文件保留 `export`，历史 import 不用改。
enum ArrangementStatus { pending, completed, overdue }

ArrangementStatus arrangementStatusOf(Arrangement a, DateTime now) {
  if (a.isCompleted) {
    return ArrangementStatus.completed;
  }
  final DateTime? at = a.dueAt;
  if (at == null) {
    // 没定时间的安排永远不会「过期」——它连哪天做都还没定。
    return ArrangementStatus.pending;
  }
  if (!a.dueHasTime) {
    // 只知道日期时按「这一天的结束」算，否则今天的事一过零点就变红。
    return AppDateUtils.dateOnly(at).isBefore(AppDateUtils.dateOnly(now))
        ? ArrangementStatus.overdue
        : ArrangementStatus.pending;
  }
  return at.isBefore(now) ? ArrangementStatus.overdue : ArrangementStatus.pending;
}
