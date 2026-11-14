import '../../../core/utils/date_utils.dart';
import '../../../shared/models/calendar_event.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 项目一不实现真实日历业务引擎，这些事件仅用于验证月份切换、
/// 日期选中与空状态的 UI 表现，不持久化。
class CalendarMockData {
  const CalendarMockData._();

  static List<CalendarEvent> items([DateTime? now]) {
    final DateTime base = AppDateUtils.dateOnly(now ?? DateTime.now());
    DateTime day(int offset) => base.add(Duration(days: offset));

    return <CalendarEvent>[
      CalendarEvent(
        id: 'event-001',
        title: '高等数学',
        date: day(0),
        startLabel: '08:00',
        endLabel: '09:50',
        type: EventType.course,
        location: '博雅楼 A203',
        note: '第 3 章：微分中值定理',
      ),
      CalendarEvent(
        id: 'event-002',
        title: '电路分析实验',
        date: day(0),
        startLabel: '14:00',
        endLabel: '16:30',
        type: EventType.course,
        location: '电工电子实验中心 305',
        note: '带实验指导书与记录本',
      ),
      CalendarEvent(
        id: 'event-003',
        title: '提交高数习题',
        date: day(0),
        startLabel: '23:59',
        type: EventType.task,
        note: '作业截止',
      ),
      CalendarEvent(
        id: 'event-004',
        title: '英语四级模拟考',
        date: day(1),
        startLabel: '09:00',
        endLabel: '11:20',
        type: EventType.exam,
        location: '教三楼 401',
      ),
      CalendarEvent(
        id: 'event-005',
        title: '实验报告讨论',
        date: day(2),
        startLabel: '19:30',
        type: EventType.personal,
        location: '图书馆研讨间 2',
      ),
      CalendarEvent(
        id: 'event-006',
        title: '线性代数期中考试',
        date: day(3),
        startLabel: '14:00',
        endLabel: '16:00',
        type: EventType.exam,
        location: '教二楼 210',
      ),
      CalendarEvent(
        id: 'event-007',
        title: 'C 语言课程设计答辩',
        date: day(5),
        startLabel: '10:00',
        type: EventType.course,
        location: '计算机楼 B108',
      ),
      CalendarEvent(
        id: 'event-008',
        title: '班会',
        date: day(-2),
        startLabel: '16:00',
        type: EventType.personal,
        location: '学院报告厅',
      ),
    ];
  }
}
