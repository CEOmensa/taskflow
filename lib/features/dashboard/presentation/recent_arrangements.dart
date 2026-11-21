import '../../../core/utils/date_utils.dart';
import '../../../shared/models/arrangement.dart';
import '../../tasks/presentation/arrangement_presentation.dart';

/// 概览「近期安排」的五个分组，顺序即渲染顺序。
///
/// 与清单页的六组**故意不同**：清单要回答「这周怎么排」，所以把
/// 「3 天内」和「更远」分开；概览是一屏扫读，只要「急的 / 今天的 /
/// 以后的」三档就够，分太细反而要在首页滑三屏。
enum RecentGroup {
  overdue('已逾期'),
  today('今天'),
  upcoming('接下来'),
  noDue('无明确时间'),
  completed('已完成');

  const RecentGroup(this.label);

  final String label;
}

/// 把一批**正式安排**分进概览的五组。
///
/// 三条硬规则（对应用户 B5 指令第五节）：
/// - **一条只进一组**：先判完成，再判逾期，再判今天/以后/无期限，
///   顺序定死，避免同一条既在「已逾期」又在「今天」；
/// - **只知道日期不算逾期**：判断交给 [arrangementStatusOf]，它按「这一天
///   结束」算，今天的事一过零点不会立刻变红；
/// - **没有时间的安排不补时间**：进「无明确时间」，不参与先后比较。
///
/// 组内排序：按时间升序，没时间的排最后，同一时刻按标题——保证顺序稳定，
/// 否则新增一条就可能让两条同时间的卡片互换位置，看起来像列表在乱跳。
Map<RecentGroup, List<Arrangement>> groupRecentArrangements(
  Iterable<Arrangement> items,
  DateTime now,
) {
  final Map<RecentGroup, List<Arrangement>> groups =
      <RecentGroup, List<Arrangement>>{
    for (final RecentGroup group in RecentGroup.values) group: <Arrangement>[],
  };

  for (final Arrangement a in items) {
    final ArrangementStatus status = arrangementStatusOf(a, now);
    if (status == ArrangementStatus.completed) {
      groups[RecentGroup.completed]!.add(a);
      continue;
    }
    if (status == ArrangementStatus.overdue) {
      groups[RecentGroup.overdue]!.add(a);
      continue;
    }
    final DateTime? due = a.dueAt;
    if (due == null) {
      // 没定时间的安排永远不会「过期」，也不该混进「接下来」——
      // 它连"哪天做"都还没定。
      groups[RecentGroup.noDue]!.add(a);
      continue;
    }
    if (AppDateUtils.isSameDay(due, now)) {
      groups[RecentGroup.today]!.add(a);
    } else {
      groups[RecentGroup.upcoming]!.add(a);
    }
  }

  for (final List<Arrangement> bucket in groups.values) {
    bucket.sort(compareArrangementsByTime);
  }
  return groups;
}

/// 组头文字。
///
/// 逾期组的措辞跟着组内实际类型走（全任务「已逾期」/ 全考试与个人「已过期」/
/// 混排「已逾期／已过期」），其余组用枚举上的固定名。
String recentGroupLabel(RecentGroup group, List<Arrangement> bucket) =>
    group == RecentGroup.overdue ? overdueGroupLabel(bucket) : group.label;

/// 组内排序：按时间升序，没设时间的排最后，同时间按标题。
int compareArrangementsByTime(Arrangement a, Arrangement b) {
  final DateTime? da = a.dueAt;
  final DateTime? db = b.dueAt;
  if (da == null && db == null) {
    return a.displayTitle.compareTo(b.displayTitle);
  }
  if (da == null) {
    return 1;
  }
  if (db == null) {
    return -1;
  }
  final int byDue = da.compareTo(db);
  return byDue != 0 ? byDue : a.displayTitle.compareTo(b.displayTitle);
}

/// 今日进度：三类安排一起算。
///
/// 「今天」的判据是 `dueAt` 落在今天（任务看截止时刻，考试与个人安排看
/// 开始时刻）。没设时间的安排不进进度——它们不在今天的日程里，
/// 算进分母会让「今天的完成率」永远到不了 100%。
///
/// [overdue] 是 [pending] 的子集（今天的安排里已经过了时刻的那几条），
/// 不是额外相加。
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
