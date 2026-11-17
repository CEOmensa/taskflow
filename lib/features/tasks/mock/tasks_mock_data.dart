import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../shared/models/message_origin.dart';
import '../../../shared/models/task_item.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 仅用于项目一的界面展示，**不是真实任务数据**，不持久化、不写入数据库。
/// 后续任务模块接入时，删除本文件并改用 data/domain/application 层提供数据。
/// 日期以 [now] 为基准相对生成，避免写死日期导致几天后全部变成逾期。
///
/// **只有三条带 `origin`**（task-001 / 005 / 006）：它们代表「由收集箱消息
/// 生成的任务」，用来演示任务卡片与详情上的来源行。其余六条 `origin` 为空，
/// 代表手动创建的任务——界面上**不会**出现任何来源，这是刻意的对照组。
class TasksMockData {
  const TasksMockData._();

  static List<TaskItem> items([DateTime? now]) {
    final DateTime base = AppDateUtils.dateOnly(now ?? AppClock.now());
    DateTime at(int dayOffset, int hour, [int minute = 0]) =>
        base.add(Duration(days: dayOffset, hours: hour, minutes: minute));

    return <TaskItem>[
      TaskItem(
        id: 'task-001',
        title: '高等数学第 3 章习题',
        dueAt: at(0, 23, 59),
        priority: TaskPriority.high,
        category: TaskCategory.homework,
        // 与消息 msg-002 是同一份来源：群聊、群名、发送人都对得上，
        // 用来验证「消息栏和任务栏显示一致」。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '2024级高数A班学习交流群',
          sender: '李静',
        ),
        note: '教材 P78 第 1、4、7 题，需写出完整推导。',
      ),
      TaskItem(
        id: 'task-002',
        title: '电路分析实验报告',
        dueAt: at(1, 20),
        priority: TaskPriority.high,
        category: TaskCategory.labReport,
        note: '叠加原理验证实验，附数据表格与误差分析。',
      ),
      TaskItem(
        id: 'task-003',
        title: '英语四级词汇 List 5',
        dueAt: at(0, 21, 30),
        priority: TaskPriority.medium,
        category: TaskCategory.personal,
      ),
      TaskItem(
        id: 'task-004',
        title: '线性代数期中考复习',
        dueAt: at(3, 18),
        priority: TaskPriority.high,
        category: TaskCategory.examReview,
        note: '重点：矩阵的秩、特征值与特征向量。',
      ),
      TaskItem(
        id: 'task-005',
        title: 'C 语言课程设计选题上报',
        dueAt: at(0, 10),
        priority: TaskPriority.medium,
        category: TaskCategory.homework,
        isCompleted: true,
        // 已完成的任务仍然保留来源：勾选不该把「这条任务从哪来」弄丢。
        origin: const MessageOrigin(
          app: MessageSource.campus,
          type: MessageSourceType.other,
          sender: '教务处',
        ),
      ),
      TaskItem(
        id: 'task-006',
        title: '提交社团活动报名表',
        dueAt: at(-1, 17),
        priority: TaskPriority.low,
        category: TaskCategory.personal,
        // 已逾期 + 有来源：验证卡片在逾期红色文案旁边仍能正常排下来源行。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '社团部长群',
          sender: '王宇',
        ),
      ),
      TaskItem(
        id: 'task-007',
        title: '大学物理预习笔记',
        dueAt: at(2, 22),
        priority: TaskPriority.low,
        category: TaskCategory.homework,
      ),
      TaskItem(
        id: 'task-008',
        title: '体育理论作业',
        dueAt: at(5, 12),
        priority: TaskPriority.medium,
        category: TaskCategory.homework,
      ),
      TaskItem(
        id: 'task-009',
        title: '整理高数错题本',
        dueAt: at(0, 8, 30),
        priority: TaskPriority.low,
        category: TaskCategory.personal,
        isCompleted: true,
      ),
    ];
  }
}
