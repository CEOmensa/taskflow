import '../../core/utils/date_utils.dart';
import '../models/arrangement.dart';
import '../models/arrangement_status.dart';

/// 今日进度：三类正式安排一起算。
///
/// **口径只有一个出处**（V2.10 从概览页搬到共享层，清单页继续原样使用）：
/// - 「今天」的判据是 `dueAt` 落在今天（任务看截止时刻，考试与个人安排看
///   开始时刻）；没设时间的安排不进进度——它们不在今天的日程里，
///   算进分母会让「今天的完成率」永远到不了 100%。
/// - [completed] / [pending] 是今天的两半，[overdue] 是 [pending] 的子集
///   （今天已经过了时刻的那几条），不是额外相加。
/// - 统计范围是**全部正式安排**（`confirmedArrangements`），不是清单当前
///   筛选出来的那几条；搜索和筛选只影响列表，不改变进度。
///
/// 调用方传 [ArrangementStore.confirmedArrangements] 即可；单独抽成函数
/// 是为了让它能被纯逻辑测试直接验证，不必先搭一个页面。
({int completed, int pending, int overdue}) todayProgress(
  Iterable<Arrangement> items,
  DateTime now,
) {
  int completed = 0;
  int pending = 0;
  int overdue = 0;
  for (final Arrangement a in items) {
    final DateTime? due = a.dueAt;
    if (due == null || !AppDateUtils.isSameDay(due, now)) {
      continue;
    }
    if (a.isCompleted) {
      completed++;
      continue;
    }
    pending++;
    if (arrangementStatusOf(a, now) == ArrangementStatus.overdue) {
      overdue++;
    }
  }
  return (completed: completed, pending: pending, overdue: overdue);
}
