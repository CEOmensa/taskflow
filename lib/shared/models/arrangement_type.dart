/// **全应用只有这三类安排**（V2.7 用户定稿，B6 收口）。
///
/// ## 为什么单独一个文件
///
/// B6 之前它住在 `arrangement.dart` 里，而日历的 `calendar_event.dart`
/// 要用它 → 两个模型文件互相 import。把枚举挪出来，依赖方向就变成
/// 「日历事件 → 类型」，不再有环。
///
/// ## 第四类去哪了
///
/// V2.1 曾有四类，多一个「学习计划」（紫），专指 AI 生成的复习块。
/// V2.7 起删除：AI 推荐的学习内容也是**任务**或**考试**，只是「还没被确认」。
/// 也就是说「AI 建议」是**状态**，不是**类型**——把状态当类型，就会出现
/// 「同一件事既是学习计划又是任务」的两份记录，以及「确认之后类型变了、
/// 日历颜色跟着跳」这类只能在数据层解释的怪事。
///
/// 现在的分工：
/// - 类型：[ArrangementType]（三类，决定颜色与标签）；
/// - 建议状态：`Arrangement.isAiSuggested`（决定虚线边框与「待确认」）。
enum ArrangementType {
  exam('考试'),
  task('任务'),
  personal('个人安排');

  const ArrangementType(this.label);

  final String label;

  /// 投影到日历时，块的起点是「开始时刻」还是「截止时刻」。
  ///
  /// 只有任务有截止语义（考试与个人安排是被占住的一段）。
  bool get isDeadlineBased => this == ArrangementType.task;
}
