import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 日历里**非任务派生**的那部分事件的种子：考试、个人安排、学习计划。
///
/// 任务事件的种子不在这里：它们由 `DemoTaskStore` 的演示任务派生，
/// 保证「任务页看到的」和「日历上看到的」是同一条数据，不会各说各话。
class CalendarSeedData {
  const CalendarSeedData._();

  static List<CalendarEvent> items([DateTime? now]) {
    final DateTime base = AppDateUtils.dateOnly(now ?? AppClock.now());
    DateTime day(int offset) => base.add(Duration(days: offset));

    return <CalendarEvent>[
      // ---------- 考试（橙） ----------
      CalendarEvent(
        id: 'exam-001',
        title: '高等数学第 3 章随堂测验',
        date: day(0),
        startLabel: '08:00',
        endLabel: '09:50',
        type: EventType.exam,
        location: '博雅楼 A203',
        note: '闭卷，考到微分中值定理',
      ),
      CalendarEvent(
        id: 'exam-002',
        title: '英语四级模拟考',
        date: day(1),
        startLabel: '09:00',
        endLabel: '11:20',
        type: EventType.exam,
        location: '教三楼 401',
      ),
      CalendarEvent(
        id: 'exam-003',
        title: '线性代数期中考试',
        date: day(3),
        startLabel: '14:00',
        endLabel: '16:00',
        type: EventType.exam,
        location: '教二楼 210',
      ),
      CalendarEvent(
        id: 'exam-004',
        title: 'C 语言课程设计答辩',
        date: day(5),
        startLabel: '10:00',
        endLabel: '11:30',
        type: EventType.exam,
        location: '计算机楼 B108',
        note: '按课程设计的考核处理，不单独建课程',
      ),

      // ---------- 个人安排（绿） ----------
      CalendarEvent(
        id: 'personal-001',
        title: '班会',
        date: day(-2),
        startLabel: '16:00',
        endLabel: '17:00',
        type: EventType.personal,
        location: '学院报告厅',
      ),
      CalendarEvent(
        id: 'personal-002',
        title: '社团例会',
        date: day(1),
        startLabel: '19:00',
        endLabel: '20:30',
        type: EventType.personal,
        location: '大学生活动中心 302',
      ),
      CalendarEvent(
        id: 'personal-003',
        title: '校医院体检',
        date: day(4),
        startLabel: '08:30',
        endLabel: '10:00',
        type: EventType.personal,
        location: '校医院',
        note: '空腹，带校园卡',
      ),

      // ---------- 学习计划（紫） ----------
      CalendarEvent(
        id: 'study-001',
        title: '高数第 4 章复习',
        date: day(0),
        startLabel: '20:00',
        endLabel: '21:30',
        type: EventType.study,
        note: '按期中考试范围整理错题',
        // AI 给的**建议**，用户还没点「确认加入」。周视图用虚线边框区分。
        isAiSuggested: true,
      ),
      CalendarEvent(
        id: 'study-002',
        title: '英语听力训练',
        date: day(2),
        startLabel: '07:30',
        endLabel: '08:00',
        type: EventType.study,
        note: '真题 Section A，两遍',
      ),
      CalendarEvent(
        id: 'study-003',
        title: '电路分析错题复盘',
        date: day(2),
        startLabel: '15:00',
        endLabel: '16:30',
        type: EventType.study,
        isAiSuggested: true,
      ),
    ];
  }
}
