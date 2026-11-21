import '../../core/utils/app_clock.dart';
import '../../core/utils/date_utils.dart';
import 'message_origin.dart';

/// 任务优先级。
///
/// **V2.5 起界面不再展示，也不再让用户选择**（用户要求「全应用移除优先级
/// 展示与操作」）。枚举与字段保留只为兼容旧数据：`TaskItem.priority` 仍然
/// 有值、仍然会跟着 `copyWith` 走，但没有任何页面读它来决定颜色、文字或
/// 排序。将来若恢复「优先级」，数据是齐的，不用迁移。
enum TaskPriority {
  high('高', 3),
  medium('中', 2),
  low('低', 1);

  const TaskPriority(this.label, this.weight);

  final String label;
  final int weight;
}

/// 任务分类。
///
/// 这些是**任务的细分标签**，不是日历上的展示分类——日历上的类型是
/// 考试 / 任务 / 个人安排三类（见 `ArrangementType`）。第十一轮删掉了 `course('课程任务')`：课程不是
/// TaskFlow 收集与管理的独立范围，一门课的作业、复习、实验各自有更准确的
/// 标签，多一个「课程任务」只会让人不知道该选哪个。
///
/// `personal('个人计划')` 保留：用户管理个人事务的能力不能因为日历少了一类
/// 就跟着消失，个人事务在这里当作普通任务的一个标签继续存在。
///
/// **V2.5 起分类同样从界面退役**：筛选栏、添加面板里的选择、任务卡与详情页
/// 的标签全部删除。枚举与字段继续存在，是为了让旧数据不丢、让
/// `ConvertToTaskSheet.guessCategory()` 这类自动归类逻辑仍有地方写值；
/// 界面上不会再出现「作业 / 考试复习 / 实验报告 / 个人计划」这些字样。
enum TaskCategory {
  homework('作业'),
  examReview('考试复习'),
  labReport('实验报告'),
  personal('个人计划');

  const TaskCategory(this.label);

  final String label;
}

/// 任务展示状态，由截止时间和完成标记派生，不落库。
enum TaskStatus { pending, completed, overdue }

/// 任务实体（项目一仅用于 UI 演示，不含持久化逻辑）。
class TaskItem {
  const TaskItem({
    required this.id,
    required this.title,
    this.dueAt,
    this.dueHasTime = true,
    this.priority = TaskPriority.medium,
    this.category = TaskCategory.personal,
    this.isCompleted = false,
    this.note = '',
    this.startAt,
    this.durationMinutes,
    this.origin,
  });

  final String id;
  final String title;

  /// 截止时间。**可以为空**：用户只输入任务名时不应该被塞一个他没设过的时间。
  ///
  /// 空值语义是「未设置截止时间」，这类任务：
  /// - 永远不会判定为逾期（没有截止时间就谈不上逾期）；
  /// - 不计入「今日」筛选与今日统计；
  /// - 在任务页归入「接下来」，显示「未设置截止时间」。
  final DateTime? dueAt;

  /// [dueAt] 是否精确到分钟。
  ///
  /// `false` 表示「只知道哪一天，不知道几点」——例如从收集箱消息里识别出来
  /// 的「明天交作业」。这类任务的 [dueAt] 存当天 00:00，但：
  /// - 文案不显示时刻，也不会补一个 `23:59`；
  /// - 逾期按**日期**判断，当天零点不会被误判成逾期。
  final bool dueHasTime;

  /// 优先级。**只存数据，界面不再展示、不再让用户选择**（V2.5 起）。
  ///
  /// 所有界面都不再读它：卡片没有色条、详情没有标签、没有筛选和排序。
  /// 保留字段是为了旧数据与 `copyWith` 不丢值，不做迁移。
  final TaskPriority priority;

  /// 分类。**只存数据，界面不再展示**（V2.5 起）。
  ///
  /// 保留它的唯一理由是「旧数据不丢」：种子数据、消息转任务时的自动归类
  /// 仍会写入，将来若要恢复分类视图，不需要做数据迁移。
  final TaskCategory category;
  final bool isCompleted;
  final String note;

  /// 计划开始时刻（可空）。
  ///
  /// 加这个字段是为了让任务能落到日历的**时间轴**上：只有截止时间的话，
  /// 周视图里只能画一个「点」，画不出「14:00-16:00 写实验报告」这种块。
  /// 空值表示用户没指定开始时间，日历上按「截止点」处理。
  final DateTime? startAt;

  /// 预计耗时（分钟，可空）。
  ///
  /// 快速添加面板里选的「预计耗时」写进这里。它只影响日历时间块的**高度**，
  /// 不参与逾期判断——一个任务拖了三天才做完，不代表它「逾期三天」。
  final int? durationMinutes;

  /// 这条任务是从哪条消息来的。
  ///
  /// - `null` = **手动创建**（快速添加、任务页输入框、AI 页新建）。这类任务
  ///   界面上**不显示任何来源**，因为确实没有来源——不是「来源未知」，
  ///   更不能根据任务名反推一个出来。
  /// - 非空 = 由收集箱消息转化而来，值与那条消息的 `InboxMessage.origin`
  ///   **是同一个对象**（转换时整块传过来，不做字段级搬运），所以消息栏和
  ///   任务栏看到的来源永远一致。
  ///
  /// 注意「非空但为空来源」是有意义的状态：消息本身来源就未知
  /// （老数据 / 转发文本），转成任务后仍然显示「来源未知」，
  /// 而不是伪装成手动任务。
  final MessageOrigin? origin;

  /// 是否带了来源字段（哪怕四个字段都为空，只要是「从消息来的」就算）。
  bool get hasOrigin => origin != null;

  /// 是否设置了截止时间。
  bool get hasDue => dueAt != null;

  /// 是否精确到分钟（只到日的截止时间见 [dueHasTime]）。
  bool get hasExactDueTime => dueAt != null && dueHasTime;

  /// 是否设置了计划开始时刻。
  bool get hasStart => startAt != null;

  /// 日历时间块应该在的位置（当天第几分钟）。没设开始时间时返回 null，
  /// 由日历按「截止点」或「全天」处理。
  int? get startMinutesOfDay {
    final DateTime? start = startAt ?? dueAt;
    if (start == null) {
      return null;
    }
    return start.hour * 60 + start.minute;
  }

  /// 演示阶段用：修改内存中的完成状态而不落库。
  ///
  /// 所有字段都用 `?? this.x` 兜底，所以勾选完成、改标题之后
  /// `origin` 会被原样带过去——不会出现「标记完成后来源就没了」。
  TaskItem copyWith({
    String? id,
    String? title,
    DateTime? dueAt,
    bool? dueHasTime,
    TaskPriority? priority,
    TaskCategory? category,
    bool? isCompleted,
    String? note,
    DateTime? startAt,
    int? durationMinutes,
    MessageOrigin? origin,
    bool clearDueAt = false,
  }) {
    return TaskItem(
      id: id ?? this.id,
      title: title ?? this.title,
      // clearDueAt 用来显式清空：仅靠 `dueAt ?? this.dueAt` 无法表达「置空」。
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      dueHasTime: clearDueAt ? true : (dueHasTime ?? this.dueHasTime),
      priority: priority ?? this.priority,
      category: category ?? this.category,
      isCompleted: isCompleted ?? this.isCompleted,
      note: note ?? this.note,
      startAt: clearDueAt ? null : (startAt ?? this.startAt),
      durationMinutes: durationMinutes ?? this.durationMinutes,
      origin: origin ?? this.origin,
    );
  }

  bool isToday(DateTime now) {
    final DateTime? due = dueAt;
    return due != null && AppDateUtils.isSameDay(due, now);
  }

  bool isOverdue(DateTime now) {
    final DateTime? due = dueAt;
    if (isCompleted || due == null) {
      return false;
    }
    if (!dueHasTime) {
      // 只知道日期时按「这一天的结束」算，否则今天到期的任务一过零点就变红。
      return AppDateUtils.dateOnly(due)
          .isBefore(AppDateUtils.dateOnly(now));
    }
    return due.isBefore(now);
  }

  TaskStatus status(DateTime now) {
    if (isCompleted) {
      return TaskStatus.completed;
    }
    return isOverdue(now) ? TaskStatus.overdue : TaskStatus.pending;
  }

  /// 截止时间文案。没设时间时给一句人话，不显示 `null` 或伪造时间。
  ///
  /// 只有日期时用「明天（全天）」这种写法，不补 `00:00` / `23:59`：
  /// 用户看到的具体时刻必须来自用户自己选择或消息原文。
  String get dueLabel => dueLabelAt(AppClock.now());

  /// 指定「当前时间」的截止时间文案。
  ///
  /// 卡片、详情页都从列表拿到同一个 `now`，统一走这里，避免有的地方显示
  /// 「明天 17:00」、有的地方显示「11月16日 00:00」这种只到日的任务。
  String dueLabelAt(DateTime now) {
    final DateTime? due = dueAt;
    if (due == null) {
      return '未设置截止时间';
    }
    if (!dueHasTime) {
      return '${AppDateUtils.dayOnlyLabel(due, now)}（全天）';
    }
    return AppDateUtils.relativeLabel(due, now);
  }

  /// 预计耗时的中文文案；没设置（或不是正数）时返回 `null`。
  ///
  /// 返回 `null` 而不是 `''` 是给界面用的信号：任务卡片和详情页据此决定
  /// **整块不出现**，而不是渲染一个空的「预计耗时：」。
  String? get durationLabel => formatDuration(durationMinutes);

  /// 分钟数 → 中文时长（`45 分钟` / `1 小时` / `1 小时 30 分`）。
  ///
  /// 面板里的耗时胶囊、任务卡片的时间行、详情页的「预计耗时」都走这里，
  /// 否则同一个 90 分钟会出现「1.5 小时」「90 分钟」「1 小时 30 分」三种写法。
  static String? formatDuration(int? minutes) {
    if (minutes == null || minutes <= 0) {
      return null;
    }
    if (minutes < 60) {
      return '$minutes 分钟';
    }
    final int hours = minutes ~/ 60;
    final int rest = minutes % 60;
    return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分';
  }
}
