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
  });

  final String id;
  final String title;
  final String subtitle;
  final String timeLabel;
  final HighlightKind kind;
}
