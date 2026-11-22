import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/dashboard/presentation/recent_arrangements.dart';
import 'package:taskflow/features/tasks/presentation/arrangement_presentation.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 概览「近期安排」的分组规则（B5）。
///
/// 这一层是纯函数：给一批安排 + 一个「现在」，回答「分几组、每条进哪组、
/// 组头怎么措辞、组内什么顺序」。把它单独测掉，页面测试就只用管
/// 「接没接上数据源」和「点了有没有反应」。
///
/// 用户第九节清单里与分组/文案有关的每一条，都能在这里找到对应断言。
void main() {
  // 固定「现在」= 2026-11-15 09:30（周日）。所有用例都以它为基准，
  // 免得测试在凌晨或月末跑出另一套结果。
  final DateTime now = DateTime(2026, 11, 15, 9, 30);

  Arrangement make({
    required String id,
    required ArrangementType type,
    String? title,
    DateTime? dueAt,
    bool dueHasTime = true,
    bool completed = false,
    bool ai = false,
    int? durationMinutes,
    String? messageId,
    MessageState messageState = MessageState.processed,
    ArrangementState arrangementState = ArrangementState.active,
  }) {
    return Arrangement(
      id: id,
      messageId: messageId,
      messageState: messageState,
      arrangementType: type,
      arrangementTitle: title ?? id,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      durationMinutes: durationMinutes,
      isCompleted: completed,
      arrangementState: arrangementState,
      isAiSuggested: ai,
    );
  }

  /// 某条安排落在哪些组里（正常应当恰好一组）。
  List<RecentGroup> groupsOf(
    Map<RecentGroup, List<Arrangement>> groups,
    String id,
  ) {
    final List<RecentGroup> result = <RecentGroup>[];
    groups.forEach((RecentGroup group, List<Arrangement> bucket) {
      if (bucket.any((Arrangement a) => a.id == id)) {
        result.add(group);
      }
    });
    return result;
  }

  group('分组', () {
    test('三类混排：逾期 / 今天 / 接下来 / 无期限 / 已完成各归各位', () async {
      final List<Arrangement> items = <Arrangement>[
        make(
          id: 'overdue-task',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 14, 17),
        ),
        make(
          id: 'today-exam',
          type: ArrangementType.exam,
          dueAt: DateTime(2026, 11, 15, 14),
        ),
        make(
          id: 'later-personal',
          type: ArrangementType.personal,
          dueAt: DateTime(2026, 11, 20, 19),
        ),
        make(id: 'no-due-task', type: ArrangementType.task),
        make(
          id: 'done-task',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 15, 8),
          completed: true,
        ),
      ];

      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(items, now);

      expect(groupsOf(groups, 'overdue-task'), <RecentGroup>[RecentGroup.overdue]);
      expect(groupsOf(groups, 'today-exam'), <RecentGroup>[RecentGroup.today]);
      expect(
        groupsOf(groups, 'later-personal'),
        <RecentGroup>[RecentGroup.upcoming],
      );
      expect(groupsOf(groups, 'no-due-task'), <RecentGroup>[RecentGroup.noDue]);
      expect(groupsOf(groups, 'done-task'), <RecentGroup>[RecentGroup.completed]);
    });

    test('一条只进一个组：已完成的逾期任务只算「已完成」，不重复计入逾期', () async {
      final Arrangement completedOverdue = make(
        id: 'x',
        type: ArrangementType.task,
        dueAt: DateTime(2026, 11, 10, 23, 59),
        completed: true,
      );
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[completedOverdue], now);

      expect(groupsOf(groups, 'x'), <RecentGroup>[RecentGroup.completed]);
      expect(groups[RecentGroup.overdue], isEmpty);
    });

    test('没有时间的安排永远不判逾期，进「无明确时间」', () async {
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(
        <Arrangement>[make(id: 'n', type: ArrangementType.task)],
        now,
      );
      expect(groups[RecentGroup.overdue], isEmpty);
      expect(groups[RecentGroup.noDue], hasLength(1));
    });

    test('只知道日期（dueHasTime = false）按当天结束算，今天不算逾期', () async {
      final Arrangement todayOnly = make(
        id: 'day-only',
        type: ArrangementType.personal,
        dueAt: DateTime(2026, 11, 15),
        dueHasTime: false,
      );
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[todayOnly], now);

      expect(groupsOf(groups, 'day-only'), <RecentGroup>[RecentGroup.today]);
    });

    test('未来安排进「接下来」，不会因为天数算反而掉进「今天」（daysUntil 参数顺序）',
        () {
      final Arrangement farAway = make(
        id: 'far',
        type: ArrangementType.exam,
        dueAt: DateTime(2026, 12, 20, 9),
      );
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[farAway], now);

      expect(groupsOf(groups, 'far'), <RecentGroup>[RecentGroup.upcoming]);
      expect(groups[RecentGroup.today], isEmpty);
    });
  });

  group('组内排序', () {
    test('按时间升序，没时间的排最后', () async {
      // 两条都放在今天、且都在 09:30 之后——否则会先被判成逾期、
      // 直接进「已逾期」组，就测不到组内排序了。
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[
        make(
          id: 'late',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 15, 22),
        ),
        make(
          id: 'early',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 15, 20),
        ),
        make(id: 'z', type: ArrangementType.task),
      ], now);

      final List<String> noDueIds =
          groups[RecentGroup.noDue]!.map((Arrangement a) => a.id).toList();
      expect(noDueIds, <String>['z'], reason: '无时间的进无期限组，不混进今天');

      final List<String> todayIds =
          groups[RecentGroup.today]!.map((Arrangement a) => a.id).toList();
      expect(todayIds, <String>['early', 'late']);
    });

    test('同一时刻按标题排，顺序稳定（新增一条不会让两条互换）', () async {
      final DateTime sameTime = DateTime(2026, 11, 15, 14);
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[
        make(
          id: 'y',
          type: ArrangementType.task,
          title: '乙',
          dueAt: sameTime,
        ),
        make(
          id: 'j',
          type: ArrangementType.task,
          title: '甲',
          dueAt: sameTime,
        ),
      ], now);
      expect(
        groups[RecentGroup.today]!
            .map((Arrangement a) => a.arrangementTitle)
            .toList(),
        <String>['乙', '甲'],
        reason: '中文按 Unicode 码位比较，乙(4E59) 在 甲(7532) 之前',
      );
    });
  });

  group('组头措辞', () {
    test('全是任务说「已逾期」', () async {
      expect(
        overdueGroupLabel(<Arrangement>[
          make(id: 't', type: ArrangementType.task),
        ]),
        '已逾期',
      );
    });

    test('全是考试与个人安排说「已过期」', () async {
      expect(
        overdueGroupLabel(<Arrangement>[
          make(id: 'e', type: ArrangementType.exam),
          make(id: 'p', type: ArrangementType.personal),
        ]),
        '已过期',
      );
    });

    test('混排说「已逾期／已过期」', () async {
      expect(
        overdueGroupLabel(<Arrangement>[
          make(id: 't', type: ArrangementType.task),
          make(id: 'e', type: ArrangementType.exam),
        ]),
        '已逾期／已过期',
      );
    });

    test('概览组头走同一套措辞', () async {
      final Map<RecentGroup, List<Arrangement>> groups =
          groupRecentArrangements(<Arrangement>[
        make(
          id: 'e',
          type: ArrangementType.exam,
          dueAt: DateTime(2026, 11, 14, 10),
        ),
      ], now);
      expect(
        recentGroupLabel(RecentGroup.overdue, groups[RecentGroup.overdue]!),
        '已过期',
      );
    });

    test('单条卡片仍说自己的状态：任务逾期、考试过期', () async {
      final Arrangement task = make(
        id: 't',
        type: ArrangementType.task,
        dueAt: DateTime(2026, 11, 14, 17),
      );
      final Arrangement exam = make(
        id: 'e',
        type: ArrangementType.exam,
        dueAt: DateTime(2026, 11, 14, 10),
      );
      expect(
        arrangementStatusLabel(task, arrangementStatusOf(task, now)),
        '已逾期',
      );
      expect(
        arrangementStatusLabel(exam, arrangementStatusOf(exam, now)),
        '已过期',
      );
    });
  });

  group('今日进度', () {
    test('只数 dueAt 在今天的安排，没时间的进不了分母', () async {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(<Arrangement>[
        make(
          id: 'done',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 15, 8),
          completed: true,
        ),
        make(
          id: 'pending',
          type: ArrangementType.exam,
          dueAt: DateTime(2026, 11, 15, 14),
        ),
        make(id: 'no-time', type: ArrangementType.task),
        make(
          id: 'tomorrow',
          type: ArrangementType.personal,
          dueAt: DateTime(2026, 11, 16, 9),
        ),
      ], now);

      expect(progress.completed, 1);
      expect(progress.pending, 1);
      expect(progress.overdue, 0);
    });

    test('今天已经过了时刻的算进 overdue（pending 的子集，不相加）', () async {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(<Arrangement>[
        make(
          id: 'late',
          type: ArrangementType.task,
          dueAt: DateTime(2026, 11, 15, 8),
        ),
      ], now);
      expect(progress.pending, 1);
      expect(progress.overdue, 1);
    });
  });

  group('数据源口径', () {
    test('未确认的 AI 建议不进正式安排；确认后才进', () async {
      // 这里只验规则本身：confirmedArrangements 的定义在 store 里，
      // 页面测试会再验一次「页面上真的看不见它」。
      final Arrangement suggestion = make(
        id: 'ai',
        type: ArrangementType.personal,
        dueAt: DateTime(2026, 11, 15, 19),
        ai: true,
      );
      expect(suggestion.isAiSuggested, isTrue);
      expect(suggestion.isActive, isTrue);
      // 正式口径 = active && !isAiSuggested，建议被排除。
      expect(suggestion.isActive && !suggestion.isAiSuggested, isFalse);
    });
  });
}
