import '../../../core/utils/date_utils.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/arrangement_status.dart';
import '../../../shared/models/task_item.dart';

/// 展示状态与判定规则放在共享层（V2.10 搬出），这里只做转出，
/// 让历史上 `import arrangement_presentation.dart` 的调用点与测试继续可用。
export '../../../shared/models/arrangement_status.dart';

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
    // 只到日的任务也要说「截止」：这一行是卡片上唯一的期限线索，
    // 少了前缀会被读成「这条安排在那天」而不是「那天之前要交」。
    final String day = '${AppDateUtils.dayOnlyLabel(at, now)}（全天）';
    return (withPrefix && a.arrangementType == ArrangementType.task)
        ? '截止 $day'
        : day;
  }
  final String relative = AppDateUtils.relativeLabel(at, now);
  final bool isTask = a.arrangementType == ArrangementType.task;
  return (withPrefix && isTask) ? '截止 $relative' : relative;
}

/// 卡片左侧日期块的文案：**日期 + 星期**（V2.10）。
///
/// 返回 null 表示这条安排**没有日期**——这时左侧只留勾选圈，正文的时间行
/// 自己会说「未设置截止时间 / 未设置时间」。绝不在这里编一个日期，
/// 也不给「未设置」配一个凭空的星期。
///
/// 日期与星期都由 [Arrangement.dueAt] 真实算出：任务看截止日，考试与个人
/// 安排看开始日，语义与 [arrangementTimeLabel] 一致。
({String date, String weekday})? arrangementDateBlock(
  Arrangement a,
  DateTime now,
) {
  final DateTime? at = a.dueAt;
  if (at == null) {
    return null;
  }
  return (
    date: AppDateUtils.shortDateLabel(at, now),
    weekday: AppDateUtils.weekdayName(at),
  );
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

/// 「已逾期 / 已过期」分组的组头措辞（B4 拍板，B5 抽成共享函数）。
///
/// 组头跟着这一组里**实际有什么**来说：
/// - 全是任务 → 「已逾期」（该交没交）；
/// - 全是考试 / 个人安排 → 「已过期」（时间过去了，没有「逾期」这回事）；
/// - 三类混在一起 → 「已逾期／已过期」，谁都不得罪，也不骗人。
///
/// 卡片仍然显示自己的准确状态（[arrangementStatusLabel]），组头只是这一组的
/// 概览，不替卡片改词。
///
/// 清单页与概览页共用这一个函数：两处各写一份，迟早一边改了措辞一边没改。
String overdueGroupLabel(Iterable<Arrangement> bucket) {
  final List<Arrangement> list = bucket.toList(growable: false);
  if (list.isEmpty) {
    return '已逾期／已过期';
  }
  final int taskCount =
      list.where((Arrangement a) => a.arrangementType == ArrangementType.task)
          .length;
  if (taskCount == list.length) {
    return '已逾期';
  }
  if (taskCount == 0) {
    return '已过期';
  }
  return '已逾期／已过期';
}
