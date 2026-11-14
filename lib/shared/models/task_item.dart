import '../../core/utils/date_utils.dart';

/// 任务优先级。
enum TaskPriority {
  high('高', 3),
  medium('中', 2),
  low('低', 1);

  const TaskPriority(this.label, this.weight);

  final String label;
  final int weight;
}

/// 任务分类（与任务页筛选栏一致）。
enum TaskCategory {
  homework('作业'),
  examReview('考试复习'),
  labReport('实验报告'),
  course('课程任务'),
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
    required this.dueAt,
    required this.priority,
    required this.category,
    this.isCompleted = false,
    this.note = '',
  });

  final String id;
  final String title;
  final DateTime dueAt;
  final TaskPriority priority;
  final TaskCategory category;
  final bool isCompleted;
  final String note;

  bool isToday(DateTime now) => AppDateUtils.isSameDay(dueAt, now);

  bool isOverdue(DateTime now) => !isCompleted && dueAt.isBefore(now);

  TaskStatus status(DateTime now) {
    if (isCompleted) {
      return TaskStatus.completed;
    }
    return isOverdue(now) ? TaskStatus.overdue : TaskStatus.pending;
  }

  String get dueLabel => AppDateUtils.relativeLabel(dueAt, DateTime.now());

  String get categoryLabel => category.label;

  String get priorityLabel => '${priority.label}优先级';
}
