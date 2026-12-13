import '../../../core/utils/date_utils.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/calendar_event.dart';
import '../model/ai_chat_message.dart';

/// 四张快捷卡片对应的查询意图。
///
/// 这是**程序侧的白名单**：卡片点按走精确映射，不经过模型猜意图。
/// 模型只能决定「怎么措辞」，决定不了「这是不是一次查询」。
enum AssistantQueryIntent {
  planToday('帮我安排今天'),
  weeklyEfficiency('分析本周效率'),
  upcomingExams('查看近期考试'),
  pendingTasks('整理未完成任务');

  const AssistantQueryIntent(this.command);

  /// 与快捷指令一字不差的原话，用于卡片精确映射与测试比对。
  final String command;

  String get label => switch (this) {
        AssistantQueryIntent.planToday => '今日安排',
        AssistantQueryIntent.weeklyEfficiency => '本周状态',
        AssistantQueryIntent.upcomingExams => '近期考试',
        AssistantQueryIntent.pendingTasks => '未完成任务',
      };
}

/// 一次查询里「建议先做哪件」的一条候选。
class AssistantQueryItem {
  const AssistantQueryItem({
    required this.arrangementId,
    required this.title,
    required this.reason,
  });

  final String arrangementId;
  final String title;

  /// 排序理由（已逾期 / 固定时间 / 今天截止 / 没有截止时间）。
  final String reason;
}

/// 一次查询的完整结果。
///
/// [text] 是**程序按真实数据拼出来的事实**，不经过模型；模型只能在它后面
/// 追加一句建议。这样即使模型答非所问，用户看到的数字和清单仍然是准的。
class AssistantQueryResult {
  const AssistantQueryResult({
    required this.intent,
    required this.text,
    required this.facts,
    required this.order,
    this.cardKind,
    this.card,
  });

  final AssistantQueryIntent intent;

  /// 展示给用户的事实正文（不含模型建议）。
  final String text;

  /// 给模型的紧凑事实摘要。只含回答这条问题所需的字段。
  final String facts;

  /// 建议顺序。空表示这次没有可排序的事项。
  final List<AssistantQueryItem> order;

  final AiCardKind? cardKind;
  final Object? card;

  bool get hasCard => cardKind != null && card != null;
}

/// 把「一句话」映射成查询意图，并把真实安排算成可展示的事实。
///
/// ## 为什么查询要由程序算
///
/// 0.8B 的模型既数不准「今天几项到期」，也记不住「哪条已经逾期」。
/// 让模型生成数字，等于把统计口径交给一个会编造的东西。所以这里的分工是：
///
/// | 谁 | 负责 |
/// |---|---|
/// | 本文件（程序） | 取数、筛选、分组、排序、算数、拼事实正文 |
/// | 本地模型 | 在事实之后写一句建议（可选，失败就不写） |
///
/// ## 为什么不复用演示回复
///
/// 旧演示回复会写死「晚上 19:00–20:30，避开白天的课」——这个时段既不是
/// 用户说的，也不是从数据里算出来的（应用没有空闲时段表）。同类还有
/// 「完成率 = 已完成 / 全部任务」被当成「本周效率」。这些全部删掉。
class AssistantQueryEngine {
  const AssistantQueryEngine._();

  /// 快捷卡片 → 意图的精确映射。一字不差才算命中。
  static const Map<String, AssistantQueryIntent> quickCommandMap =
      <String, AssistantQueryIntent>{
    '帮我安排今天': AssistantQueryIntent.planToday,
    '分析本周效率': AssistantQueryIntent.weeklyEfficiency,
    '查看近期考试': AssistantQueryIntent.upcomingExams,
    '整理未完成任务': AssistantQueryIntent.pendingTasks,
  };

  static const List<String> quickCommands = <String>[
    '帮我安排今天',
    '分析本周效率',
    '查看近期考试',
    '整理未完成任务',
  ];

  /// 卡片点按：只认精确原话，不做模糊匹配。
  static AssistantQueryIntent? fromQuickCommand(String text) =>
      quickCommandMap[text.trim()];

  /// 明确的「记一件事」说法。命中就交给创建流程，不做查询识别。
  ///
  /// 这条闸门是**顺序上的第一道**：宁可漏识别一个查询（模型仍然可以正常
  /// 回答），也不能把「帮我记一下明天的考试」当成「查看考试」。
  static final RegExp _recordVerb = RegExp(
    r'记一下|记下|记录|记个|提醒我|提醒一下|添加|新增|新建|创建|加个|加一条'
    r'|别忘|记得|帮我记|帮我加|帮我建|标记|删掉|删除|取消|改成|改到',
  );

  /// 手动输入识别。规则刻意保守：命中不了就走普通对话，**绝不默认当成创建**。
  static AssistantQueryIntent? detect(String text) {
    final String raw = text.trim();
    if (raw.isEmpty) {
      return null;
    }
    final AssistantQueryIntent? exact = fromQuickCommand(raw);
    if (exact != null) {
      return exact;
    }
    if (_recordVerb.hasMatch(raw)) {
      return null;
    }
    final String s = _normalize(raw);

    // 日期是事实，不足以证明用户在查询；要有查询或疑问语气。
    if (RegExp(r'考试|测验|答辩|考核').hasMatch(s) &&
        RegExp(r'查|查看|看看|看一下|列出|列一下|有哪些|有没有|几场|多少|什么考试|哪场|哪一场|什么时候|几点|吗|么|[?？]')
            .hasMatch(s)) {
      return AssistantQueryIntent.upcomingExams;
    }

    // 本周效率 / 完成情况。
    if (RegExp(r'效率|完成情况|完成率|进度|状态如何|状态怎么样').hasMatch(s) &&
        RegExp(r'本周|这周|一周|七天|最近|这个月|分析|统计|看看|怎么样|如何')
            .hasMatch(s)) {
      return AssistantQueryIntent.weeklyEfficiency;
    }

    // 未完成任务的整理。
    if (RegExp(r'未完成|没完成|没做完|待办|待完成|还没做').hasMatch(s) &&
        RegExp(r'整理|列|看看|多少|几项|还有|还剩|剩下|哪些|汇总|盘点|查|一遍')
            .hasMatch(s)) {
      return AssistantQueryIntent.pendingTasks;
    }
    if (RegExp(r'任务|清单|待办').hasMatch(s) &&
        RegExp(r'还有|还剩|剩下|哪些|多少|几项|没做|未完成|没完成'
                r'|查|看看|列|整理|盘点|汇总')
            .hasMatch(s)) {
      return AssistantQueryIntent.pendingTasks;
    }

    // 今天的安排。
    if (RegExp(r'今天|今日|今儿').hasMatch(s) &&
        RegExp(r'帮我安排|安排一下|规划一下|怎么安排|如何安排|怎么规划|'
                r'做什么|干什么|怎么过|有什么安排|有哪些安排|什么日程|查看日程|'
                r'查看安排|查看计划|看一下安排|待办有哪些|要做的有哪些|该做什么')
            .hasMatch(s)) {
      return AssistantQueryIntent.planToday;
    }
    return null;
  }

  /// 是不是在追问「先做哪个」。只在有上一轮整理结果时才有意义。
  static bool isOrderFollowUp(String text) {
    final String s = _normalize(text);
    if (s.isEmpty || s.length > 14) {
      return false;
    }
    return RegExp(r'先做|先干|先弄|哪个先|哪件先|第一个|从哪开始|下一步|接下来|然后呢')
        .hasMatch(s);
  }

  /// 基于上一轮整理结果的追问回答。
  ///
  /// 用的是上一轮**同一份数据口径**重新算出来的顺序；不重新问模型，
  /// 也不编造新的优先级。
  static String answerOrder(AssistantQueryResult result, DateTime now) {
    if (result.order.isEmpty) {
      return switch (result.intent) {
        AssistantQueryIntent.upcomingExams =>
          '刚才的考试结果里没有可以「先做」的事项——考试是按时间排的，'
              '按最早的那场准备就行。',
        AssistantQueryIntent.weeklyEfficiency =>
          '刚才的分析里没有列出具体任务，所以给不出「先做哪个」。'
              '可以问我「整理未完成任务」，那里会按截止时间排好顺序。',
        _ => '刚才的整理里没有未完成的任务，现在没有要先做的那一件。',
      };
    }
    final AssistantQueryItem first = result.order.first;
    final StringBuffer buffer = StringBuffer()
      ..write('按刚才整理的结果，先做「${first.title}」（${first.reason}）。');
    if (result.order.length > 1) {
      final List<String> rest = result.order
          .skip(1)
          .take(3)
          .map((AssistantQueryItem i) => '「${i.title}」（${i.reason}）')
          .toList(growable: false);
      buffer.write('之后依次是${rest.join('、')}。');
    }
    buffer.write('这只是先后顺序，我没有改动任何任务或时间。');
    return buffer.toString();
  }

  /// 「最近的考试是哪一场？」——基于上一轮的考试结果回答。
  ///
  /// 上一轮不是考试查询、或者用户问的不是这件事时返回 null，交回原来的
  /// 路由（识别成新的查询，或者正常对话），不硬把问题掰成考试。
  static String? answerNearestExam(AssistantQueryResult last, String text) {
    if (last.intent != AssistantQueryIntent.upcomingExams) {
      return null;
    }
    final String s = _normalize(text);
    if (!s.contains('考试') || s.length > 18) {
      return null;
    }
    if (!RegExp(r'最近|最近一场|第一场|最早|哪一场|哪场|下一个|接下来').hasMatch(s)) {
      return null;
    }
    if (last.order.isEmpty) {
      return '刚才那个范围里没有登记考试，所以没有「最近的一场」。'
          '可以问我「看未来 60 天」再查一次。';
    }
    final AssistantQueryItem first = last.order.first;
    final String head = '按刚才查的范围，最近的一场是「${first.title}」——${first.reason}。';
    if (last.order.length == 1) {
      return '$head 那也是这个范围里唯一的一场。我没改动任何安排。';
    }
    return '$head 之后依次是'
        '${last.order.skip(1).take(3).map((AssistantQueryItem i) => '「${i.title}」（${i.reason}）').join('、')}。'
        '这些还是刚才那次查询的结果，没有重新写入或改动。';
  }

  /// 「为什么不能统计本周完成数？」——能力说明。
  ///
  /// 这题不依赖上一轮，任何时候问都该答得上；否则会被当成记事情，
  /// 又走回「还没听出要记的是哪件事」。所以单独暴露，由页面在查询路由前调用。
  static String? answerWhyNoWeeklyCount(String text) {
    final String s = _normalize(text);
    if (s.length > 24 || !s.contains('为什么')) {
      return null;
    }
    final bool aboutWeek = s.contains('本周') || s.contains('这周') || s.contains('一周');
    final bool aboutCount = s.contains('完成') || s.contains('统计') || s.contains('效率');
    if (!aboutWeek || !aboutCount) {
      return null;
    }
    return '因为应用只记录任务「完成 / 未完成」，没有记录**完成时间**——'
        '数据库里没有这一列，清单页的勾选也不会写下时刻。'
        '没有完成时间，就分不出哪几项是在本周做完的；'
        '把「全部任务的完成率」当成本周效率，数字会明显偏高。'
        '所以「分析本周效率」只给当前状态（未完成多少、逾期多少）和本周到期的情况，'
        '并明确写「无法确定本周实际完成了多少」。'
        '这一条不是模型判断，是数据层的能力边界。';
  }

  /// 基于上一轮结果的追问总入口（顺序、最近考试）。
  static String? answerFollowUp(AssistantQueryResult last, String text) {
    if (isOrderFollowUp(text)) {
      return null; // 顺序追问由页面用 answerOrder 处理（它还要用 now）。
    }
    return answerNearestExam(last, text);
  }

  /// 四张查询共用的统计口径，一字不改地出现在每条结果末尾。
  ///
  /// 清单页的「共 N 项」把消息收件箱里还没整理的记录也数进去了，查询却只按
  /// 正式安排（任务 / 考试 / 个人安排）统计——两个数字天然不同。不把这层
  /// 差异说清，用户会以为是查询算错了。
  static const String scopeNote = '统计只包含正式安排，不包含消息类记录。';

  /// 在当前数据上把口径说具体：清单页总数，以及任务 / 考试与个人安排的构成。
  ///
  /// ## 为什么写构成，而不是写「几条消息」
  ///
  /// 2026-12-05 真机核对发现：清单 17 项 = 任务 10 项 + 考试/个人安排 7 项；
  /// 消息收件箱另有 10 条（8 待处理 + 2 已处理），**从来不进清单**。
  /// 上一轮报告把「17 − 10 = 7」误写成「7 条消息类记录」，实际那 7 条是
  /// 考试与个人安排。若照着错的数字写说明，等于用一句假话解释另一句真话。
  ///
  /// 所以这里只陈述能从数据里数出来的三件事：总数、任务数、其它安排数。
  /// 这样用户能自己看出「未完成 8 项」为什么不等于「清单 17 项」。
  static String scopeNoteFor(List<Arrangement> formal) {
    if (formal.isEmpty) {
      return '$scopeNote清单页当前还没有正式安排。';
    }
    final int tasks = formal
        .where((Arrangement a) => a.arrangementType == ArrangementType.task)
        .length;
    final int others = formal
        .where((Arrangement a) =>
            a.arrangementType != null &&
            a.arrangementType != ArrangementType.task)
        .length;
    final int untyped = formal.length - tasks - others;
    final List<String> parts = <String>[
      if (tasks > 0) '任务 $tasks 项',
      if (others > 0) '考试 / 个人安排 $others 项',
      if (untyped > 0) '未分类记录 $untyped 条',
    ];
    return '$scopeNote清单页当前共 ${formal.length} 项'
        '${parts.isEmpty ? '' : '：${parts.join('、')}'}；'
        '本条只统计与所问问题对应的部分。';
  }

  /// 按意图算事实。
  static AssistantQueryResult build({
    required AssistantQueryIntent intent,
    required List<Arrangement> arrangements,
    required DateTime now,
    String? queryText,
  }) {
    // 只读正式安排：AI 未确认的建议不是「你的安排」。
    final List<Arrangement> formal = arrangements
        .where((Arrangement a) => a.isActive && !a.isAiSuggested)
        .toList(growable: false);
    final AssistantQueryResult result = switch (intent) {
      AssistantQueryIntent.planToday => _planToday(formal, now),
      AssistantQueryIntent.weeklyEfficiency => _weeklyEfficiency(formal, now),
      AssistantQueryIntent.upcomingExams =>
        _upcomingExams(formal, now, queryText),
      AssistantQueryIntent.pendingTasks => _pendingTasks(formal, now),
    };
    // 口径说明统一加在**事实之后**，四条路径一个字不差；模型看到的 facts
    // 里也带同一句，避免它把数字差异解释成「我少算了」。
    final String note = scopeNoteFor(formal);
    return AssistantQueryResult(
      intent: result.intent,
      text: '${result.text.trimRight()}\n\n$note',
      facts: '${result.facts.trimRight()}\n$note',
      order: result.order,
      cardKind: result.cardKind,
      card: result.card,
    );
  }

  // ---------------------------------------------------------------------------
  // 一、帮我安排今天
  // ---------------------------------------------------------------------------

  static AssistantQueryResult _planToday(
    List<Arrangement> items,
    DateTime now,
  ) {
    final List<Arrangement> events = items
        .where((Arrangement a) =>
            a.arrangementType != null &&
            a.arrangementType != ArrangementType.task &&
            !a.isCompleted &&
            a.dueAt != null &&
            AppDateUtils.isSameDay(a.dueAt!, now))
        .toList()
      ..sort(_byStart);

    final List<Arrangement> tasksDueToday = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.task &&
            a.dueAt != null &&
            AppDateUtils.isSameDay(a.dueAt!, now))
        .toList();
    final int doneToday =
        tasksDueToday.where((Arrangement a) => a.isCompleted).length;
    final List<Arrangement> pendingToday = tasksDueToday
        .where((Arrangement a) => !a.isCompleted)
        .toList()
      ..sort(_byDue);

    final List<Arrangement> overdue = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.task && _isOverdue(a, now))
        .toList()
      ..sort(_byDue);

    final List<Arrangement> noDue = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.task &&
            !a.isCompleted &&
            a.dueAt == null)
        .toList(growable: false);

    // 正文只放「统计 + 顺序建议」，逐条明细交给下面的只读卡片。
    // 两边都铺一遍会把卡片挤到屏幕外，也容易让用户以为列了两份不同的东西。
    final List<String> blocks = <String>[
      '今天是 ${AppDateUtils.dayLabel(now)}。',
    ];

    final List<String> counts = <String>[
      if (events.isNotEmpty) '已登记的安排 ${events.length} 项',
      if (overdue.isNotEmpty) '已逾期 ${overdue.length} 项',
      if (pendingToday.isNotEmpty) '今天到期 ${pendingToday.length} 项',
      if (doneToday > 0) '今天到期且已完成 $doneToday 项',
    ];
    if (counts.isNotEmpty) {
      blocks.add('${counts.join('，')}。逐条明细见下面的清单。');
    }

    final List<AssistantQueryItem> order = <AssistantQueryItem>[];
    for (int i = 0; i < overdue.length; i++) {
      order.add(AssistantQueryItem(
        arrangementId: overdue[i].id,
        title: overdue[i].displayTitle,
        reason: i == 0
            ? '已逾期，截止最早：${dueText(overdue[i], now)}'
            : '已逾期，截止 ${dueText(overdue[i], now)}',
      ));
    }
    for (final Arrangement event in events) {
      order.add(AssistantQueryItem(
        arrangementId: event.id,
        title: event.displayTitle,
        reason: event.dueHasTime
            ? '今天 ${AppDateUtils.timeLabel(event.dueAt!)} 的固定安排，按点进行'
            : '今天的固定安排（时刻未记录）',
      ));
    }
    for (final Arrangement task in pendingToday) {
      order.add(AssistantQueryItem(
        arrangementId: task.id,
        title: task.displayTitle,
        reason: '今天 ${task.dueHasTime ? AppDateUtils.timeLabel(task.dueAt!) : '截止（时刻未记录）'}',
      ));
    }

    final List<String> advice = <String>[];
    if (order.isNotEmpty) {
      final List<String> numbered = <String>[];
      for (int i = 0; i < order.length && i < 5; i++) {
        numbered.add('${i + 1}. ${order[i].title}（${order[i].reason}）');
      }
      advice.add('建议顺序（只给先后，不排具体时间）：\n${numbered.join('\n')}');
      advice.add('说明：应用没有记录空闲时段，也没有完整记录每件事的预计耗时，'
          '所以这里只排先后顺序，没有指定几点到几点，也无法保证时间不冲突。');
    }

    if (events.isEmpty && overdue.isEmpty && pendingToday.isEmpty) {
      blocks.add('今天没有登记考试或个人安排，也没有今天到期或已逾期的任务。');
      if (noDue.isNotEmpty) {
        blocks.add('清单里还有 ${noDue.length} 项没有截止时间的任务，'
            '例如「${noDue.first.displayTitle}」，可以挑一件先推进。');
      }
      blocks.add('一般性建议（与你的数据无关）：把今天想做的事告诉我，'
          '我帮你记下来；或者从清单里挑一件最想推进的。');
    } else {
      blocks.addAll(advice);
    }

    final List<AiListSection> sections = <AiListSection>[
      if (events.isNotEmpty)
        AiListSection(
          heading: '今天已登记的安排',
          rows: events.map(_eventRow).toList(growable: false),
        ),
      if (overdue.isNotEmpty)
        AiListSection(
          heading: '已逾期',
          rows: overdue.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
      if (pendingToday.isNotEmpty)
        AiListSection(
          heading: '今天到期',
          rows: pendingToday.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
    ];

    final bool empty = sections.isEmpty;
    return AssistantQueryResult(
      intent: AssistantQueryIntent.planToday,
      text: blocks.join('\n\n'),
      facts: _planFacts(events: events, overdue: overdue, today: pendingToday, noDue: noDue, now: now),
      order: order,
      cardKind: empty ? null : AiCardKind.list,
      card: empty
          ? null
          : AiListPayload(
              title: '今天的安排',
              subtitle:
                  '${AppDateUtils.dayLabel(now)} · 只算正式安排，不含消息类记录',
              sections: sections,
              footer: doneToday > 0 ? '今天到期且已完成 $doneToday 项。' : null,
            ),
    );
  }

  static String _planFacts({
    required List<Arrangement> events,
    required List<Arrangement> overdue,
    required List<Arrangement> today,
    required List<Arrangement> noDue,
    required DateTime now,
  }) {
    final List<String> lines = <String>[
      '日期：${AppDateUtils.dayLabel(now)}',
      '今天固定的考试/个人安排：${events.isEmpty ? '无' : events.map(_eventLine).join('；')}',
      '已逾期任务：${overdue.isEmpty ? '无' : overdue.map((Arrangement a) => '${a.displayTitle}（截止 ${dueText(a, now)}）').join('；')}',
      '今天到期任务：${today.isEmpty ? '无' : today.map((Arrangement a) => '${a.displayTitle}（截止 ${dueText(a, now)}）').join('；')}',
      '没有截止时间的未完成任务：${noDue.isEmpty ? '无' : '${noDue.length} 项'}',
      '约束：不能编造具体时间段，不能声称已修改或已完成任何数据。',
    ];
    return lines.join('\n');
  }

  // ---------------------------------------------------------------------------
  // 二、分析本周效率
  // ---------------------------------------------------------------------------

  static AssistantQueryResult _weeklyEfficiency(
    List<Arrangement> items,
    DateTime now,
  ) {
    final DateTime weekStart = AppDateUtils.dateOnly(now)
        .subtract(Duration(days: now.weekday - 1));
    final DateTime weekEnd = weekStart.add(const Duration(days: 6));
    final List<DateTime> week = AppDateUtils.weekDays(now);

    final List<Arrangement> tasks = items
        .where((Arrangement a) => a.arrangementType == ArrangementType.task)
        .toList(growable: false);
    final int total = tasks.length;
    final int completed = tasks.where((Arrangement a) => a.isCompleted).length;
    final int pending = total - completed;
    final int overdue = tasks
        .where((Arrangement a) => _isOverdue(a, now))
        .length;

    final List<Arrangement> dueThisWeek = tasks
        .where((Arrangement a) =>
            a.dueAt != null &&
            !AppDateUtils.dateOnly(a.dueAt!).isBefore(week[0]) &&
            !AppDateUtils.dateOnly(a.dueAt!).isAfter(week[6]))
        .toList(growable: false);
    final int dueWeekCompleted =
        dueThisWeek.where((Arrangement a) => a.isCompleted).length;

    final List<Arrangement> calendarThisWeek = items
        .where((Arrangement a) =>
            a.arrangementType != ArrangementType.task &&
            a.dueAt != null &&
            !AppDateUtils.dateOnly(a.dueAt!).isBefore(week[0]) &&
            !AppDateUtils.dateOnly(a.dueAt!).isAfter(week[6]))
        .toList(growable: false);
    final int examCount = calendarThisWeek
        .where((Arrangement a) => a.arrangementType == ArrangementType.exam)
        .length;
    final int personalCount = calendarThisWeek.length - examCount;

    final String range = '本周 ${AppDateUtils.shortDateLabel(weekStart, now)} 周一'
        ' – ${AppDateUtils.shortDateLabel(weekEnd, now)} 周日';

    final List<String> blocks = <String>[
      '统计范围：$range。判断「本周」用的是时间是否落在这七天里。',
      '完成时间记录：应用只记录任务「完成 / 未完成」，没有记录完成时间，'
          '所以**无法确定本周实际完成了多少项**；下面不会把全部任务的完成率'
          '当成本周效率。',
      if (total == 0)
        '当前没有任何任务，先加一条再看状态。'
      else
        '当前状态（全部任务）：共 $total 项，已完成 $completed 项，未完成 $pending 项；'
            '未完成里已逾期 $overdue 项。',
      if (total > 0)
        '本周到期 ${dueThisWeek.length} 项：已完成 $dueWeekCompleted 项，'
            '未完成 ${dueThisWeek.length - dueWeekCompleted} 项'
            '（按截止时间落在本周统计，不代表本周做完的）。',
      if (calendarThisWeek.isNotEmpty)
        '本周日历安排 ${calendarThisWeek.length} 项（考试 $examCount、个人安排 $personalCount）。',
      '这里不下「效率高 / 低」的结论：缺少完成时间记录，也缺少足够多的样本。',
    ];

    final String conclusion = total == 0
        ? '还没有任务，无法判断本周效率。'
        : '本周完成数无法统计（未记录完成时间）；当前未完成 $pending 项，'
            '其中逾期 $overdue 项。';

    return AssistantQueryResult(
      intent: AssistantQueryIntent.weeklyEfficiency,
      text: blocks.join('\n\n'),
      facts: <String>[
        range,
        '全部任务 $total 项：已完成 $completed，未完成 $pending，未完成里逾期 $overdue',
        '本周到期 ${dueThisWeek.length} 项：已完成 $dueWeekCompleted，'
            '未完成 ${dueThisWeek.length - dueWeekCompleted}',
        '本周日历安排 ${calendarThisWeek.length} 项：考试 $examCount，个人安排 $personalCount',
        '这个应用没有记录任务的完成时间，所以本周完成数不可知。',
        '约束：不要说效率高或低，不要编造完成数，不要声称改动过数据。',
      ].join('\n'),
      order: const <AssistantQueryItem>[],
      cardKind: AiCardKind.analysis,
      card: AiAnalysisPayload(
        completed: completed,
        total: total,
        overdue: overdue,
        pending: pending,
        conclusion: conclusion,
        rangeLabel: '$range · 当前状态，不是本周效率 · 只算正式任务',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 三、查看近期考试
  // ---------------------------------------------------------------------------

  static AssistantQueryResult _upcomingExams(
    List<Arrangement> items,
    DateTime now,
    String? queryText,
  ) {
    final _ExamRange range = _examRange(queryText, now);

    final List<Arrangement> exams = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.exam &&
            !a.isCompleted &&
            a.dueAt != null &&
            !AppDateUtils.dateOnly(a.dueAt!).isBefore(range.start) &&
            !AppDateUtils.dateOnly(a.dueAt!).isAfter(range.end))
        .toList()
      ..sort(_byStart);

    final List<Arrangement> beyond = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.exam &&
            !a.isCompleted &&
            a.dueAt != null &&
            AppDateUtils.dateOnly(a.dueAt!).isAfter(range.end))
        .toList()
      ..sort(_byStart);

    final StringBuffer text = StringBuffer();
    text.write('范围：${range.description}（${_shortDate(range.start, now)} – '
        '${_shortDate(range.end, now)}）。');
    if (exams.isEmpty) {
      text.write('\n\n这个范围里没有登记考试。');
      if (beyond.isNotEmpty) {
        text.write('${_shortDate(range.end, now)} 之后还有 ${beyond.length} 场，'
            '想看更远可以说「看未来 60 天」。');
      } else {
        text.write('应用里也没有登记更晚的考试。');
      }
    } else {
      final List<String> lines = <String>[];
      for (int i = 0; i < exams.length; i++) {
        lines.add('${i + 1}. ${_examLine(exams[i], now)}');
      }
      text.write('\n\n共 ${exams.length} 场：\n${lines.join('\n')}');
      if (beyond.isNotEmpty) {
        text.write('\n\n${_shortDate(range.end, now)} 之后还有 ${beyond.length} 场，'
            '想看更远可以说「看未来 60 天」。');
      }
    }

    return AssistantQueryResult(
      intent: AssistantQueryIntent.upcomingExams,
      text: text.toString(),
      facts: <String>[
        '范围：${range.description}',
        if (exams.isEmpty)
          '这个范围没有考试。'
        else
          '考试 ${exams.length} 场：${exams.map((Arrangement a) => _examLine(a, now)).join('；')}',
        if (beyond.isNotEmpty) '范围外更晚还有 ${beyond.length} 场',
        '约束：只有日期时不要补具体时间，不要编造范围外的考试。',
      ].join('\n'),
      order: exams
          .map((Arrangement a) => AssistantQueryItem(
                arrangementId: a.id,
                title: a.displayTitle,
                reason: a.dueHasTime
                    ? '${_shortDate(a.dueAt!, now)} ${AppDateUtils.timeLabel(a.dueAt!)} 开考'
                    : '${_shortDate(a.dueAt!, now)}（时刻未记录）',
              ))
          .toList(growable: false),
      cardKind: exams.isEmpty ? null : AiCardKind.list,
      card: exams.isEmpty
          ? null
          : AiListPayload(
              title: '近期考试',
              subtitle: '${range.description} · 共 ${exams.length} 场 · 只算正式安排',
              sections: <AiListSection>[
                AiListSection(
                  heading: range.description,
                  rows: exams
                      .map((Arrangement a) => _examRow(a, now))
                      .toList(growable: false),
                ),
              ],
              footer: beyond.isEmpty
                  ? null
                  : '${_shortDate(range.end, now)} 之后还有 ${beyond.length} 场。',
            ),
    );
  }

  /// 「近期」的默认范围是今天起 30 天；用户说了别的范围就按用户说的。
  static _ExamRange _examRange(String? raw, DateTime now) {
    final String s = _normalize(raw ?? '');
    final DateTime today = AppDateUtils.dateOnly(now);
    const String defaultLabel = '今天起 30 天内';

    if (s.contains('今天') && !s.contains('明天')) {
      return _ExamRange(today, today, '今天一天');
    }
    if (RegExp(r'下周').hasMatch(s)) {
      final DateTime nextMonday =
          today.add(Duration(days: 8 - now.weekday));
      return _ExamRange(
        nextMonday,
        nextMonday.add(const Duration(days: 6)),
        '下周',
      );
    }
    if (RegExp(r'本周|这周').hasMatch(s)) {
      final DateTime friday = today.add(Duration(days: 7 - now.weekday));
      return _ExamRange(today, friday, '本周剩余');
    }
    if (RegExp(r'本月|这个月').hasMatch(s)) {
      return _ExamRange(
        today,
        DateTime(today.year, today.month + 1, 0),
        '本月剩余',
      );
    }
    final RegExpMatch? days = RegExp(r'(\d{1,3})\s*天').firstMatch(s);
    if (days != null) {
      final int count = int.parse(days.group(1)!).clamp(1, 365).toInt();
      return _ExamRange(
        today,
        today.add(Duration(days: count)),
        '今天起 $count 天内',
      );
    }
    if (s.contains('半年')) {
      return _ExamRange(today, today.add(const Duration(days: 180)), '今天起半年内');
    }
    if (RegExp(r'两?个月|二个月').hasMatch(s)) {
      return _ExamRange(today, today.add(const Duration(days: 60)), '今天起两个月内');
    }
    if (RegExp(r'三个月').hasMatch(s)) {
      return _ExamRange(today, today.add(const Duration(days: 90)), '今天起三个月内');
    }
    if (s.contains('一个月')) {
      return _ExamRange(today, today.add(const Duration(days: 30)), defaultLabel);
    }
    return _ExamRange(today, today.add(const Duration(days: 30)), defaultLabel);
  }

  // ---------------------------------------------------------------------------
  // 四、整理未完成任务
  // ---------------------------------------------------------------------------

  /// 分组口径与清单页的五个分组一致
  /// （已逾期 / 今天 / 即将到期（3 天内） / 未来 / 无截止时间）。
  /// 明细不再截断：卡片里列出的就是全部未完成任务。
  static AssistantQueryResult _pendingTasks(
    List<Arrangement> items,
    DateTime now,
  ) {
    final List<Arrangement> pending = items
        .where((Arrangement a) =>
            a.arrangementType == ArrangementType.task && !a.isCompleted)
        .toList(growable: false);

    final List<Arrangement> overdue = <Arrangement>[];
    final List<Arrangement> today = <Arrangement>[];
    final List<Arrangement> soon = <Arrangement>[];
    final List<Arrangement> later = <Arrangement>[];
    final List<Arrangement> noDue = <Arrangement>[];
    for (final Arrangement a in pending) {
      if (a.dueAt == null) {
        noDue.add(a);
      } else if (_isOverdue(a, now)) {
        overdue.add(a);
      } else if (AppDateUtils.isSameDay(a.dueAt!, now)) {
        today.add(a);
      } else if (a.dueAt!.isBefore(now.add(const Duration(days: 4)))) {
        soon.add(a);
      } else {
        later.add(a);
      }
    }
    overdue.sort(_byDue);
    today.sort(_byDue);
    soon.sort(_byDue);
    later.sort(_byDue);

    final List<AssistantQueryItem> order = <AssistantQueryItem>[
      for (final Arrangement a in overdue)
        AssistantQueryItem(
          arrangementId: a.id,
          title: a.displayTitle,
          reason: '已逾期（截止 ${dueText(a, now)}）',
        ),
      for (final Arrangement a in today)
        AssistantQueryItem(
          arrangementId: a.id,
          title: a.displayTitle,
          reason: '今天截止（${dueText(a, now)}）',
        ),
      for (final Arrangement a in soon)
        AssistantQueryItem(
          arrangementId: a.id,
          title: a.displayTitle,
          reason: '即将到期（${dueText(a, now)}）',
        ),
      for (final Arrangement a in later)
        AssistantQueryItem(
          arrangementId: a.id,
          title: a.displayTitle,
          reason: '截止较晚（${dueText(a, now)}）',
        ),
      for (final Arrangement a in noDue)
        AssistantQueryItem(
          arrangementId: a.id,
          title: a.displayTitle,
          reason: '没有截止时间',
        ),
    ];

    if (pending.isEmpty) {
      return const AssistantQueryResult(
        intent: AssistantQueryIntent.pendingTasks,
        text: '现在没有未完成的任务（已完成的没有算进来）。',
        facts: '未完成任务：0 项。\n约束：不要编造任务。',
        order: <AssistantQueryItem>[],
      );
    }

    final List<String> counts = <String>[
      if (overdue.isNotEmpty) '已逾期 ${overdue.length} 项',
      if (today.isNotEmpty) '今天到期 ${today.length} 项',
      if (soon.isNotEmpty) '即将到期（3 天内）${soon.length} 项',
      if (later.isNotEmpty) '未来 ${later.length} 项',
      if (noDue.isNotEmpty) '无截止时间 ${noDue.length} 项',
    ];

    final List<AiListSection> sections = <AiListSection>[
      if (overdue.isNotEmpty)
        AiListSection(
          heading: '已逾期',
          rows: overdue.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
      if (today.isNotEmpty)
        AiListSection(
          heading: '今天',
          rows: today.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
      if (soon.isNotEmpty)
        AiListSection(
          heading: '即将到期（3 天内）',
          rows: soon.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
      if (later.isNotEmpty)
        AiListSection(
          heading: '未来',
          rows: later.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
      if (noDue.isNotEmpty)
        AiListSection(
          heading: '无截止时间',
          rows: noDue.map((Arrangement a) => _taskRow(a, now)).toList(growable: false),
        ),
    ];

    // 正文只给总数、分组口径和顺序提示；逐条明细交给卡片，避免同一批任务
    // 在正文里列一遍、卡片里再列一遍（还会把卡片顶出屏幕）。
    final List<String> blocks = <String>[
      '未完成任务共 ${pending.length} 项（当前状态，已完成的不算）。'
          '分组口径与清单页一致：${counts.join('，')}。',
      '每项的截止时间和分组见下面的清单，共 ${pending.length} 项，没有省略。',
    ];
    if (order.isNotEmpty) {
      final AssistantQueryItem first = order.first;
      blocks.add('先做提示：先处理「${first.title}」——${first.reason}；'
          '然后按上面的顺序往下走。这只是顺序建议，我没有改动任何截止时间。');
    }

    return AssistantQueryResult(
      intent: AssistantQueryIntent.pendingTasks,
      text: blocks.join('\n\n'),
      facts: <String>[
        '未完成任务 ${pending.length} 项：${counts.join('，')}',
        '顺序（最多 10 条）：${order.take(10).map((AssistantQueryItem i) => '${i.title}（${i.reason}）').join('；')}',
        '约束：只能引用上面的任务，不要编造优先级或截止时间，不要声称改动过数据。',
      ].join('\n'),
      order: order,
      cardKind: AiCardKind.list,
      card: AiListPayload(
        title: '未完成任务',
        subtitle: '共 ${pending.length} 项 · 只算正式任务，不含消息类记录',
        sections: sections,
        footer: '共 ${pending.length} 项，按截止时间分组排列；不含消息类记录。',
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 共用格式化
  // ---------------------------------------------------------------------------

  /// 截止时间文案。只到日的**不补时刻**，明确写「时刻未记录」。
  static String dueText(Arrangement a, DateTime now) {
    final DateTime? due = a.dueAt;
    if (due == null) {
      return '无截止时间';
    }
    final String day = AppDateUtils.dayOnlyLabel(due, now);
    if (!a.dueHasTime) {
      return '$day · 时刻未记录';
    }
    return '$day ${AppDateUtils.timeLabel(due)}';
  }

  static bool _isOverdue(Arrangement a, DateTime now) {
    final DateTime? due = a.dueAt;
    if (a.isCompleted || due == null) {
      return false;
    }
    if (!a.dueHasTime) {
      return AppDateUtils.dateOnly(due).isBefore(AppDateUtils.dateOnly(now));
    }
    return due.isBefore(now);
  }

  static int _byDue(Arrangement a, Arrangement b) {
    final DateTime? ad = a.dueAt;
    final DateTime? bd = b.dueAt;
    if (ad == null && bd == null) {
      return a.displayTitle.compareTo(b.displayTitle);
    }
    if (ad == null) {
      return 1;
    }
    if (bd == null) {
      return -1;
    }
    final int byTime = ad.compareTo(bd);
    return byTime != 0 ? byTime : a.displayTitle.compareTo(b.displayTitle);
  }

  static int _byStart(Arrangement a, Arrangement b) {
    final DateTime ad = a.dueAt ?? DateTime(2100);
    final DateTime bd = b.dueAt ?? DateTime(2100);
    final int byTime = ad.compareTo(bd);
    return byTime != 0 ? byTime : a.displayTitle.compareTo(b.displayTitle);
  }

  static String _eventLine(Arrangement a) {
    final StringBuffer buffer = StringBuffer(_eventTime(a));
    buffer.write(' ${a.displayTitle}');
    if (a.location.trim().isNotEmpty) {
      buffer.write('（${a.location.trim()}）');
    }
    return buffer.toString();
  }

  static String _examLine(Arrangement a, DateTime now) {
    final StringBuffer buffer = StringBuffer()
      ..write(AppDateUtils.dayLabel(a.dueAt ?? now));
    if (a.dueHasTime) {
      buffer.write(' ${AppDateUtils.timeLabel(a.dueAt!)}');
    } else {
      buffer.write(' · 时刻未记录');
    }
    buffer.write(' ${a.displayTitle}');
    if (a.location.trim().isNotEmpty) {
      buffer.write('（${a.location.trim()}）');
    }
    return buffer.toString();
  }

  static String _eventTime(Arrangement a) {
    final DateTime? start = a.dueAt;
    if (start == null || !a.dueHasTime) {
      return '时刻未记录';
    }
    final int? duration = a.durationMinutes;
    final String startLabel = AppDateUtils.timeLabel(start);
    if (duration == null || duration <= 0) {
      return startLabel;
    }
    final int startMinutes = start.hour * 60 + start.minute;
    return '$startLabel–${ClockLabel.of(startMinutes + duration)}';
  }

  static AiListRow _eventRow(Arrangement a) => AiListRow(
        title: a.displayTitle,
        meta: <String>[
          _eventTime(a),
          if (a.location.trim().isNotEmpty) a.location.trim(),
        ].join(' · '),
        badge: a.arrangementType?.label,
        tone: a.arrangementType == ArrangementType.exam
            ? AiListTone.warning
            : AiListTone.info,
        arrangementId: a.id,
      );

  static AiListRow _taskRow(Arrangement a, DateTime now) {
    final bool overdue = _isOverdue(a, now);
    return AiListRow(
      title: a.displayTitle,
      meta: overdue
          ? '已逾期 · 截止 ${dueText(a, now)}'
          : '截止 ${dueText(a, now)}',
      badge: overdue ? '已逾期' : null,
      tone: overdue ? AiListTone.danger : AiListTone.neutral,
      arrangementId: a.id,
    );
  }

  static AiListRow _examRow(Arrangement a, DateTime now) {
    final int days = AppDateUtils.daysUntil(a.dueAt!, now);
    final String when = AppDateUtils.dayLabel(a.dueAt ?? now);
    final String clock =
        a.dueHasTime ? AppDateUtils.timeLabel(a.dueAt!) : '时刻未记录';
    return AiListRow(
      title: a.displayTitle,
      meta: <String>[
        '$when $clock',
        if (a.location.trim().isNotEmpty) a.location.trim(),
      ].join(' · '),
      badge: days == 0 ? '今天' : (days == 1 ? '明天' : '还有 $days 天'),
      tone: days <= 1 ? AiListTone.warning : AiListTone.neutral,
      arrangementId: a.id,
    );
  }

  static String _shortDate(DateTime value, DateTime now) =>
      AppDateUtils.shortDateLabel(value, now);

  static String _normalize(String value) => value
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('，', ',')
      .replaceAll('。', '.')
      .replaceAll('、', ',')
      .replaceAll('？', '?')
      .replaceAll('！', '!');
}

/// 考试查询的时间范围。
class _ExamRange {
  const _ExamRange(this.start, this.end, this.description);

  final DateTime start;
  final DateTime end;
  final String description;
}
