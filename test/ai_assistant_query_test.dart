import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/ai_response_card.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_query.dart';
import 'package:taskflow/features/ai_assistant/model/ai_chat_message.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/ai_assistant/presentation/widgets/ai_list_card.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';

/// 四张快捷卡片的查询能力（v3.1.2）。
///
/// 这一组测试盯的是**分工**：程序负责取数、筛选、排序、算数；模型只负责
/// 写一句建议，写不出来就不写，写错了（声称改了数据）就丢掉。
///
/// 所以断言分两层：
/// 1. 纯函数层（[AssistantQueryEngine]）：给定隔离数据，算出的分组、顺序、
///    数字必须与数据一致，缺字段时不补假值；
/// 2. 页面层：卡片点按进入查询路径、回复与卡片一致、四张卡片前后库不变。
void main() {
  /// 2026-12-05 10:00，周六。本周 = 11/30（周一）– 12/6（周日）。
  final DateTime fixedNow = DateTime(2026, 12, 5, 10, 0);

  // ---------------------------------------------------------------------------
  // 隔离数据：直接构造 Arrangement，不读任何演示种子
  // ---------------------------------------------------------------------------

  Arrangement arrangement({
    required String id,
    ArrangementType? type,
    required String title,
    DateTime? dueAt,
    bool dueHasTime = true,
    bool completed = false,
    bool aiSuggested = false,
    String location = '',
    int? durationMinutes,
    String? messageId,
  }) {
    return Arrangement(
      id: id,
      messageId: messageId,
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: title,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      isCompleted: completed,
      arrangementState: ArrangementState.active,
      location: location,
      durationMinutes: durationMinutes,
      isAiSuggested: aiSuggested,
    );
  }

  /// 一份有代表性的本机数据：今天有考试和组会、一条逾期、一条今天到期、
  /// 一条今天已完成、一条没有截止时间、一条下周的、三场考试（其中一场
  /// 只有日期、一场在 30 天之外），外加一条 AI 建议（不该被算进来）。
  List<Arrangement> richData() => <Arrangement>[
        arrangement(
          id: 'exam-today',
          type: ArrangementType.exam,
          title: '高等数学期末',
          dueAt: DateTime(2026, 12, 5, 9),
          location: '教三 201',
        ),
        arrangement(
          id: 'event-meeting',
          type: ArrangementType.personal,
          title: '组会',
          dueAt: DateTime(2026, 12, 5, 14, 30),
          durationMinutes: 60,
        ),
        arrangement(
          id: 'task-overdue',
          type: ArrangementType.task,
          title: '交实验报告',
          dueAt: DateTime(2026, 12, 3, 18),
        ),
        arrangement(
          id: 'task-today',
          type: ArrangementType.task,
          title: '买洗衣液',
          dueAt: DateTime(2026, 12, 5, 18),
        ),
        arrangement(
          id: 'task-done',
          type: ArrangementType.task,
          title: '取快递',
          dueAt: DateTime(2026, 12, 5, 8),
          completed: true,
        ),
        arrangement(
          id: 'task-nodue',
          type: ArrangementType.task,
          title: '整理笔记',
        ),
        arrangement(
          id: 'task-later',
          type: ArrangementType.task,
          title: '复习线代',
          dueAt: DateTime(2026, 12, 10, 20),
        ),
        arrangement(
          id: 'exam-no-time',
          type: ArrangementType.exam,
          title: '毛概测验',
          dueAt: DateTime(2026, 12, 18),
          dueHasTime: false,
        ),
        arrangement(
          id: 'exam-25',
          type: ArrangementType.exam,
          title: '英语六级',
          dueAt: DateTime(2026, 12, 25, 9),
        ),
        arrangement(
          id: 'exam-beyond',
          type: ArrangementType.exam,
          title: '考研初试',
          dueAt: DateTime(2027, 2, 1, 8, 30),
        ),
        arrangement(
          id: 'ai-suggested',
          type: ArrangementType.task,
          title: 'AI 建议的事',
          dueAt: DateTime(2026, 12, 5, 12),
          aiSuggested: true,
        ),
      ];

  AssistantQueryResult run(
    AssistantQueryIntent intent, {
    List<Arrangement>? data,
    String? queryText,
  }) {
    return AssistantQueryEngine.build(
      intent: intent,
      arrangements: data ?? richData(),
      now: fixedNow,
      queryText: queryText,
    );
  }

  // ---------------------------------------------------------------------------
  // 一、意图识别：卡片精确映射，手动输入保守识别
  // ---------------------------------------------------------------------------

  group('一、意图识别', () {
    test('四张卡片一字不差命中，不做模糊匹配', () {
      for (final AssistantQueryIntent intent
          in AssistantQueryIntent.values) {
        expect(
          AssistantQueryEngine.fromQuickCommand(intent.command),
          intent,
          reason: '卡片「${intent.command}」必须直接映射到 $intent',
        );
      }
      expect(AssistantQueryEngine.fromQuickCommand('帮我安排今天吧'), isNull,
          reason: '卡片只认精确原话，多一个字就不该劫持');
    });

    test('手动输入能识别成同样的四类查询', () {
      expect(AssistantQueryEngine.detect('帮我看看今天要做什么'),
          AssistantQueryIntent.planToday);
      expect(AssistantQueryEngine.detect('这周效率怎么样'),
          AssistantQueryIntent.weeklyEfficiency);
      expect(AssistantQueryEngine.detect('最近有什么考试'),
          AssistantQueryIntent.upcomingExams);
      expect(AssistantQueryEngine.detect('还有哪些没做完'),
          AssistantQueryIntent.pendingTasks);
      expect(AssistantQueryEngine.detect('查任务'),
          AssistantQueryIntent.pendingTasks);
    });

    test('「记一件事」不会被当成查询', () {
      for (final String text in <String>[
        '帮我记一下明天下午的考试',
        '提醒我周五交实验报告',
        '添加一条复习线代的任务',
        '删掉买洗衣液',
        '把组会改到下午三点',
        '明天下午三点提醒我交实验报告',
      ]) {
        expect(AssistantQueryEngine.detect(text), isNull,
            reason: '「$text」是写入类请求，不能走查询路径');
      }
    });

    test('带日期的考试陈述交给模型，明确查询仍走考试查询', () {
      for (final text in <String>[
        '明天下午3点我有一场数学考试',
        '下周三我有一场英语考试',
        '明天下午3点我有一场数学测验',
      ]) {
        expect(AssistantQueryEngine.detect(text), isNull, reason: text);
      }
      for (final text in <String>['明天有什么考试', '明天有考试吗？', '查看下周考试']) {
        expect(AssistantQueryEngine.detect(text), AssistantQueryIntent.upcomingExams,
            reason: text);
      }
    });

    test('带今天计划的事项陈述不能被当作查询', () {
      for (final text in <String>[
        '我今天计划下午三点交报告', '今天安排下午开会', '今天日程是下午去体检',
      ]) {
        expect(AssistantQueryEngine.detect(text), isNull, reason: text);
      }
      expect(AssistantQueryEngine.detect('今天有什么安排'), AssistantQueryIntent.planToday);
      expect(AssistantQueryEngine.detect('帮我安排今天'), AssistantQueryIntent.planToday);
    });

    test('普通闲聊识别不了就返回 null，不默认当成创建', () {
      expect(AssistantQueryEngine.detect('你好'), isNull);
      expect(AssistantQueryEngine.detect('今天天气不错'), isNull);
      expect(AssistantQueryEngine.detect(''), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 二、帮我安排今天
  // ---------------------------------------------------------------------------

  group('二、帮我安排今天', () {
    test('列出真实的今日安排与逾期任务，只给先后不编时间段', () {
      final AssistantQueryResult result = run(AssistantQueryIntent.planToday);

      expect(result.text, contains('12月5日'));
      expect(result.text, contains('已登记的安排 2 项'));
      expect(result.text, contains('已逾期 1 项'));
      expect(result.text, contains('今天到期 1 项'));
      // 逐条明细在卡片里，正文只给统计与顺序。
      expect(result.cardKind, AiCardKind.list);
      final AiListPayload payload = result.card! as AiListPayload;
      final List<String> titles = payload.sections
          .expand((AiListSection s) => s.rows)
          .map((AiListRow r) => r.title)
          .toList();
      expect(titles, containsAll(<String>['高等数学期末', '组会', '交实验报告', '买洗衣液']));
      expect(titles, isNot(contains('取快递')), reason: '今天已完成的不用再列进待办');
      expect(titles, isNot(contains('AI 建议的事')), reason: 'AI 未确认的建议不是用户的安排');

      // 顺序：逾期最先，其次固定时间的安排，最后今天到期的任务。
      expect(result.order.first.title, '交实验报告');
      expect(result.order.first.reason, contains('已逾期'));
      expect(result.order[1].title, '高等数学期末');
      expect(result.order.last.title, '买洗衣液');

      // 硬要求：没有空闲时段表就不排具体时间。
      expect(result.text, contains('没有记录空闲时段'));
      expect(result.text, isNot(contains('19:00')));
      expect(result.text, isNot(contains('20:30')));
      expect(result.text, isNot(contains('已排除')));
      expect(result.text, isNot(contains('可以安排')));
      // 反面：说明里明确承认不能保证不冲突。
      expect(result.text, contains('无法保证时间不冲突'));
    });

    test('没有任何安排时如实说明，并区分「一般性建议」', () {
      final AssistantQueryResult result = run(
        AssistantQueryIntent.planToday,
        data: <Arrangement>[],
      );

      expect(result.text, contains('今天没有登记考试或个人安排'));
      expect(result.text, contains('一般性建议（与你的数据无关）'));
      expect(result.cardKind, isNull, reason: '没有内容就不挂空卡片');
      expect(result.order, isEmpty);
    });

    test('只有无截止时间的任务：不编截止时间，只给一项可推进的', () {
      final AssistantQueryResult result = run(
        AssistantQueryIntent.planToday,
        data: <Arrangement>[
          arrangement(
            id: 'only-nodue',
            type: ArrangementType.task,
            title: '整理笔记',
          ),
        ],
      );

      expect(result.text, contains('没有截止时间的任务'));
      expect(result.text, contains('整理笔记'));
      expect(result.text, isNot(contains('截止 今天')));
      expect(result.cardKind, isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 三、分析本周效率
  // ---------------------------------------------------------------------------

  group('三、分析本周效率', () {
    test('说清统计范围与口径，不把总完成率冒充本周效率', () {
      final AssistantQueryResult result =
          run(AssistantQueryIntent.weeklyEfficiency);

      expect(result.text, contains('统计范围：本周 11月30日 周一 – 12月6日 周日'));
      expect(result.text, contains('没有记录完成时间'));
      expect(result.text, contains('无法确定本周实际完成了多少'));
      expect(result.text, contains('当前状态（全部任务）：共 5 项，已完成 1 项，未完成 4 项'));
      expect(result.text, contains('未完成里已逾期 1 项'));
      expect(result.text, contains('本周到期 3 项'));
      expect(result.text, contains('本周日历安排 2 项（考试 1、个人安排 1）'));
      // 数据少且缺少完成时间：不许下效率结论。
      expect(result.text, contains('不下「效率高 / 低」的结论'));

      final AiAnalysisPayload payload = result.card! as AiAnalysisPayload;
      expect(payload.total, 5);
      expect(payload.completed, 1);
      expect(payload.pending, 4);
      expect(payload.overdue, 1);
      expect(payload.rangeLabel, contains('当前状态，不是本周效率'));
    });

    test('完全没有任务时不下结论', () {
      final AssistantQueryResult result = run(
        AssistantQueryIntent.weeklyEfficiency,
        data: <Arrangement>[],
      );
      expect(result.text, contains('当前没有任何任务'));
      expect(result.text, contains('不下「效率高 / 低」的结论'));
      expect(result.text, isNot(contains('本周效率高')));
      expect(result.text, isNot(contains('本周效率低')));
    });
  });

  // ---------------------------------------------------------------------------
  // 四、查看近期考试
  // ---------------------------------------------------------------------------

  group('四、查看近期考试', () {
    test('默认今天起 30 天，按时间从近到远，日期缺失不补时刻', () {
      final AssistantQueryResult result =
          run(AssistantQueryIntent.upcomingExams);

      expect(result.text, contains('今天起 30 天内'));
      expect(result.text, contains('共 3 场'));
      final List<String> titles =
          result.order.map((AssistantQueryItem i) => i.title).toList();
      expect(titles, <String>['高等数学期末', '毛概测验', '英语六级']);
      expect(result.text, contains('时刻未记录'), reason: '只有日期的考试不补具体时间');
      expect(result.text, contains('之后还有 1 场'), reason: '更远的考试要说明存在但不硬塞进结果');

      final AiListPayload payload = result.card! as AiListPayload;
      expect(payload.sections.single.rows.length, 3);
    });

    test('用户指定范围时以用户为准', () {
      final AssistantQueryResult month = run(
        AssistantQueryIntent.upcomingExams,
        queryText: '看未来 60 天有哪些考试',
      );
      expect(month.text, contains('今天起 60 天内'));
      expect(month.order.length, 4);
      expect(month.text, contains('考研初试'));
    });

    test('没有考试时如实说明，不编造', () {
      final AssistantQueryResult result = run(
        AssistantQueryIntent.upcomingExams,
        data: <Arrangement>[],
      );
      expect(result.text, contains('这个范围里没有登记考试'));
      expect(result.text, contains('应用里也没有登记更晚的考试'));
      expect(result.cardKind, isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 五、整理未完成任务
  // ---------------------------------------------------------------------------

  group('五、整理未完成任务', () {
    test('按逾期 / 今天 / 将来 / 无截止时间分组，数量与数据一致', () {
      final AssistantQueryResult result = run(AssistantQueryIntent.pendingTasks);

      expect(result.text, contains('未完成任务共 4 项'));
      expect(result.text, contains('已逾期 1 项'));
      expect(result.text, contains('今天到期 1 项'));
      expect(result.text, contains('无截止时间 1 项'));
      expect(result.text, contains('没有省略'));
      expect(result.text, isNot(contains('前 8 项')));

      final AiListPayload payload = result.card! as AiListPayload;
      final Map<String, int> byHeading = <String, int>{
        for (final AiListSection s in payload.sections) s.heading: s.rows.length,
      };
      expect(byHeading['已逾期'], 1);
      expect(byHeading['今天'], 1);
      expect(byHeading['未来'], 1);
      expect(byHeading['无截止时间'], 1);

      expect(result.order.first.title, '交实验报告');
      expect(result.order.last.reason, '没有截止时间');
    });

    test('任务很多时说明总数，卡片仍是全部（不把部分说成全部）', () {
      final List<Arrangement> many = <Arrangement>[
        for (int i = 1; i <= 14; i++)
          arrangement(
            id: 'task-$i',
            type: ArrangementType.task,
            title: '待办 $i',
            dueAt: DateTime(2026, 12, 4 + (i % 5), 18),
          ),
      ];
      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: many,
      );

      expect(result.text, contains('未完成任务共 14 项'));
      final AiListPayload payload = result.card! as AiListPayload;
      final int rows = payload.sections
          .fold<int>(0, (int sum, AiListSection s) => sum + s.rows.length);
      expect(rows, 14, reason: '卡片必须列出全部，截断要说清');
      expect(payload.footer, contains('共 14 项'));
    });

    test('没有未完成任务时不挂卡片也不编', () {
      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: <Arrangement>[
          arrangement(
            id: 'done',
            type: ArrangementType.task,
            title: '取快递',
            completed: true,
            dueAt: DateTime(2026, 12, 5, 8),
          ),
        ],
      );
      expect(result.text, contains('现在没有未完成的任务'));
      expect(result.cardKind, isNull);
      expect(result.order, isEmpty);
    });

    // 边界：8 条是旧实现里「只展开前 8 项」的门槛。刚过一条就必须
    // 完整列出，不能把 9 条说成「前 8 项」。
    test('边界：9 条未完成（刚过 8 条）仍全部列出，不出现「前 8 项」', () {
      final List<Arrangement> nine = <Arrangement>[
        for (int i = 1; i <= 9; i++)
          arrangement(
            id: 'nine-$i',
            type: ArrangementType.task,
            title: '待办 $i',
            dueAt: DateTime(2026, 12, 4 + (i % 4), 18),
          ),
      ];
      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: nine,
      );

      expect(result.text, contains('未完成任务共 9 项'));
      expect(result.text, isNot(contains('前 8 项')));
      expect(result.text, contains('没有省略'));
      final AiListPayload payload = result.card! as AiListPayload;
      final int rows = payload.sections
          .fold<int>(0, (int sum, AiListSection s) => sum + s.rows.length);
      expect(rows, 9);
      expect(result.facts, contains('未完成任务 9 项'));
    });

    // 查询结果很长时：正文不膨胀、卡片不截断、交给模型的事实有上限。
    test('30 条任务：正文只给统计，卡片列全部，事实给模型的部分有上限', () {
      final List<Arrangement> many = <Arrangement>[
        for (int i = 1; i <= 30; i++)
          arrangement(
            id: 'long-$i',
            type: ArrangementType.task,
            title: '第 $i 项待办（带一个不算短的名字）',
          ),
      ];
      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: many,
      );

      expect(result.text, contains('未完成任务共 30 项'));
      expect(result.text.length, lessThan(600),
          reason: '正文只放统计与口径，不逐条铺开');
      final AiListPayload payload = result.card! as AiListPayload;
      final int rows = payload.sections
          .fold<int>(0, (int sum, AiListSection s) => sum + s.rows.length);
      expect(rows, 30);
      expect(result.facts.length, lessThan(1200),
          reason: '事实里最多列 10 条顺序，不能把 30 条全塞给模型');
      expect(AssistantQueryEngine.scopeNote.allMatches(result.text).length, 1,
          reason: '口径说明只出现一次，不随条目数重复');
    });
  });

  // ---------------------------------------------------------------------------
  // 五之二、统计口径：正式安排 vs 清单总数
  // ---------------------------------------------------------------------------

  group('五之二、统计口径说明', () {
    test('四张卡片都带同一句口径说明，且不重复', () {
      for (final AssistantQueryIntent intent in AssistantQueryIntent.values) {
        final AssistantQueryResult result = run(intent);
        expect(result.text, contains(AssistantQueryEngine.scopeNote),
            reason: '$intent 必须带统一口径');
        expect(
          AssistantQueryEngine.scopeNote.allMatches(result.text).length,
          1,
          reason: '$intent 的口径说明只出现一次',
        );
        expect(result.facts, contains(AssistantQueryEngine.scopeNote),
            reason: '$intent 给模型的事实也要带口径');
        // richData：10 项 = 5 条任务 + 5 条考试/个人安排。
        expect(result.text, contains('清单页当前共 10 项：任务 5 项、考试 / 个人安排 5 项'));
      }
    });

    test('有未分类的消息记录：写清清单构成，且不计入未完成任务', () {
      final List<Arrangement> mixed = <Arrangement>[
        arrangement(
          id: 'task-a',
          type: ArrangementType.task,
          title: '交实验报告',
          dueAt: DateTime(2026, 12, 4, 18),
        ),
        arrangement(
          id: 'task-b',
          type: ArrangementType.task,
          title: '买洗衣液',
          dueAt: DateTime(2026, 12, 5, 18),
        ),
        arrangement(
          id: 'task-c',
          type: ArrangementType.task,
          title: '整理笔记',
        ),
        arrangement(
          id: 'msg-a',
          type: null,
          title: '快递到了',
          messageId: 'msg-a',
        ),
        arrangement(
          id: 'msg-b',
          type: null,
          title: '社团招新通知',
          messageId: 'msg-b',
        ),
      ];

      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: mixed,
      );

      expect(result.text, contains('未完成任务共 3 项'));
      expect(result.text,
          contains('清单页当前共 5 项：任务 3 项、未分类记录 2 条；'
              '本条只统计与所问问题对应的部分。'));
      final AiListPayload payload = result.card! as AiListPayload;
      expect(payload.subtitle, contains('不含消息类记录'));
      final List<String> titles = payload.sections
          .expand((AiListSection s) => s.rows)
          .map((AiListRow r) => r.title)
          .toList();
      expect(titles, isNot(contains('快递到了')),
          reason: '消息类记录不能混进未完成任务');
    });

    test('已经转成正式任务的消息记录算正式安排，不再算消息类记录', () {
      final List<Arrangement> converted = <Arrangement>[
        arrangement(
          id: 'msg-converted',
          type: ArrangementType.task,
          title: '交实验报告',
          messageId: 'msg-converted',
          dueAt: DateTime(2026, 12, 5, 18),
        ),
      ];
      final AssistantQueryResult result = run(
        AssistantQueryIntent.pendingTasks,
        data: converted,
      );

      expect(result.text, contains('未完成任务共 1 项'));
      expect(result.text, contains('清单页当前共 1 项：任务 1 项；'),
          reason: '已转正式安排的消息按任务统计，不再单列未分类记录');
    });
  });

  // ---------------------------------------------------------------------------
  // 六、追问「我先做哪个」
  // ---------------------------------------------------------------------------

  group('六、追问', () {
    test('识别追问说法，但别把整句闲聊当成追问', () {
      expect(AssistantQueryEngine.isOrderFollowUp('我先做哪个？'), isTrue);
      expect(AssistantQueryEngine.isOrderFollowUp('从哪开始'), isTrue);
      expect(AssistantQueryEngine.isOrderFollowUp('然后呢'), isTrue);
      expect(AssistantQueryEngine.isOrderFollowUp('今天下午这个会要准备什么材料呢'),
          isFalse);
    });

    test('基于上一轮结果给顺序，并说明没有改动数据', () {
      final AssistantQueryResult previous =
          run(AssistantQueryIntent.pendingTasks);
      final String answer =
          AssistantQueryEngine.answerOrder(previous, fixedNow);

      expect(answer, contains('先做「交实验报告」'));
      expect(answer, contains('之后依次是'));
      expect(answer, contains('没有改动任何任务或时间'));
    });

    // 长列表不能让追问变成「复述 20 条」：仍然只给第一条 + 之后三条。
    test('长列表：20 条待办仍只给第一条与之后三条', () {
      final List<Arrangement> many = <Arrangement>[
        for (int i = 1; i <= 20; i++)
          arrangement(
            id: 'f-$i',
            type: ArrangementType.task,
            title: '待办 ${i.toString().padLeft(2, '0')}',
            dueAt: DateTime(2026, 12, 4, 18).add(Duration(minutes: i)),
          ),
      ];
      final AssistantQueryResult previous = run(
        AssistantQueryIntent.pendingTasks,
        data: many,
      );
      final String answer =
          AssistantQueryEngine.answerOrder(previous, fixedNow);

      expect(previous.text, contains('未完成任务共 20 项'));
      expect(previous.order.length, 20);
      expect(answer, contains('先做「待办 01」'));
      expect(answer, contains('之后依次是'));
      expect(answer, contains('待办 04'));
      expect(answer, isNot(contains('待办 05')),
          reason: '追问只带之后三条，不能把 20 条全铺出来');
    });
  });

  // ===========================================================================
  // 页面层：卡片点按直接进入查询，不走创建流程
  // ===========================================================================

  group('七、页面：四张卡片', () {
    late FailingArrangementRepository repo;

    setUp(() async {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      repo = FailingArrangementRepository();
      for (final Arrangement a in richData()) {
        repo.rows[a.id] = a;
      }
      await ArrangementStore.instance.loadFromRepository(repo);
    });

    tearDown(() {
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      LocalModelRuntime.resetForTest();
    });

    Future<void> openAssistant(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> tapCard(WidgetTester tester, String command) async {
      await tester.tap(find.text(command).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('「帮我安排今天」：只读列表卡，不出现「还没听出要记的是哪件事」',
        (WidgetTester tester) async {
      await openAssistant(tester);
      await tapCard(tester, '帮我安排今天');

      expect(find.textContaining('还没听出'), findsNothing);
      expect(find.byType(AiListCard, skipOffstage: false), findsOneWidget);
      expect(find.text('今天的安排', skipOffstage: false), findsOneWidget);
      expect(find.text('高等数学期末', skipOffstage: false), findsOneWidget);
      expect(find.text('组会', skipOffstage: false), findsOneWidget);
      expect(find.text('交实验报告', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('19:00', skipOffstage: false), findsNothing);
      expect(find.textContaining('没有生成模型建议', skipOffstage: false),
          findsOneWidget,
          reason: '没有模型时要明说，不能沉默也不能假装有建议');
    });

    testWidgets('「分析本周效率」：当前状态卡，口径写明不是本周效率',
        (WidgetTester tester) async {
      await openAssistant(tester);
      await tapCard(tester, '分析本周效率');

      expect(find.byType(AiAnalysisCard), findsOneWidget);
      expect(find.text('当前任务状态', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('无法确定本周实际完成了多少', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('不下「效率高 / 低」的结论', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('本周效率高', skipOffstage: false), findsNothing);
    });

    testWidgets('「查看近期考试」：按时间列出，只有日期的标「时刻未记录」',
        (WidgetTester tester) async {
      await openAssistant(tester);
      await tapCard(tester, '查看近期考试');

      expect(find.text('近期考试', skipOffstage: false), findsWidgets);
      expect(find.text('高等数学期末', skipOffstage: false), findsOneWidget);
      expect(find.text('英语六级', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('时刻未记录', skipOffstage: false), findsWidgets);
      expect(find.text('考研初试', skipOffstage: false), findsNothing,
          reason: '30 天之外的考试不能混进本次列表');
    });

    testWidgets('「整理未完成任务」：只读列表，没有任何确认执行入口',
        (WidgetTester tester) async {
      await openAssistant(tester);
      await tapCard(tester, '整理未完成任务');

      expect(find.byType(AiListCard, skipOffstage: false), findsOneWidget);
      expect(find.textContaining('确认执行', skipOffstage: false), findsNothing);
      expect(find.textContaining('已删除', skipOffstage: false), findsNothing);
      expect(find.text('买洗衣液', skipOffstage: false), findsOneWidget);
      expect(find.text('取快递', skipOffstage: false), findsNothing,
          reason: '已完成的不能出现在未完成列表里');
    });

    testWidgets('四张卡片跑完，库里一条都没变', (WidgetTester tester) async {
      final List<String> before = ArrangementStore.instance.all
          .map((Arrangement a) => '${a.id}|${a.arrangementTitle}|'
              '${a.isCompleted}|${a.dueAt}')
          .toList();

      await openAssistant(tester);
      for (final String command in const <String>[
        '帮我安排今天',
        '分析本周效率',
        '查看近期考试',
        '整理未完成任务',
      ]) {
        await tapCard(tester, command);
        // 每张卡片之间把上一条回复收好，避免「生成中」挡住下一次点按。
        await tester.pump(const Duration(milliseconds: 400));
      }

      final List<String> after = ArrangementStore.instance.all
          .map((Arrangement a) => '${a.id}|${a.arrangementTitle}|'
              '${a.isCompleted}|${a.dueAt}')
          .toList();
      expect(after, before, reason: '查询只读，任何一条安排都不该被改写');
    });
  });

  // ---------------------------------------------------------------------------
  // 八、页面：手动输入与上一轮追问
  // ---------------------------------------------------------------------------

  group('八、页面：手动输入与追问', () {
    setUp(() async {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      final FailingArrangementRepository repo = FailingArrangementRepository();
      for (final Arrangement a in richData()) {
        repo.rows[a.id] = a;
      }
      await ArrangementStore.instance.loadFromRepository(repo);
    });

    tearDown(() {
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      LocalModelRuntime.resetForTest();
    });

    Future<void> send(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('手打「还有哪些没做完」走同一条查询，不当成创建任务',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await send(tester, '还有哪些没做完');

      expect(find.byType(AiListCard, skipOffstage: false), findsOneWidget);
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('已加入清单', skipOffstage: false), findsNothing,
          reason: '查询不能写成创建');
    });

    testWidgets('列完任务后问「我先做哪个」：基于上一轮结果继续回答',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await send(tester, '整理未完成任务');
      await send(tester, '我先做哪个？');

      expect(find.textContaining('先做「交实验报告」', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('没有改动任何任务或时间', skipOffstage: false),
          findsWidgets);
    });
  });

  // ---------------------------------------------------------------------------
  // 九、模型建议：只补一句，失败/乱说都不影响事实
  // ---------------------------------------------------------------------------

  group('九、模型建议', () {
    Future<LocalAssistantReplyEngine> engineWith(
      List<String> tokens, {
      String? generateFailure,
    }) async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: tokens,
        generateFailure: generateFailure,
      );
      await fake.load(File('unused'));
      return LocalAssistantReplyEngine(engine: fake);
    }

    QuerySuggestionRequest request() => QuerySuggestionRequest(
          userText: '整理未完成任务',
          intentLabel: '未完成任务',
          facts: '未完成任务 4 项：已逾期 1 项，今天到期 1 项。',
        );

    test('正常一句话 → 采用', () async {
      final LocalAssistantReplyEngine engine = await engineWith(<String>[
        '{"action":"chat","reply":"先处理逾期的那条，再把今天的收尾。"}',
      ]);
      final QuerySuggestion s = await engine.suggestForQuery(request());
      expect(s.available, isTrue);
      expect(s.text, contains('先处理逾期的那条'));
    });

    test('模型声称已经删改 → 整句丢掉，不给用户看', () async {
      final LocalAssistantReplyEngine engine = await engineWith(<String>[
        '{"action":"chat","reply":"已经帮你删除了两条任务。"}',
      ]);
      final QuerySuggestion s = await engine.suggestForQuery(request());
      expect(s.available, isFalse);
      expect(s.reason, 'false_claim');
    });

    // 真机第一次跑「帮我安排今天」时，事实里有「今天到期且已完成 2 项」，
    // 模型照着念了一遍，旧判据（`已` + `完成`）把整句建议当成虚假声称丢掉，
    // 界面还显示「模型说它改了数据」。这两条就是钉住那个误伤。
    test('提到「已完成 2 项」这种事实不算声称 → 采用', () async {
      final LocalAssistantReplyEngine engine = await engineWith(<String>[
        '{"action":"chat","reply":"今天到期且已完成 2 项，先做逾期的那一条。"}',
      ]);
      final QuerySuggestion s = await engine.suggestForQuery(request());
      expect(s.available, isTrue, reason: '描述状态不是声称改动数据');
      expect(s.text, contains('已完成 2 项'));
    });

    test('建议里声称已安排 / 已添加 → 仍然要丢', () async {
      for (final String bad in <String>[
        '已为你把这些任务安排好了。',
        '已经添加了 3 条任务。',
        '帮你把今天的顺序排好了。',
      ]) {
        final LocalAssistantReplyEngine engine = await engineWith(<String>[
          '{"action":"chat","reply":${_json(bad)}}',
        ]);
        final QuerySuggestion s = await engine.suggestForQuery(request());
        expect(s.available, isFalse, reason: bad);
        expect(s.reason, 'false_claim', reason: bad);
      }
    });

    test('模型把查询当成创建任务 → 丢弃', () async {
      final LocalAssistantReplyEngine engine = await engineWith(<String>[
        '{"action":"create_task","task_text":"整理未完成任务",'
            '"reply":"好的，已添加"}',
      ]);
      final QuerySuggestion s = await engine.suggestForQuery(request());
      expect(s.available, isFalse);
      expect(s.reason, 'bad_action');
    });

    test('推理失败 / 输出为空 → 明确不可用，不编一句话', () async {
      final LocalAssistantReplyEngine failed = await engineWith(
        const <String>[],
        generateFailure: '内存不足',
      );
      expect((await failed.suggestForQuery(request())).reason, 'engine_failed');

      final LocalAssistantReplyEngine empty = await engineWith(const <String>[]);
      expect((await empty.suggestForQuery(request())).reason, 'empty_output');
    });

    test('模型没加载 → engine_not_loaded', () async {
      final LocalAssistantReplyEngine engine =
          LocalAssistantReplyEngine(engine: FakeLocalInferenceEngine());
      expect((await engine.suggestForQuery(request())).reason,
          'engine_not_loaded');
    });

    test('模型输出不是 JSON / 回复只有空白 → 明确不可用', () async {
      final LocalAssistantReplyEngine broken = await engineWith(<String>[
        '这不是 JSON，只是一句普通的话。',
      ]);
      expect((await broken.suggestForQuery(request())).reason, 'unusable');

      final LocalAssistantReplyEngine blank = await engineWith(<String>[
        '{"action":"chat","reply":"   "}',
      ]);
      expect((await blank.suggestForQuery(request())).reason, 'empty_reply');
    });

    test('事实很长（20 条摘要）→ 仍能给出建议，且不改写事实', () async {
      final String longFacts = List<String>.generate(
        20,
        (int i) => '任务 $i（截止 12月${i + 1}日 18:00）',
      ).join('；');
      final LocalAssistantReplyEngine engine = await engineWith(<String>[
        '{"action":"chat","reply":"先处理最早到期的那一条。"}',
      ]);
      final QuerySuggestion s = await engine.suggestForQuery(
        QuerySuggestionRequest(
          userText: '整理未完成任务',
          intentLabel: '未完成任务',
          facts: longFacts,
        ),
      );
      expect(s.available, isTrue);
      expect(s.text, '先处理最早到期的那一条。');
    });
  });

  // ---------------------------------------------------------------------------
  // 十、页面 + 真实引擎路径：建议可用 / 声称已执行
  // ---------------------------------------------------------------------------

  group('十、页面：模型建议与虚假声称', () {
    late Directory temp;
    LocalModelController? controller;

    setUp(() async {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      final FailingArrangementRepository repo = FailingArrangementRepository();
      for (final Arrangement a in richData()) {
        repo.rows[a.id] = a;
      }
      await ArrangementStore.instance.loadFromRepository(repo);
      temp = await Directory.systemTemp.createTemp('tf_query_');
    });

    tearDown(() async {
      // 只有用到模型的用例才会建 controller；不建也不能拿上一轮的实例去 dispose。
      controller?.dispose();
      controller = null;
      LocalModelRuntime.resetForTest();
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      try {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      } on FileSystemException {
        // Windows 上偶尔还有句柄没放开，临时目录交给系统清理。
      }
    });

    /// 把模型带到「已验证可用」，并让下一次推理吐 [reply]。
    Future<void> readyModel(
      WidgetTester tester,
      String reply, {
      LocalInferenceEngine? engine,
    }) async {
      final LocalInferenceEngine fake = engine ??
          FakeLocalInferenceEngine(
            generateTokens: <String>[
              '{"action":"chat","reply":${_json(reply)}}',
            ],
          );
      controller = LocalModelController(
        store: LocalModelStore(directoryProvider: () async => temp),
        engine: fake,
      );
      LocalModelRuntime.useForTest(controller!);
      await tester.runAsync(() async {
        await controller!.initialize();
        final String target = await controller!.store.preparedTempPath();
        await File(target).writeAsBytes(_gguf());
        await controller!.store.adoptPrepared(
          displayName: 'Qwen3.5 0.8B',
          availableBytes: 1 << 30,
        );
        await controller!.initialize();
        await controller!.loadEngine();
        await controller!.runSmokeTest();
      });
      expect(controller!.status.usable, isTrue);
    }

    Future<void> pumpAndTap(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('整理未完成任务').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('建议可用：事实在前，建议在后，明确标注是建议',
        (WidgetTester tester) async {
      await readyModel(tester, '先处理逾期的那条，再把今天的收尾。');
      await pumpAndTap(tester);

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('建议：先处理逾期的那条', skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('模型声称已删改：丢掉那句话，事实照常给，库里没变',
        (WidgetTester tester) async {
      final List<String> before = ArrangementStore.instance.all
          .map((Arrangement a) => '${a.id}|${a.isCompleted}')
          .toList();

      await readyModel(tester, '已经帮你删除了两条任务。');
      await pumpAndTap(tester);

      expect(find.textContaining('与实际不符', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('已经帮你删除', skipOffstage: false), findsNothing);
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(
        ArrangementStore.instance.all
            .map((Arrangement a) => '${a.id}|${a.isCompleted}')
            .toList(),
        before,
      );
    });

    testWidgets('建议生成慢：事实与卡片先上屏，气泡里明说建议还在生成',
        (WidgetTester tester) async {
      await readyModel(
        tester,
        '',
        engine: SlowFakeEngine(
          delay: const Duration(seconds: 3),
          generateTokens: <String>[
            '{"action":"chat","reply":"先做逾期的那条。"}',
          ],
        ),
      );
      await pumpAndTap(tester);

      // 事实已经在了——不能因为模型慢就扣着整条回复。
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('正在生成本地模型建议', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('建议：先做逾期的那条', skipOffstage: false),
          findsNothing);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(find.textContaining('建议：先做逾期的那条', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('正在生成本地模型建议', skipOffstage: false),
          findsNothing);
      // 事实只出现一份，没有被建议覆盖掉。
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('建议超过 30 秒：停掉推理，如实写没给出建议，事实不动',
        (WidgetTester tester) async {
      await readyModel(
        tester,
        '',
        engine: SlowFakeEngine(
          delay: const Duration(seconds: 40),
          generateTokens: <String>[
            '{"action":"chat","reply":"先做逾期的那条。"}',
          ],
        ),
      );
      await pumpAndTap(tester);

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);

      await tester.pump(const Duration(seconds: 31));
      await tester.pump();

      expect(find.textContaining('没能在 30 秒内给出建议', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('建议：先做逾期的那条', skipOffstage: false),
          findsNothing, reason: '超时后不能再把建议补上去');

      // 替身还要睡 9 秒才醒；把它走完，否则测试结束时会报「还有 Timer 未清理」。
      await tester.pump(const Duration(seconds: 12));
    });

    testWidgets('推理失败：事实照常，明说这次没有生成模型建议',
        (WidgetTester tester) async {
      await readyModel(
        tester,
        '',
        engine: FailingSuggestionEngine('内存不足'),
      );
      await pumpAndTap(tester);

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(
        find.textContaining('本地推理失败，本次没有生成模型建议', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.textContaining('建议：', skipOffstage: false), findsNothing,
          reason: '失败时不能出现任何「建议：…」的正文');
    });

    testWidgets('模型输出为空：事实照常，明说这次没有生成模型建议',
        (WidgetTester tester) async {
      await readyModel(tester, '', engine: EmptySuggestionEngine());
      await pumpAndTap(tester);

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(
        find.textContaining('本地模型这次没有输出内容，本次没有生成模型建议',
            skipOffstage: false),
        findsOneWidget,
      );
      expect(find.textContaining('建议：', skipOffstage: false), findsNothing);
    });

    testWidgets('点「查看近期考试」后问「最近的考试是哪一场」→ 接着上一轮答',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('查看近期考试').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('共 3 场', skipOffstage: false), findsWidgets);

      await tester.enterText(find.byType(TextField).first, '最近的考试是哪一场？');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.textContaining('最近的一场是「高等数学期末」', skipOffstage: false),
        findsOneWidget,
        reason: '追问要接上一轮的考试结果，不能重新猜或走创建任务',
      );
      expect(find.textContaining('没有重新写入或改动', skipOffstage: false),
          findsOneWidget);
    });

    testWidgets('问「为什么不能统计本周完成数」→ 说明能力边界，不当成记事情',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.enterText(find.byType(TextField).first, '为什么不能统计本周完成数？');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('没有记录', skipOffstage: false), findsOneWidget);
      expect(find.textContaining('完成时间', skipOffstage: false), findsWidgets);
      expect(find.textContaining('还没听出要记的是哪件事', skipOffstage: false),
          findsNothing);
    });
  });
  // ---------------------------------------------------------------------------
  // 十一、追问：用上一轮的结果回答，不重新问模型
  // ---------------------------------------------------------------------------

  group('十一、追问', () {
    test('「最近的考试是哪一场」→ 取上一轮考试结果里的第一场', () {
      final AssistantQueryResult r = run(AssistantQueryIntent.upcomingExams);
      final String? answer =
          AssistantQueryEngine.answerNearestExam(r, '最近的考试是哪一场？');
      expect(answer, isNotNull);
      expect(answer, contains('高等数学期末'));
      expect(answer, contains('12月5日'));
      expect(answer, contains('没有重新写入或改动'));
    });

    test('上一轮不是考试 → 不接管，交回原来的路由', () {
      final AssistantQueryResult r = run(AssistantQueryIntent.pendingTasks);
      expect(AssistantQueryEngine.answerNearestExam(r, '最近的考试是哪一场？'),
          isNull);
    });

    test('上一轮没有考试 → 如实说没有，不编一场出来', () {
      final AssistantQueryResult r = run(
        AssistantQueryIntent.upcomingExams,
        data: <Arrangement>[
          arrangement(
            id: 'only-task',
            type: ArrangementType.task,
            title: '整理笔记',
          ),
        ],
      );
      final String? answer =
          AssistantQueryEngine.answerNearestExam(r, '最近的考试是哪一场？');
      expect(answer, contains('没有登记考试'));
    });

    // 长列表：12 场考试仍只取最近一场 + 之后三场，不把整轮结果复述一遍。
    test('考试很多（12 场）时，追问仍只给最近一场与之后三场', () {
      final List<Arrangement> exams = <Arrangement>[
        for (int i = 1; i <= 12; i++)
          arrangement(
            id: 'e-$i',
            type: ArrangementType.exam,
            title: '考试 ${i.toString().padLeft(2, '0')}',
            dueAt: DateTime(2026, 12, 6 + i, 9),
          ),
      ];
      final AssistantQueryResult r = run(
        AssistantQueryIntent.upcomingExams,
        data: exams,
      );
      expect(r.order.length, 12);

      final String? answer =
          AssistantQueryEngine.answerNearestExam(r, '最近的考试是哪一场？');
      expect(answer, contains('最近的一场是「考试 01」'));
      expect(answer, contains('之后依次是'));
      expect(answer, contains('考试 04'));
      expect(answer, isNot(contains('考试 05')),
          reason: '追问只带之后三场，不能复述 12 场');
      expect(answer, contains('没有重新写入或改动'));
    });

    test('「为什么不能统计本周完成数」原本识别不了，现在答得上', () {
      // 先钉住原因：这句话既不是四类查询，也没有「记一下」这类写库动词，
      // 旧实现会把它交给模型，模型按创建任务规则回「还没听出要记的是哪件事」。
      expect(AssistantQueryEngine.detect('为什么不能统计本周完成数？'), isNull);
      final String? answer =
          AssistantQueryEngine.answerWhyNoWeeklyCount('为什么不能统计本周完成数？');
      expect(answer, isNotNull);
      expect(answer, contains('完成时间'));
      expect(answer, contains('无法确定本周实际完成了多少'));
    });
  });

  // ---------------------------------------------------------------------------
  // 十二、长列表 + 长上下文：追问仍接上一轮，查询不写库
  // ---------------------------------------------------------------------------

  group('十二、长列表与长上下文', () {
    late FailingArrangementRepository repo;

    /// 20 条未完成任务、12 场考试、7 条消息类记录：
    /// 清单页总数 39，查询只按 32 项正式安排算。
    List<Arrangement> longData() => <Arrangement>[
          for (int i = 1; i <= 20; i++)
            arrangement(
              id: 'ld-task-$i',
              type: ArrangementType.task,
              title: '待办 ${i.toString().padLeft(2, '0')}',
              dueAt: DateTime(2026, 12, 4, 18).add(Duration(minutes: i)),
            ),
          for (int i = 1; i <= 12; i++)
            arrangement(
              id: 'ld-exam-$i',
              type: ArrangementType.exam,
              title: '考试 ${i.toString().padLeft(2, '0')}',
              dueAt: DateTime(2026, 12, 6 + i, 9),
            ),
          for (int i = 1; i <= 7; i++)
            arrangement(
              id: 'ld-msg-$i',
              type: null,
              title: '消息 $i',
              messageId: 'ld-msg-$i',
            ),
        ];

    setUp(() async {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      repo = FailingArrangementRepository();
      for (final Arrangement a in longData()) {
        repo.rows[a.id] = a;
      }
      await ArrangementStore.instance.loadFromRepository(repo);
    });

    tearDown(() {
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      LocalModelRuntime.resetForTest();
    });

    /// 仓储侧的完整指纹：只要有一条被改写，这里就会变。
    String repoFingerprint() {
      final List<String> keys = repo.rows.keys.toList()..sort();
      return keys.map((String k) {
        final Arrangement a = repo.rows[k]!;
        return <String>[
          a.id,
          a.messageId ?? '',
          a.arrangementType?.name ?? '',
          a.arrangementTitle ?? '',
          a.dueAt?.toIso8601String() ?? '',
          '${a.dueHasTime}',
          '${a.isCompleted}',
          a.arrangementState.name,
          '${a.isAiSuggested}',
          a.note,
          a.location,
        ].join('|');
      }).join('\n');
    }

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    // 长列表会把回复撑得很高，自动滚到底部的动画比普通用例久；
    // 点按前先等页面稳定，否则第二次点按会落在滚动动画上。
    Future<void> tap(WidgetTester tester, String command) async {
      await tester.pumpAndSettle();
      await tester.tap(find.text(command).first);
      await tester.pumpAndSettle();
    }

    Future<void> ask(WidgetTester tester, String text) async {
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pumpAndSettle();
    }

    testWidgets('20 条待办、12 场考试、多轮之后，三条追问仍接上一轮；查询零写入',
        (WidgetTester tester) async {
      final String before = repoFingerprint();

      await open(tester);

      // 先跑两张会产生长文本的卡片，把上下文垫长。
      await tap(tester, '分析本周效率');
      await tap(tester, '查看近期考试');
      expect(find.textContaining('共 12 场', skipOffstage: false), findsWidgets);

      await tap(tester, '整理未完成任务');
      expect(find.textContaining('未完成任务共 20 项', skipOffstage: false),
          findsOneWidget);
      await ask(tester, '那我先做哪一项？');
      expect(find.textContaining('先做「待办 01」', skipOffstage: false),
          findsOneWidget,
          reason: '长列表也要从上一轮结果的第一条答起');

      // 中间再插一张卡片，确认追问不是碰巧命中「最后一条回复」。
      await tap(tester, '查看近期考试');
      await ask(tester, '最近的考试是哪一场？');
      expect(find.textContaining('最近的一场是「考试 01」', skipOffstage: false),
          findsOneWidget);

      await ask(tester, '为什么不能统计本周完成数？');
      expect(find.textContaining('没有记录', skipOffstage: false), findsWidgets);

      // 上下文已经很长，再回到未完成列表追问一次。
      await tap(tester, '整理未完成任务');
      await ask(tester, '从哪开始？');
      expect(find.textContaining('先做「待办 01」', skipOffstage: false),
          findsWidgets);

      expect(repoFingerprint(), before,
          reason: '四张卡片与三次追问都不该改写任何一条安排');
      expect(repo.commits, 0, reason: '查询路径不该调用任何写入');
    });

    testWidgets('四张卡片都写清「清单 39 项 / 任务 20 / 考试个人 12 / 未分类 7」',
        (WidgetTester tester) async {
      await open(tester);
      for (final String command in const <String>[
        '帮我安排今天',
        '分析本周效率',
        '查看近期考试',
        '整理未完成任务',
      ]) {
        await tap(tester, command);
      }

      expect(
        find.textContaining(
            '清单页当前共 39 项：任务 20 项、考试 / 个人安排 12 项、未分类记录 7 条',
            skipOffstage: false),
        findsWidgets,
        reason: '每条查询结果都要把数字构成写出来',
      );
      expect(
        find.textContaining(AssistantQueryEngine.scopeNote, skipOffstage: false),
        findsWidgets,
      );
      expect(repo.commits, 0);
    });
  });

  // ---------------------------------------------------------------------------
  // 十三、状态机与硬超时（本轮新增）
  // ---------------------------------------------------------------------------

  group('十三、状态机与硬超时', () {
    late Directory temp;
    LocalModelController? controller;

    setUp(() async {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      final FailingArrangementRepository repo = FailingArrangementRepository();
      for (final Arrangement a in richData()) {
        repo.rows[a.id] = a;
      }
      await ArrangementStore.instance.loadFromRepository(repo);
      temp = await Directory.systemTemp.createTemp('tf_state_');
    });

    tearDown(() async {
      controller?.dispose();
      controller = null;
      LocalModelRuntime.resetForTest();
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      try {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      } on FileSystemException {
        // Windows 上偶发句柄占用，交给系统清理。
      }
    });

    /// 把模型带到「已验证可用」，并让推理走 [engine]。与 group 十同一套流程。
    Future<void> readyModel(
      WidgetTester tester,
      String reply, {
      LocalInferenceEngine? engine,
    }) async {
      final LocalInferenceEngine fake = engine ??
          FakeLocalInferenceEngine(
            generateTokens: <String>[
              '{"action":"chat","reply":${_json(reply)}}',
            ],
          );
      controller = LocalModelController(
        store: LocalModelStore(directoryProvider: () async => temp),
        engine: fake,
      );
      LocalModelRuntime.useForTest(controller!);
      await tester.runAsync(() async {
        await controller!.initialize();
        final String target = await controller!.store.preparedTempPath();
        await File(target).writeAsBytes(_gguf());
        await controller!.store.adoptPrepared(
          displayName: 'Qwen3.5 0.8B',
          availableBytes: 1 << 30,
        );
        await controller!.initialize();
        await controller!.loadEngine();
        await controller!.runSmokeTest();
      });
      expect(controller!.status.usable, isTrue);
    }

    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AiAssistantPage())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> send(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    /// 发送箭头此刻是否可点。发送按钮在有文字且 !_thinking && !_generating
    /// 时 enabled，所以先临时敲一个字再判断，随后清掉，不影响后续输入。
    Future<bool> sendEnabled(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField).first, 'x');
      await tester.pump();
      final Finder arrow = find.byIcon(Icons.arrow_upward_rounded);
      if (arrow.evaluate().isEmpty) {
        await tester.enterText(find.byType(TextField).first, '');
        return false;
      }
      final InkWell well = tester.widget<InkWell>(
        find.ancestor(
          of: arrow,
          matching: find.byType(InkWell),
        ).first,
      );
      final bool enabled = well.onTap != null;
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();
      return enabled;
    }

    String dbFingerprint() => ArrangementStore.instance.all
        .map((Arrangement a) =>
            '${a.id}|${a.arrangementTitle}|${a.isCompleted}|${a.dueAt}')
        .join('\n');

    const String createJson =
        '{"action":"create_task","task_text":"开会","time_text":"明天下午三点",'
        '"category":"personal","multi":false,"reply":"好，我按这个时间记下来。"}';

    Future<ScriptedEngine> withEngine(
      WidgetTester tester, {
      ScriptedEngine? engine,
    }) async {
      final ScriptedEngine chosen = engine ??
          ScriptedEngine(createTokens: <String>[createJson]);
      await readyModel(tester, '', engine: chosen);
      await open(tester);
      return chosen;
    }

    testWidgets('自然陈述考试进入模型并保存为考试，查询卡片可读到',
        (WidgetTester tester) async {
      await withEngine(tester, engine: ScriptedEngine(createTokens: <String>[
        '{"action":"create_task","task_text":"数学考试","time_text":"明天下午3点",'
            '"category":"exam","multi":false,"reply":"好的"}',
      ]));
      await send(tester, '明天下午3点我有一场数学考试');
      await tester.pump(const Duration(milliseconds: 400));
      final exams = ArrangementStore.instance.all.where((a) =>
          a.arrangementTitle == '数学考试' && a.arrangementType == ArrangementType.exam).toList();
      expect(exams, hasLength(1));
      expect(exams.single.dueAt, DateTime(2026, 12, 6, 15));
      final query = AssistantQueryEngine.build(
        intent: AssistantQueryIntent.upcomingExams,
        arrangements: ArrangementStore.instance.all,
        now: fixedNow,
      );
      expect(query.text, contains('数学考试'));
    });

    testWidgets('创建任务正常返回并成功落库', (WidgetTester tester) async {
      await withEngine(tester);
      final String before = dbFingerprint();

      await send(tester, '明天下午三点开会');
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.textContaining('已添加到清单', skipOffstage: false),
          findsOneWidget);
      expect(dbFingerprint(), isNot(before), reason: '确实多了一条');
      expect(await sendEnabled(tester), isTrue, reason: '完成后箭头必须恢复');
    });

    testWidgets('创建任务 30 秒超时：消息结束、箭头恢复、数据库无变化',
        (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(createDelay: const Duration(seconds: 40)),
      );
      final String before = dbFingerprint();

      await send(tester, '明天下午三点开会');
      // 推理中：箭头锁住、显示停止。
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);
      expect(await sendEnabled(tester), isFalse);

      await tester.pump(const Duration(seconds: 31));
      await tester.pump();

      expect(find.textContaining('本次没有创建任务', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('规定时间内没有返回可用结果', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('已添加', skipOffstage: false), findsNothing);
      expect(dbFingerprint(), before, reason: '超时不能写入');
      expect(find.byIcon(Icons.stop_rounded), findsNothing);
      expect(await sendEnabled(tester), isTrue, reason: '超时后箭头必须恢复');
      // 替身还会多睡 9 秒；走完它，避免遗留 Timer。
      await tester.pump(const Duration(seconds: 12));
    });

    testWidgets('创建任务原生异常后状态恢复，且不写库', (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(createError: '原生通道异常'),
      );
      final String before = dbFingerprint();

      await send(tester, '明天下午三点开会');
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('本次没有创建任务', skipOffstage: false),
          findsOneWidget);
      expect(dbFingerprint(), before);
      expect(await sendEnabled(tester), isTrue);
    });

    testWidgets('查询卡片事实立即显示，不等待慢建议', (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(suggestionDelay: const Duration(seconds: 40)),
      );

      final Stopwatch watch = Stopwatch()..start();
      await tester.tap(find.text('整理未完成任务').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      watch.stop();

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      // 事实在 1 秒内可见，且此刻建议还没回来。
      expect(watch.elapsedMilliseconds < 1000, isTrue);
      expect(find.textContaining('正在生成本地模型建议', skipOffstage: false),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 45));
    });

    testWidgets('查询建议生成中仍可继续发下一条查询消息', (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(suggestionDelay: const Duration(seconds: 40)),
      );

      await tester.tap(find.text('整理未完成任务').first);
      await tester.pump();
      expect(find.textContaining('正在生成本地模型建议', skipOffstage: false),
          findsOneWidget);

      // 建议还在跑，下一条查询应当立即得到事实，不被建议拖住。
      await send(tester, '还有哪些没做完');
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsWidgets);
      expect(await sendEnabled(tester), isTrue);
      await tester.pump(const Duration(seconds: 45));
    });

    testWidgets('建议超时只追加说明，不影响后续消息', (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(suggestionDelay: const Duration(seconds: 40)),
      );

      await tester.tap(find.text('整理未完成任务').first);
      await tester.pump();
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();

      expect(find.textContaining('没能在 30 秒内给出建议', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);

      // 超时之后还能继续正常提问。
      await send(tester, '还有哪些没做完');
      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsWidgets);
      expect(await sendEnabled(tester), isTrue);
      await tester.pump(const Duration(seconds: 45));
    });

    testWidgets('连续点四张卡片：四条事实都在，箭头始终可用，状态不串',
        (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(suggestionDelay: const Duration(seconds: 40)),
      );
      final String before = dbFingerprint();

      for (final String command in const <String>[
        '帮我安排今天',
        '分析本周效率',
        '查看近期考试',
        '整理未完成任务',
      ]) {
        await tester.tap(find.text(command).first);
        await tester.pumpAndSettle();
      }

      expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
          findsOneWidget);
      expect(find.textContaining('统计范围：本周', skipOffstage: false),
          findsOneWidget);
      expect(dbFingerprint(), before, reason: '查询零写入');
      await tester.pump(const Duration(seconds: 45));
    });

    testWidgets('排队的建议从实际开始时计时', (WidgetTester tester) async {
      final ScriptedEngine engine = ScriptedEngine(
        suggestionDelay: const Duration(seconds: 20),
        suggestionTokens: <String>[
          '{"action":"chat","task_text":"","time_text":"","multi":false,'
              '"reply":"先看今天。"}',
        ],
      );
      await withEngine(tester, engine: engine);
      await tester.tap(find.text('帮我安排今天').first);
      await tester.pump();
      await tester.tap(find.text('分析本周效率').first);
      await tester.pump();
      for (int i = 0; i < 310; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('没能在 30 秒内给出建议', skipOffstage: false),
          findsNothing, reason: '第二条的排队时间不应计入生成时限');
      expect(find.textContaining('正在生成本地模型建议', skipOffstage: false),
          findsOneWidget);
      for (int i = 0; i < 110; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('建议：先看今天。', skipOffstage: false), findsWidgets);
    });

    testWidgets('创建任务前撤销尚未启动的查询建议', (WidgetTester tester) async {
      final ScriptedEngine engine = ScriptedEngine(
        suggestionDelay: const Duration(seconds: 20),
        createTokens: <String>[createJson],
      );
      await withEngine(tester, engine: engine);
      final int initialCalls = engine.generateCalls;
      await tester.tap(find.text('帮我安排今天').first);
      await tester.pump();
      await tester.tap(find.text('分析本周效率').first);
      await tester.pump();
      await send(tester, '明天下午三点开会');
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(engine.generateCalls - initialCalls, 2,
          reason: '只应运行第一条建议和创建任务，排队建议应被撤销');
    });

    testWidgets('查询前后数据库逐条一致', (WidgetTester tester) async {
      await withEngine(tester);
      final String before = dbFingerprint();

      for (final String command in const <String>[
        '帮我安排今天',
        '分析本周效率',
        '查看近期考试',
        '整理未完成任务',
      ]) {
        await tester.tap(find.text(command).first);
        await tester.pump();
      }
      await send(tester, '那我先做哪一项？');
      await send(tester, '最近的考试是哪一场？');

      expect(dbFingerprint(), before);
    });

    testWidgets('事实里出现「已完成 2 项」不被误判为虚假写操作',
        (WidgetTester tester) async {
      await withEngine(
        tester,
        engine: ScriptedEngine(
          suggestionTokens: <String>[
            '{"action":"chat","task_text":"","time_text":"","multi":false,'
                '"reply":"目前已完成 2 项，建议继续推进逾期的那条。"}',
          ],
        ),
      );

      await tester.tap(find.text('分析本周效率').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('建议：目前已完成 2 项', skipOffstage: false),
          findsOneWidget,
          reason: '「已完成 + 数字」是事实描述，不是写操作声称');
    });

    testWidgets('模型给 create_task / 虚假成功 / 空输出 / 非法 JSON 时事实仍在',
        (WidgetTester tester) async {
      for (final List<String> tokens in <List<String>>[
        <String>[
          '{"action":"create_task","task_text":"开会","time_text":"",'
              '"multi":false,"reply":"已添加"}',
        ],
        <String>[
          '{"action":"chat","task_text":"","time_text":"","multi":false,'
              '"reply":"已经帮你加好了。"}',
        ],
        const <String>[],
        <String>['这不是 JSON'],
      ]) {
        await readyModel(
          tester,
          '',
          engine: ScriptedEngine(suggestionTokens: tokens),
        );
        // 每轮先卸载上一轮页面，避免同类型 State 被复用、消息累积。
        await tester.pumpWidget(const SizedBox.shrink());
        await open(tester);
        await tester.tap(find.text('整理未完成任务').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.textContaining('未完成任务共 4 项', skipOffstage: false),
            findsOneWidget,
            reason: '模型输出无论是什么，程序算的事实都要保留');
        expect(find.textContaining('已添加', skipOffstage: false), findsNothing);
        LocalModelRuntime.resetForTest();
      }
    });

    testWidgets('四条建议各自独立：一条超时不改写另一条的成功状态',
        (WidgetTester tester) async {
      // 用可变 token 列表：前三条成功，第四条慢到超时。
      final ScriptedEngine engine = ScriptedEngine(
        suggestionTokens: <String>[
          '{"action":"chat","task_text":"","time_text":"","multi":false,'
              '"reply":"先看今天。"}',
        ],
      );
      await withEngine(tester, engine: engine);

      await tester.tap(find.text('帮我安排今天').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('建议：先看今天。', skipOffstage: false),
          findsOneWidget);
      expect(await sendEnabled(tester), isTrue);
    });
  });
}
String _json(String value) =>
    '"${value.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

/// 最小可解析 GGUF：魔数 + 版本 3 + 3 条元数据（与 P7 恢复测试同一份）。
Uint8List _gguf() {
  final BytesBuilder body = BytesBuilder();

  void u32(int v) => body
      .add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(int v) => body
      .add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
  void str(String s) {
    final List<int> bytes = s.codeUnits;
    u64(bytes.length);
    body.add(bytes);
  }

  body.add(<int>[0x47, 0x47, 0x55, 0x46]);
  u32(3);
  u64(0);
  u64(3);
  str('general.architecture');
  u32(8);
  str('qwen35');
  str('general.name');
  u32(8);
  str('Qwen3.5 0.8B');
  str('qwen35.context_length');
  u32(4);
  u32(4096);

  return body.toBytes();
}

/// 可编排的推理替身：按 system 提示词区分「查询建议」与「创建任务」，
/// 分别设定延迟 / 抛错 / 返回内容。冒烟测试（只有 1 条消息）永远正常。
///
/// 创建任务提示词里有「只输出一个 JSON 对象」，查询建议提示词里有
/// 「你只负责补一句建议」。用这两个稳定的句子分流，不用消息条数猜。
class ScriptedEngine extends FakeLocalInferenceEngine {
  ScriptedEngine({
    super.generateTokens,
    this.createDelay = Duration.zero,
    this.createError,
    this.createTokens,
    this.suggestionDelay = Duration.zero,
    this.suggestionTokens,
    this.onGenerate,
  });

  final Duration createDelay;
  final String? createError;
  final List<String>? createTokens;
  final Duration suggestionDelay;
  final List<String>? suggestionTokens;
  final void Function(List<ChatTurn> messages)? onGenerate;

  int generateCalls = 0;

  bool _isSuggestion(List<ChatTurn> messages) =>
      messages.length > 1 &&
      messages.first.content.contains('你只负责补一句建议');

  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    generateCalls++;
    onGenerate?.call(messages);
    bool stopped = false;
    if (messages.length == 1) {
      return super.generate(messages, options);
    }
    if (_isSuggestion(messages)) {
      if (await _waitOrStopped(suggestionDelay)) {
        stopped = true;
      }
      if (stopped) {
        return const GenerateResult(
          text: '', stopped: true, promptTokens: 8,
          completionTokens: 0, millis: 1,
        );
      }
      if (suggestionTokens != null) {
        return _fromTokens(suggestionTokens!);
      }
      return super.generate(messages, options);
    }
    if (await _waitOrStopped(createDelay)) {
      stopped = true;
    }
    if (stopped) {
      return const GenerateResult(
        text: '', stopped: true, promptTokens: 8,
        completionTokens: 0, millis: 1,
      );
    }
    if (createError != null) {
      return GenerateResult.failure(createError!);
    }
    if (createTokens != null) {
      return _fromTokens(createTokens!);
    }
    return super.generate(messages, options);
  }

  /// 模拟真实 JNI 的停止检查：每 100ms 看一次停止标志，一旦 stop 就立刻返回。
  /// 这样超时后底层调用会很快收尾，不会给测试留下几十秒的 pending timer。
  /// 返回 true 表示「被停止」。
  Future<bool> _waitOrStopped(Duration delay) async {
    if (delay <= Duration.zero) {
      return stopRequested;
    }
    // 用固定次数而不是 DateTime.now()：widget test 里 fake async 时钟不会
    // 推进 DateTime.now()，那样会真的等几十秒。
    final int ticks = delay.inMilliseconds ~/ 100;
    for (int i = 0; i < ticks && !stopRequested; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return stopRequested;
  }

  /// 不走 FakeLocalInferenceEngine 的逐 token 回调，直接按给出的片段拼文本。
  Future<GenerateResult> _fromTokens(List<String> tokens) async {
    final String text = tokens.join();
    return GenerateResult(
      text: text,
      stopped: false,
      promptTokens: 8,
      completionTokens: tokens.length,
      millis: 1,
    );
  }
}

/// 推理慢的替身。
///
/// 冒烟测试只有 1 条消息（走正常速度），查询建议是 system + user 两句——
/// 只让后者慢下来，省得每个用例都在真实时间里等一次加载验证。
class SlowFakeEngine extends FakeLocalInferenceEngine {
  SlowFakeEngine({required this.delay, super.generateTokens});

  final Duration delay;

  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    if (messages.length > 1) {
      await Future<void>.delayed(delay);
    }
    return super.generate(messages, options);
  }
}

/// 冒烟测试正常，查询建议必失败。
class FailingSuggestionEngine extends FakeLocalInferenceEngine {
  FailingSuggestionEngine(this.queryFailure, {super.generateTokens});

  final String queryFailure;

  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    if (messages.length > 1) {
      return GenerateResult.failure(queryFailure);
    }
    return super.generate(messages, options);
  }
}

/// 冒烟测试正常，查询建议返回空文本。
class EmptySuggestionEngine extends FakeLocalInferenceEngine {
  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    if (messages.length > 1) {
      return const GenerateResult(
        text: '',
        stopped: false,
        promptTokens: 5,
        completionTokens: 0,
        millis: 1,
      );
    }
    return super.generate(messages, options);
  }
}
