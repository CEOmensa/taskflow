import '../../../core/utils/date_utils.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/task_item.dart';

/// 一条安排在清单里的展示状态（由时间与完成标记派生，不落库）。
///
/// 与旧的 `TaskStatus` 是同一套判断，但**不依赖 `TaskItem`**：
/// B4 起清单直接吃 [Arrangement]，考试与个人安排没有 `TaskItem` 这个中间态，
/// 再借旧模型判状态等于又把它们投影成任务。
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

/// 状态文案。
///
/// 任务说「已逾期」（该交没交），考试与个人安排说「已过期」（时间过去了）。
/// 一场考完的考试不是「逾期」，把它叫逾期会让人以为还欠着什么。
String arrangementStatusLabel(Arrangement a, ArrangementStatus status) {
  final bool isTask = a.arrangementType == ArrangementType.task;
  switch (status) {
    case ArrangementStatus.completed:
      return '已完成';
    case ArrangementStatus.overdue:
      return isTask ? '已逾期' : '已过期';
    case ArrangementStatus.pending:
      return '待完成';
  }
}

StatusTone arrangementStatusTone(ArrangementStatus status) {
  switch (status) {
    case ArrangementStatus.completed:
      return StatusTone.success;
    case ArrangementStatus.overdue:
      return StatusTone.danger;
    case ArrangementStatus.pending:
      return StatusTone.info;
  }
}

/// 类型标签色调：与日历事件保持同一套语言（考试橙 / 任务蓝 / 个人绿）。
StatusTone arrangementTypeTone(ArrangementType type) {
  switch (type) {
    case ArrangementType.exam:
      return StatusTone.exam;
    case ArrangementType.task:
      return StatusTone.brand;
    case ArrangementType.personal:
      return StatusTone.personal;
  }
}

/// 时间文案（卡片与详情共用）。
///
/// [Arrangement.dueAt] 对任务表示**截止时刻**，对考试 / 个人安排表示
/// **开始的时刻**——同一个字段，两种语义，所以文案要按类型分别说。
///
/// [withPrefix] 控制要不要在值前面加「截止」：
/// - 卡片上没有字段名，靠「截止 今天 21:30」说明这是期限；
/// - 详情页左边已经写着「截止时间」，值再写一次「截止」就重复了。
String arrangementTimeLabel(
  Arrangement a,
  DateTime now, {
  bool withPrefix = true,
}) {
  final DateTime? at = a.dueAt;
  if (at == null) {
    return a.arrangementType == ArrangementType.task ? '未设置截止时间' : '未设置时间';
  }
  if (!a.dueHasTime) {
    return '${AppDateUtils.dayOnlyLabel(at, now)}（全天）';
  }
  final String relative = AppDateUtils.relativeLabel(at, now);
  final bool isTask = a.arrangementType == ArrangementType.task;
  return (withPrefix && isTask) ? '截止 $relative' : relative;
}

/// 时间这一行的字段名（详情页左侧那两个字）。
String arrangementTimeFieldLabel(ArrangementType? type) {
  return type == ArrangementType.task ? '截止时间' : '时间';
}

/// 耗时文案。
///
/// 直接复用 [TaskItem.formatDuration]：它是纯格式化函数（90 分钟 →
/// 「1 小时 30 分」），不读 `TaskItem` 的任何字段。另写一份必然分叉，
/// 同一个 90 分钟会出现三种写法。
String? arrangementDurationLabel(int? minutes) =>
    TaskItem.formatDuration(minutes);

/// 类型的中文名；类型缺失（数据异常）时返回 null，**不猜「个人安排」**。
String? arrangementTypeLabel(ArrangementType? type) => type?.label;
