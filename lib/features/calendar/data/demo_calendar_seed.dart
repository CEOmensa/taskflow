import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../shared/models/arrangement.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 日历里**非消息、非清单**的那部分种子：考试与个人安排，外加两条
/// AI 建议的任务。
///
/// ## B6：第四类「学习计划」已经不存在
///
/// 以前这里有三个 `EventType.study` 的紫色块，其中两条是「AI 建议、待确认」。
/// 现在它们按内容迁移成**任务**（复习、听力训练、错题复盘都是要做完的事），
/// 未确认的那两条保留 `isAiSuggested: true`——
///
/// > 「AI 建议」是**状态**，不是第四种类型。块上仍然写「任务」，
/// > 只是多一圈虚线和「待确认」。
///
/// ## 为什么直接产出 [Arrangement] 而不是 `CalendarEvent`
///
/// 日历事件是**只读投影**（时、分、长度都拆成了字符串）。用它当种子，
/// 就得在写入时反推 `dueAt`／`startAt`／`duration`——「20:00-21:30」反推成
/// 「截止 21:30、耗时 90 分钟」，一个字段猜错，块的位置就整体平移。
/// 种子是数据，直接写数据。
class CalendarSeedData {
  const CalendarSeedData._();

  static List<Arrangement> items([DateTime? now]) {
    final DateTime base = AppDateUtils.dateOnly(now ?? AppClock.now());
    DateTime day(int offset) => base.add(Duration(days: offset));
    DateTime at(DateTime d, int hour, int minute) =>
        DateTime(d.year, d.month, d.day, hour, minute);

    /// 一段被占住的时间：考试 / 个人安排直接用这个（dueAt = 开始时刻）。
    Arrangement block({
      required String id,
      required String title,
      required ArrangementType type,
      required DateTime start,
      required DateTime end,
      String location = '',
      String note = '',
    }) {
      return Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementType: type,
        arrangementTitle: title,
        dueAt: start,
        durationMinutes: end.difference(start).inMinutes,
        arrangementState: ArrangementState.active,
        location: location,
        note: note,
      );
    }

    /// 一条要做完的任务：`startAt` 是计划开始，`dueAt` 是截止。
    ///
    /// 两者都写，块的位置才不会漂：只写截止时，日历会按「截止 − 耗时」
    /// 反推起点，那对「晚上 8 点开始复习」是碰巧对，对「7:30 听听力」也碰巧对，
    /// 但只要有人改了耗时，块就跟着动——而用户改的是「要做多久」，不是「几点开始」。
    Arrangement task({
      required String id,
      required String title,
      required DateTime start,
      required DateTime end,
      bool isAiSuggested = false,
      String note = '',
    }) {
      return Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: title,
        startAt: start,
        dueAt: end,
        durationMinutes: end.difference(start).inMinutes,
        arrangementState: ArrangementState.active,
        note: note,
        isAiSuggested: isAiSuggested,
      );
    }

    return <Arrangement>[
      // ---------- 考试（橙） ----------
      block(
        id: 'exam-001',
        title: '高等数学第 3 章随堂测验',
        type: ArrangementType.exam,
        start: at(day(0), 8, 0),
        end: at(day(0), 9, 50),
        location: '博雅楼 A203',
        note: '闭卷，考到微分中值定理',
      ),
      block(
        id: 'exam-002',
        title: '英语四级模拟考',
        type: ArrangementType.exam,
        start: at(day(1), 9, 0),
        end: at(day(1), 11, 20),
        location: '教三楼 401',
      ),
      block(
        id: 'exam-003',
        title: '线性代数期中考试',
        type: ArrangementType.exam,
        start: at(day(3), 14, 0),
        end: at(day(3), 16, 0),
        location: '教二楼 210',
      ),
      block(
        id: 'exam-004',
        title: 'C 语言课程设计答辩',
        type: ArrangementType.exam,
        start: at(day(5), 10, 0),
        end: at(day(5), 11, 30),
        location: '计算机楼 B108',
        note: '按课程设计的考核处理，不单独建课程',
      ),

      // ---------- 个人安排（绿） ----------
      block(
        id: 'personal-001',
        title: '班会',
        type: ArrangementType.personal,
        start: at(day(-2), 16, 0),
        end: at(day(-2), 17, 0),
        location: '学院报告厅',
      ),
      block(
        id: 'personal-002',
        title: '社团例会',
        type: ArrangementType.personal,
        start: at(day(1), 19, 0),
        end: at(day(1), 20, 30),
        location: '大学生活动中心 302',
      ),
      block(
        id: 'personal-003',
        title: '校医院体检',
        type: ArrangementType.personal,
        start: at(day(4), 8, 30),
        end: at(day(4), 10, 0),
        location: '校医院',
        note: '空腹，带校园卡',
      ),

      // ---------- 原来的「学习计划」→ 任务 ----------
      // 两条未确认的 AI 建议：blocks 用虚线画，标签仍写「任务」。
      task(
        id: 'task-010',
        title: '高数第 4 章复习',
        start: at(day(0), 20, 0),
        end: at(day(0), 21, 30),
        note: '按期中考试范围整理错题',
        isAiSuggested: true,
      ),
      task(
        id: 'task-011',
        title: '英语听力训练',
        start: at(day(2), 7, 30),
        end: at(day(2), 8, 0),
        note: '真题 Section A，两遍',
      ),
      task(
        id: 'task-012',
        title: '电路分析错题复盘',
        start: at(day(2), 15, 0),
        end: at(day(2), 16, 30),
        isAiSuggested: true,
      ),
    ];
  }
}
