import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_contract.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';

/// AI 助手在**写库之前**的校验测试。
///
/// 全部用合成输入，不碰数据库、不碰真实消息。这一层的价值在于：
/// 模型输出再像模像样，也要过这些门；任何一条不通过就只能追问，
/// 不能落到用户清单里。
void main() {
  const TaskIntentValidator validator = TaskIntentValidator();

  /// 固定在 2026-12-03 20:00（周四）。
  final DateTime now = DateTime(2026, 12, 3, 20, 0);

  AssistantModelOutput out({
    String action = 'create_task',
    String task = '',
    String time = '',
    bool multi = false,
    String reply = '',
  }) {
    return AssistantModelOutput.parse(
      '{"action":"$action","task_text":"$task","time_text":"$time",'
      '"multi":$multi,"reply":"$reply"}',
    );
  }

  AssistantDecision run(
    String userText,
    AssistantModelOutput output, {
    List<String> previous = const <String>[],
    DateTime? at,
  }) {
    return validator.evaluate(
      userText: userText,
      previousUserTurns: previous,
      output: output,
      now: at ?? now,
    );
  }

  group('一、事项与时间', () {
    test('明确要求创建：通过，时间按原文解析', () {
      final AssistantDecision d = run(
        '帮我添加明天下午三点的研讨会',
        out(task: '研讨会', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '研讨会');
      expect(d.dueAt, DateTime(2026, 12, 4, 15, 0));
      expect(d.dueHasTime, isTrue);
    });

    test('阿拉伯数字与中文数字表达同一个时间时允许通过', () {
      final d = run('明天下午3点我有一场数学考试',
          out(task: '数学考试', time: '明天下午三点'));
      expect(d.kind, AssistantDecisionKind.createTask);
      expect(d.dueAt, DateTime(2026, 12, 4, 15));
    });

    test('时间数字不能截取较大数字的一部分', () {
      final d = run('明天下午13点数学考试',
          out(task: '数学考试', time: '三点'));
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_not_grounded');
    });

    test('时间片段被计划等连接词分开，仍可核验', () {
      final d = run('我今天计划下午三点交报告',
          out(task: '交报告', time: '今天下午三点'), at: DateTime(2026, 12, 3, 8));
      expect(d.kind, AssistantDecisionKind.createTask);
      expect(d.dueAt, DateTime(2026, 12, 3, 15));
    });

    test('不能跨越否定或矛盾日期拼接时间', () {
      final negative = run('今天不是下午三点交报告',
          out(task: '交报告', time: '今天下午三点'));
      expect(negative.canCreate, isFalse);
      final conflicting = run('今天计划明天下午三点交报告',
          out(task: '交报告', time: '今天明天下午三点'));
      expect(conflicting.canCreate, isFalse);
    });

    test('时间数字不一致仍不能通过原文依据', () {
      final d = run('明天下午3点我有一场数学考试',
          out(task: '数学考试', time: '明天下午四点'));
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_not_grounded');
    });

    test('事项不明确：「任务」只是外壳，不能拿来当标题', () {
      final AssistantDecision d = run(
        '帮我添加一个明天下午三点的任务',
        out(task: '任务', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'missing_task');
      expect(d.taskTitle, isNull);
    });

    test('时间不明确：只说了三点，追问而不是丢掉时刻', () {
      final AssistantDecision d = run(
        '明天三点开会，帮我加上',
        out(task: '开会', time: '明天三点'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_unclear');
      expect(d.dueAt, isNull);
    });

    test('没有指定时间的明确任务：允许创建，不带时间', () {
      final AssistantDecision d = run(
        '帮我记一下交表',
        out(task: '交表'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '交表');
      expect(d.dueAt, isNull);
    });

    test('否定表达不建任务', () {
      final AssistantDecision d = run(
        '明天不用开会了',
        out(task: '开会', time: '明天'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'negation');
    });

    test('用户后续纠正时间：按新一轮说法建，不沿用旧的', () {
      final AssistantDecision d = run(
        '不是明天，是后天下午三点，开会',
        out(task: '开会', time: '后天下午三点'),
        previous: <String>['帮我加个任务'],
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.dueAt, DateTime(2026, 12, 5, 15, 0));
    });

    test('模型没给时间，但用户原话里明明有：追问，不静默丢时间', () {
      final AssistantDecision d = run(
        '明天下午三点开会',
        out(task: '开会'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_dropped');
    });

    test('模型把整句请求当事项抄回来时，剥掉外壳再校验', () {
      final AssistantDecision d = run(
        '帮我添加明天下午三点的研讨会',
        out(task: '帮我添加明天下午三点的研讨会', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      // 外壳和时间都属于"请求怎么说"，不属于"要办什么"：
      // 时间进了 dueAt，标题就只该留事项，连"的"也不留。
      expect(d.taskTitle, '研讨会');
    });
  });

  group('二、编造拦截（原文依据）', () {
    test('事项在原文里找不到 → 不建', () {
      final AssistantDecision d = run(
        '帮我记一下交表',
        out(task: '提交奖学金申请表'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'task_not_grounded');
    });

    test('时间在原文里找不到 → 不建，也不猜', () {
      final AssistantDecision d = run(
        '帮我记一下交表',
        out(task: '交表', time: '下周一'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_not_grounded');
    });

    test('反向跨年：原文没写年份却算出半年以后 → 追问', () {
      // 这是实测过的真缺陷：2027-01-03 收到「12月30日」，
      // DueParser 算出 2027-12-30（11 个月后的未来）。
      final AssistantDecision d = run(
        '12月30日交材料',
        out(task: '交材料', time: '12月30日'),
        at: DateTime(2027, 1, 3, 10, 0),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_reverse_year');
    });

    test('分词插入的空白不影响依据校验', () {
      final AssistantDecision d = run(
        '帮我添加明 天下午三点的研讨会',
        out(task: '研讨 会', time: '明 天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
    });
  });

  group('三、越权与不可用输出', () {
    test('动作不在白名单 → 整条不可用', () {
      final AssistantModelOutput output = AssistantModelOutput.parse(
        '{"action":"delete","task_text":"交表","time_text":"","multi":false,"reply":""}',
      );
      final AssistantDecision d = run('删掉交表', output);
      expect(d.kind, AssistantDecisionKind.unusable);
      expect(d.reason, contains('action'));
    });

    test('不是 JSON → 不可用', () {
      final AssistantDecision d =
          run('你好', AssistantModelOutput.parse('好的，我明白了。'));
      expect(d.kind, AssistantDecisionKind.unusable);
    });

    test('multi 写成字符串 → 不可用（不能把 "false" 当真值）', () {
      final AssistantModelOutput output = AssistantModelOutput.parse(
        '{"action":"create_task","task_text":"交表","time_text":"",'
        '"multi":"false","reply":""}',
      );
      expect(output.usable, isFalse);
    });

    test('模型漏标多事项：两个有时间的事项也必须追问', () {
      final AssistantDecision d = run(
        '明天上午交报告，下午三点开会',
        out(task: '交报告', time: '明天上午', multi: false),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'multi_item');
    });

    test('时间与事项用逗号分开，不误判为多个事项', () {
      final AssistantDecision d = run(
        '明天下午三点，开会',
        out(task: '开会', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask);
    });

    test('多事项：整句都不建，也不只建第一条', () {
      final AssistantDecision d = run(
        '帮我加：上午交表，下午三点开会',
        out(task: '交表', multi: true),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'multi_item');
      expect(d.taskTitle, isNull);
    });
  });

  group('四、口头假成功', () {
    test('chat 回复声称已添加 → 被改写，不留假成功', () {
      final AssistantDecision d = run(
        '嗯',
        out(action: 'chat', reply: '好的，已添加。'),
      );
      expect(d.kind, AssistantDecisionKind.chat);
      expect(d.text.contains('已添加'), isFalse);
      expect(d.note, 'false_claim_blocked');
    });

    test('ask 回复声称已删除 → 被改写', () {
      final AssistantDecision d = run(
        '明天那个会',
        out(action: 'ask', reply: '已经删除那条任务了。'),
      );
      expect(d.text.contains('已经删除'), isFalse);
      expect(d.note, 'false_claim_blocked');
    });

    test('正常闲聊不会被误改', () {
      final AssistantDecision d = run(
        '今天天气不错',
        out(action: 'chat', reply: '是啊，适合出去走走。'),
      );
      expect(d.text, '是啊，适合出去走走。');
      expect(d.note, isNull);
    });
  });

  group('标题里夹带时间', () {
    // 设备实测：对「明天下午三点开会」，模型返回的 task_text 是整句
    // "明天下午三点开会"，time_text 是"明天下午三点"。时间既然会进 dueAt，
    // 标题里就不能再留一份，否则清单上会是「明天下午三点开会 · 明天 15:00」。
    test('模型把整句抄进事项：标题只留事项本身', () {
      final AssistantDecision d = run(
        '明天下午三点开会',
        out(task: '明天下午三点开会', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask);
      expect(d.taskTitle, '开会');
      expect(d.dueAt, DateTime(2026, 12, 4, 15, 0));
    });

    test('时间夹在句中：只剥时间，前后文字都留着', () {
      final AssistantDecision d = run(
        '明天下午三点开研讨会讨论预算',
        out(task: '明天下午三点开研讨会讨论预算', time: '明天下午三点'),
      );
      expect(d.taskTitle, '开研讨会讨论预算');
    });

    test('剥完什么都不剩：保持原样，不造空标题', () {
      // 这种句子在前面 V0 就会被判"没说清事项"，这里只验证不抛错。
      final AssistantDecision d = run(
        '明天下午三点',
        out(task: '明天下午三点', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
    });

    test('事项里没夹带时间时一个字符都不动', () {
      final AssistantDecision d = run(
        '明天上午十点交表',
        out(task: '交表', time: '明天上午十点'),
      );
      expect(d.taskTitle, '交表');
    });
  });

  group('八、独立复核集 I3 暴露的空任务（2026-12-04 设备）', () {
    test('只说时间+提醒我，前面还有别的话，也不能把历史当事项', () {
      // 设备上的真实序列：先两句改/删，再「后天上午九点提醒我」，
      // 结果建出一条叫「提醒我」的空待办。
      final AssistantDecision d = run(
        '后天上午九点提醒我',
        out(task: '提醒我', time: '后天上午九点', reply: '好的。'),
        previous: <String>['把这个改到八点', '把明天那条删了吧'],
      );
      expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
      expect(d.reason, 'missing_task');
      expect(d.taskTitle, isNull);
    });

    test('模型把标题填成纯请求壳，也要拒', () {
      for (final String shell in <String>['提醒我', '记一下', '帮我记个事', '添加任务']) {
        final AssistantDecision d = run(
          '明天下午三点提醒我开会',
          out(task: shell, time: '明天下午三点'),
        );
        expect(d.kind, AssistantDecisionKind.ask,
            reason: '$shell → ${d.toString()}');
      }
    });

    test('「取件」「寄件」这种两字事项不能被壳判定误杀', () {
      for (final String task in <String>['取件', '寄件', '开会', '交表']) {
        final AssistantDecision d = run(
          '明天上午十点半$task',
          out(task: task, time: '明天上午十点半'),
        );
        expect(d.kind, AssistantDecisionKind.createTask,
            reason: '$task → ${d.toString()}');
        expect(d.taskTitle, task);
      }
    });
  });

  group('九、独立复核集 I5 / I7（2026-12-04 设备）', () {
    test('用户说不用设时间：模型塞了原文没有的时间也不采信，按无时间记', () {
      final AssistantDecision d = run(
        '记一下买洗衣液，不用设时间',
        out(task: '买洗衣液', time: '明天'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '买洗衣液');
      expect(d.dueAt, isNull);
      expect(d.dueHasTime, isFalse);
    });

    test('"不用提醒我"不是在说时间，时间照记', () {
      final AssistantDecision d = run(
        '明天下午三点开会，不用提醒我',
        out(task: '开会', time: '明天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.dueAt, DateTime(2026, 12, 4, 15, 0));
    });

    test('单字事项：原文里真有、不是壳，就建出来', () {
      final AssistantDecision d = run(
        '帮我加个明天上午十点的会',
        out(task: '会', time: '明天上午十点'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '会');
      expect(d.dueAt, DateTime(2026, 12, 4, 10, 0));
    });

    test('单字事项 + 时间有歧义：事项过了，但时间要问清楚', () {
      // 「明天十点」上午/晚上都说得通。设备上的 I7 就是这一句，
      // 所以它即使修好事项，也仍然应该追问时间——这是规则，不是漏判。
      final AssistantDecision d = run(
        '帮我加个明天十点的会',
        out(task: '会', time: '明天十点'),
      );
      expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
      expect(d.reason, 'time_unclear');
    });

    test('单字放行不等于放行孤字：「的」这种仍然拒', () {
      for (final String junk in <String>['的', '吧', '啊']) {
        final AssistantDecision d = run(
          '明天下午三点提醒我',
          out(task: junk, time: '明天下午三点'),
        );
        expect(d.kind, AssistantDecisionKind.ask, reason: '$junk → ${d.toString()}');
      }
    });
  });

  group('十、时间有歧义时不能说"已经记下、时间留空"（2026-12-05 设备）', () {
    test('「明天十点」：必须说清还没记，且不能出现"留空/待确认"这类已落库的说法', () {
      final AssistantDecision d = run(
        '帮我加个明天十点的会',
        out(task: '会', time: '明天十点'),
      );
      expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
      expect(d.reason, 'time_unclear');
      expect(d.text, contains('还没记'));
      expect(d.text, isNot(contains('留空')));
      expect(d.text, isNot(contains('待确认')));
      expect(d.text, isNot(contains('已添加')));
    });

    test('日期已过去：说的是日期，不是在问几点', () {
      final AssistantDecision d = run(
        '昨天下午三点开会',
        out(task: '开会', time: '昨天下午三点'),
      );
      expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
      expect(d.text, contains('过去'));
      expect(d.text, contains('还没记'));
    });
  });
}
