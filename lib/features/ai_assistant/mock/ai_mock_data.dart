import '../../../core/utils/date_utils.dart';
import '../../../shared/models/arrangement_type.dart';
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/task_item.dart';
import '../../calendar/data/demo_calendar_store.dart';
import '../model/ai_chat_message.dart';

/// 一次模拟回复：文字 + 可选的一张结构化卡片。
class AiReply {
  const AiReply({required this.text, this.cardKind, this.card});

  final String text;
  final AiCardKind? cardKind;
  final Object? card;
}

/// ⚠️ 演示数据 + 规则回复（DEMO ONLY）
///
/// 这里**没有任何模型推理**：回复由关键词匹配 + 本地固定文案组成，
/// 统计数字全部现算自共享演示任务源与日历演示数据，不编造。
///
/// 为什么不做成"更像 AI"的随机文案：这个页面存在的意义是让用户看清
/// 「AI 助手会长什么样、能做什么」，而不是让人误以为模型已经跑起来了。
/// 页头因此常驻「演示模式 · 未加载本地模型」。
class AiMockData {
  const AiMockData._();

  /// 快捷指令（策划案 6.3-B）。
  static const List<String> quickCommands = <String>[
    '帮我安排今天',
    '分析本周效率',
    '查看近期考试',
    '整理未完成任务',
  ];

  /// 首次进入时的欢迎语。
  static AiChatMessage greeting(DateTime now, List<TaskItem> tasks) {
    final int pending = tasks.where((TaskItem t) => !t.isCompleted).length;
    return AiChatMessage(
      id: 'ai-greeting',
      role: AiRole.assistant,
      text: '我是 TaskFlow 的 AI 助手。当前是**演示模式**：'
          '本地模型尚未加载，下面的回复由预设规则生成，不会联网、也不会上传任何内容。\n'
          '现在你手上有 $pending 项未完成任务。可以直接点下面的快捷指令，'
          '也可以自己输入一句话试试。',
    );
  }

  /// 历史会话（演示占位，点开只有说明，没有真实记录）。
  static List<(String title, String timeLabel)> history(DateTime now) {
    return <(String, String)>[
      ('今天的学习安排', AppDateUtils.dayOnlyLabel(now, now)),
      ('本周效率复盘', '演示记录 · 2 天前'),
      ('高数期中复习计划', '演示记录 · 5 天前'),
    ];
  }

  /// 根据用户输入生成一条模拟回复。
  static AiReply reply({
    required String input,
    required DateTime now,
    required List<TaskItem> tasks,
    List<CalendarEvent>? events,
  }) {
    final String text = input.trim();
    // 默认读共享日历源：AI 的「近期考试」与日历上的考试必须是同一批。
    // 只读**正式**安排——未确认的 AI 建议不该被当成「你的近期考试」报出来。
    final List<CalendarEvent> allEvents =
        events ?? DemoCalendarStore.instance.confirmedEvents;

    if (text.contains('安排') || text.contains('计划') || text.contains('今天')) {
      return _plan(now, tasks, allEvents);
    }
    if (text.contains('效率') || text.contains('分析') || text.contains('统计')) {
      return _analysis(tasks);
    }
    if (text.contains('考试')) {
      return _exams(now, allEvents);
    }
    if (text.contains('整理') || text.contains('清理') || text.contains('排期')) {
      return _tidy(tasks);
    }
    if (text.contains('任务') || text.contains('待办')) {
      return _taskQuery(tasks);
    }
    return AiReply(
      text: '这句话我还处理不了——演示模式只认几条固定指令。'
          '试着点下面的「帮我安排今天」或「分析本周效率」，'
          '这些我是能给出结构化结果的。真正的自然语言理解要等本地模型接入之后。',
    );
  }

  // ---------------------------------------------------------------------------
  // 各类回复
  // ---------------------------------------------------------------------------

  static AiReply _plan(
    DateTime now,
    List<TaskItem> tasks,
    List<CalendarEvent> events,
  ) {
    final List<TaskItem> todayPending = tasks
        .where((TaskItem t) => !t.isCompleted && t.isToday(now))
        .toList();
    final TaskItem? focus = todayPending.isEmpty ? null : todayPending.first;
    final String content = focus == null
        ? '复习这周的课程笔记，并把散落的消息整理成任务'
        : '完成「${focus.title}」，然后留 30 分钟复盘';

    // 冲突判断只做「同一天有没有安排」这一层，不做真实时间重叠计算。
    final bool hasTodayEvent =
        events.any((CalendarEvent e) => AppDateUtils.isSameDay(e.date, now));
    final String? conflict = hasTodayEvent
        ? '当天已有其他安排，建议核对时间'
        : null;

    return AiReply(
      text: '按你今天的待办（${todayPending.length} 项未完成）排了一段 90 分钟的时段，'
          '放在晚上 19:00–20:30，避开白天的课。'
          '这是**待确认的安排建议**，不是第四种类型：确认时你可以把它放进'
          '考试、任务或个人安排。建议由固定规则生成，不是模型推理结果。',
      cardKind: AiCardKind.studyPlan,
      card: AiStudyPlanPayload(
        dateLabel: AppDateUtils.dayOnlyLabel(now, now),
        timeRange: '19:00 – 20:30',
        content: content,
        durationLabel: '90 分钟',
        conflictLabel: conflict,
      ),
    );
  }

  static AiReply _analysis(List<TaskItem> tasks) {
    final int total = tasks.length;
    final int completed = tasks.where((TaskItem t) => t.isCompleted).length;
    final int overdue = tasks
        .where((TaskItem t) => t.status(DateTime.now()) == TaskStatus.overdue)
        .length;
    final int pending = total - completed;
    final double ratio = total == 0 ? 0 : completed / total;

    final String conclusion;
    if (total == 0) {
      conclusion = '当前没有演示任务，先添加一条再看分析。';
    } else if (overdue > 0) {
      conclusion = '完成率 ${(ratio * 100).round()}%，但有 $overdue 项已经逾期。'
          '建议先把逾期的处理掉——它们会一直挂在「已逾期」分组里。';
    } else if (pending > 0) {
      conclusion = '完成率 ${(ratio * 100).round()}%，暂无逾期。'
          '剩下的 $pending 项可以按截止时间从近到远处理。';
    } else {
      conclusion = '全部 ${total} 项都完成了，这部分数据可以放心清掉。';
    }

    return AiReply(
      text: '下面是按本地演示数据算的，数字和任务页完全一致：',
      cardKind: AiCardKind.analysis,
      card: AiAnalysisPayload(
        completed: completed,
        total: total,
        overdue: overdue,
        pending: pending,
        conclusion: conclusion,
      ),
    );
  }

  static AiReply _exams(DateTime now, List<CalendarEvent> events) {
    final List<CalendarEvent> exams = events
        .where((CalendarEvent e) =>
            e.type == ArrangementType.exam &&
            !AppDateUtils.dateOnly(e.date).isBefore(AppDateUtils.dateOnly(now)))
        .toList()
      ..sort((CalendarEvent a, CalendarEvent b) => a.date.compareTo(b.date));

    return AiReply(
      text: exams.isEmpty
          ? '接下来没有登记在日历里的考试。'
          : '近期有 ${exams.length} 场考试，最近一场在 ${exams.first.dateLabel}。',
      cardKind: AiCardKind.examQuery,
      card: AiExamQueryPayload(exams: exams, now: now),
    );
  }

  static AiReply _tidy(List<TaskItem> tasks) {
    final int pending = tasks.where((TaskItem t) => !t.isCompleted).length;
    return AiReply(
      text: '把 $pending 项未完成任务重新排期属于**批量修改**，'
          '按规范需要你明确确认。演示阶段这条流程走到「确认」就结束，不会真的改动数据。',
      cardKind: AiCardKind.actionConfirm,
      card: AiConfirmPayload(
        operation: '重新排期 $pending 项未完成任务',
        impact: '将修改 $pending 条任务的截止时间，逾期状态会随之变化；此操作不可一键还原。',
        description: '按截止时间与预计耗时，把它们分散排到未来 7 天的空闲时段。',
      ),
    );
  }

  static AiReply _taskQuery(List<TaskItem> tasks) {
    final List<TaskItem> pending = tasks
        .where((TaskItem t) => !t.isCompleted)
        .toList(growable: false);
    final List<TaskItem> shown = pending.take(4).toList(growable: false);
    return AiReply(
      text: pending.isEmpty
          ? '当前没有未完成的任务。'
          : '未完成的有 ${pending.length} 项，先列出最靠前的 ${shown.length} 项：',
      cardKind: AiCardKind.taskQuery,
      card: AiTaskQueryPayload(
        tasks: shown,
        title: pending.length > shown.length ? '未完成任务（前 ${shown.length} 项）' : '未完成任务',
        subtitle: '共 ${pending.length} 项 · 来自本地演示数据',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 模拟流式输出
  // ---------------------------------------------------------------------------

  /// 把一段文字切成「逐段显示」的片段。
  ///
  /// 按句末标点与换行切，不按字符切：逐字跳动会让人盯着光标而不是内容，
  /// 而且中文字符逐字淡入的开销比整句高得多。
  static List<String> segments(String text) {
    final List<String> result = <String>[];
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      buffer.write(text[i]);
      final String ch = text[i];
      final bool end = ch == '。' || ch == '！' || ch == '？' || ch == '\n';
      if (end) {
        result.add(buffer.toString());
        buffer.clear();
      }
    }
    if (buffer.isNotEmpty) {
      result.add(buffer.toString());
    }
    return result;
  }
}
