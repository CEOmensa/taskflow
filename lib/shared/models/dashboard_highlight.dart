/// 首页「重要事项」条目类型，决定颜色与标签。
enum HighlightKind {
  dueSoon('即将截止'),
  reminder('今日提醒'),
  overdue('已逾期');

  const HighlightKind(this.label);

  final String label;
}

/// 首页重要事项展示模型。
class DashboardHighlight {
  const DashboardHighlight({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.timeLabel,
    required this.kind,
    this.taskId,
    this.eventId,
  });

  final String id;
  final String title;
  final String subtitle;
  final String timeLabel;
  final HighlightKind kind;

  /// 对应的任务 id（任务类事项才有）。
  ///
  /// 加这个字段是为了**点一下就能进详情**：原来点任何一张卡片都只是切到
  /// 任务 Tab，用户还得自己在列表里找那条——列表长了根本找不到。
  ///
  /// 不直接复用 [id]：那是展示用的复合 id（`hl-<任务id>`），
  /// 拿它去数据源里查会查不到，而靠字符串裁剪 id 又太脆。
  final String? taskId;

  /// 对应的日历事件 id（考试 / 个人安排 / 学习计划才有）。
  final String? eventId;
}
