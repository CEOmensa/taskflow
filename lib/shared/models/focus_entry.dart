/// 概览「重点与今日安排」的分组。
///
/// 三组的顺序本身就是优先级，不是三个并列的筛选器：
/// 先把逾期的处理掉，再看今天，最后才是接下来几天要做准备的事。
/// 一条内容**只会落进一个组**——既逾期又属于今天的任务算逾期，
/// 否则同一件事会在两处出现，用户会以为是两件。
enum FocusGroup {
  overdue('已逾期'),
  today('今日'),
  soon('即将到来');

  const FocusGroup(this.label);

  final String label;
}

/// 一行「重点与今日安排」右侧的状态标签。
///
/// 任务用**状态**（逾期 / 今日截止 / 待完成），日历事件用**类型**
/// （考试 / 个人安排 / 学习计划）——事件没有「完成」这个概念，硬给它编一个
/// 状态只会误导用户。这个差异由模型层决定，组件只负责上色。
///
/// **没有「已完成」这一档**：已完成的任务根本不进这一块（2026-11-18 用户定），
/// 板块只回答「还有什么要处理」。留着这个值只会让人以为某条路径还会产出它。
enum FocusStatus {
  overdue('已逾期'),
  dueToday('今日截止'),
  pending('待完成'),
  exam('考试'),
  personal('个人安排'),
  study('学习计划'),
  studyPending('学习计划 · 待确认');

  const FocusStatus(this.label);

  final String label;
}

/// 概览页「重点与今日安排」的一条。
///
/// ## 为什么要这个模型，而不是把任务卡和事件卡直接拼在一起
///
/// 合并之前概览有三块：「重要事项」（横向大卡）、「今日学习安排」（横向大卡）、
/// 「今日待办」（竖向大卡）。三块各自一套组件、各自一段筛选逻辑，于是：
/// - 同一条任务可能同时出现在「重要事项」和「今日待办」里；
/// - 任务和它派生出的日历事件是**同一件事**，却分别出现在两块里；
/// - 用户想找「我现在该干什么」，得在三个区块之间来回扫。
///
/// 现在统一成一种行：一个标题、一个时间、一个状态、一个入口。
/// 详情入口指向哪边（任务详情页 / 事件详情面板）由 [taskId] / [eventId]
/// 决定，不在这里拼路由。
class FocusEntry {
  const FocusEntry({
    required this.id,
    required this.title,
    required this.timeLabel,
    required this.status,
    required this.group,
    this.taskId,
    this.eventId,
  });

  /// 稳定标识：`focus-task-<任务id>` / `focus-event-<事件id>`。
  ///
  /// 不复用 [taskId]：任务 id 与事件 id 分属两张表，将来插入别的来源
  /// （比如 AI 建议）时会撞号。
  final String id;

  final String title;

  /// 日期时间文案，例如「今天 21:30」「明天 08:00 - 09:50」。
  ///
  /// 由调用方按 [now] 算好再传进来，组件不自己调 `DateTime.now()`——
  /// 否则同一屏里两行可能按不同的「现在」算，出现「今天」和「昨天」并存。
  final String timeLabel;

  final FocusStatus status;
  final FocusGroup group;

  /// 对应任务 id。非空表示可以直接勾选完成、点开进任务详情页。
  final String? taskId;

  /// 对应日历事件 id（考试 / 个人安排 / 学习计划才有）。
  final String? eventId;

  /// 能不能就地勾选完成：只有任务能勾。
  ///
  /// 考试和个人安排是「被占住的时间」，没有做完没做完之分；
  /// 给它们画一个勾选圈，用户会以为点了能把它「完成掉」。
  bool get canToggle => taskId != null;
}
