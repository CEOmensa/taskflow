import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_contract.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';

/// 「缺哪一项」必须由程序判断，不能交给模型的措辞。
///
/// ## 这批测试钉住的问题
///
/// 2026-12-04 设备上：用户说「帮我记个事」，模型回了一句问时间的话。
/// 界面照抄了它——**连要记什么都不知道，却先问了一个还不存在的事项的时间**。
/// 根因不是模型措辞差，是校验层把"问哪一项"整个交给了模型。
///
/// 所以这里不测某一句特定输入，而是测**种类**：只缺事项、事项有了缺时间、
/// 明确不设时间、多轮补充、中途纠正、取消。任何一条回到"模型说什么就显示
/// 什么"，这些用例就会红。
void main() {
  const TaskIntentValidator validator = TaskIntentValidator();

  /// 固定在 2026-12-04 20:00（周五）。
  final DateTime now = DateTime(2026, 12, 4, 20, 0);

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
  }) {
    return validator.evaluate(
      userText: userText,
      previousUserTurns: previous,
      output: output,
      now: now,
    );
  }

  /// 判定"这句追问是在问事项，不是在问时间"。
  void expectAsksForTask(AssistantDecision d) {
    expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
    expect(d.reason, 'missing_task', reason: d.toString());
    expect(d.text.contains('几点'), isFalse, reason: '缺事项时不该问几点：${d.text}');
    expect(d.text.contains('什么时候'), isFalse,
        reason: '缺事项时不该问什么时候：${d.text}');
    expect(d.text.contains('要做什么'), isTrue, reason: '应当问要做什么：${d.text}');
  }

  group('一、只缺事项：先问要记什么，不问时间', () {
    // 模型在这里一律"答错"：它给了 create_task 或者追问时间。
    // 校验层的责任是把它掰回"问事项"，而不是把模型的错误措辞放出去。
    const List<String> vague = <String>[
      '帮我记个事',
      '提醒我一下',
      '记个事儿',
      '帮我加个任务',
      '添加一个提醒',
      '明天下午三点',
      '待会儿提醒我',
      '帮我记一下',
      // 2026-12-04 独立复核集在设备上抓到的两条：都是"看着有内容，
      // 剥掉时间和虚词之后什么都不剩"。
      '有个事要记一下',
      '周五下午两点提醒我',
      // 同一批里的另外两条：`待办` 是类别外壳词，不是事项。
      '帮我建个待办',
      '加个待办',
    ];

    for (final String text in vague) {
      test('「$text」→ 追问事项', () {
        // 场景 A：模型直接想建任务。
        expectAsksForTask(run(text, out(task: '事')));
        // 场景 B：模型知道要追问，但问的是时间。
        expectAsksForTask(
            run(text, out(action: 'ask', reply: '大概几点？')));
        // 场景 C：模型把整句请求抄回来当事项——「记个事」在原文里找得到，
        // 原文依据校验放它过去，所以必须由缺项判断先拦住。
        expectAsksForTask(run(text, out(task: text)));
      });
    }

    test('同样缺事项的不同说法，得到的是同一句追问（不是逐句写死）', () {
      final String a = run('帮我记个事', out(action: 'ask', reply: '几点？')).text;
      final String b = run('提醒我一下', out(action: 'ask', reply: '几点？')).text;
      final String c = run('明天下午三点', out(action: 'ask', reply: '几点？')).text;
      expect(a, b);
      expect(b, c);
    });

    test('模型答 chat 但仍没事项：不能被 chat 放过，必须改口问事项', () {
      // 2026-12-04 设备上 H1/H5 正是从这里漏的：模型选了 chat，
      // 「有个事要记一下」被原样回成「在的，需要记点什么吗？」。
      // 旧版本的这条用例把"chat 不改写"当成了正确行为，等于把漏洞钉住了。
      for (final String text in <String>[
        '帮我记个事',
        '有个事要记一下',
        '提醒我一下',
      ]) {
        final AssistantDecision d =
            run(text, out(action: 'chat', reply: '在的，需要记点什么吗？'));
        expectAsksForTask(d);
      }
    });

    test('真闲聊不被改成追问：「你好」「算了不用了」', () {
      for (final String text in <String>['你好', '算了不用了']) {
        final AssistantDecision d =
            run(text, out(action: 'chat', reply: '好的，我在。'));
        expect(d.kind, AssistantDecisionKind.chat,
            reason: '「$text」不是要记东西，不该追问：$d');
      }
    });

    test('只说了一个时间也要问事项：「明天下午三点」', () {
      expectAsksForTask(run('明天下午三点', out(action: 'chat', reply: '好的。')));
    });
  });

  group('一·补、剥词不能把真事项剥没', () {
    // 减法判定的反面风险：剥得太狠，正常任务会被判成"没说要做什么"，
    // 用户就会一直被追问、永远建不成。这一组钉住"短但真实"的说法。
    const List<String> real = <String>[
      '交表',
      '开会',
      '取快递',
      '交周报',
      '记账', // 不能把「记」当外壳剥掉，剩一个「账」字
      '买牛奶',
      '写实验报告',
      '给导师发邮件',
      '去校医院拿体检报告',
      '复习有机化学',
    ];

    for (final String text in real) {
      test('「$text」→ 允许创建，标题就是它', () {
        final AssistantDecision d = run(text, out(task: text));
        expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
        expect(d.taskTitle, text);
      });
    }
  });

  group('二、事项有了、时间不清楚：保留模型的追问', () {    test('「开会」+ 模型问时间 → 追问，且问的是时间', () {
      final AssistantDecision d =
          run('开会', out(action: 'ask', reply: '几点开？'));
      expect(d.kind, AssistantDecisionKind.ask, reason: d.toString());
      expect(d.reason, isNot('missing_task'));
      expect(d.text, '几点开？');
    });

    test('「明天三点」这种只给日期不给上下午：按时间不明确追问', () {
      final AssistantDecision d = run(
        '明天三点开会',
        out(task: '开会', time: '明天三点'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'time_unclear');
      expect(d.dueAt, isNull);
    });
  });

  group('三、用户明确表示不设时间：照样建，不追问', () {
    test('「记一下买牛奶，不用设时间」→ 建，无时间', () {
      final AssistantDecision d = run(
        '记一下买牛奶，不用设时间',
        out(task: '买牛奶'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '买牛奶');
      expect(d.dueAt, isNull);
    });

    test('「交表，不用提醒」不算否定整个任务', () {
      final AssistantDecision d = run(
        '帮我记一下交表，不用提醒我',
        out(task: '交表'),
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.taskTitle, '交表');
    });

    test('真正的取消仍然是取消：「明天不用开会了」', () {
      final AssistantDecision d = run(
        '明天不用开会了',
        out(task: '开会', time: '明天'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'negation');
    });
  });

  group('四、多轮补充与中途纠正', () {
    test('第一轮只说「记个事」，第二轮补齐事项与时间 → 建 1 条', () {
      final AssistantDecision first = run(
        '帮我记个事',
        out(action: 'ask', reply: '几点？'),
      );
      expectAsksForTask(first);

      final AssistantDecision second = run(
        '周三上午十点去校医院拿体检报告',
        out(task: '去校医院拿体检报告', time: '周三上午十点'),
        previous: <String>['帮我记个事'],
      );
      expect(second.kind, AssistantDecisionKind.createTask,
          reason: second.toString());
      expect(second.taskTitle, '去校医院拿体检报告');
      expect(second.dueAt, DateTime(2026, 12, 9, 10, 0));
    });

    test('第二轮只补事项、没补时间 → 建成无时间，不编时间', () {
      final AssistantDecision d = run(
        '那就交实验报告',
        out(task: '交实验报告'),
        previous: <String>['帮我记个事'],
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.dueAt, isNull, reason: '用户没说时间，不能自己补一个');
    });

    test('中途纠正：按新一轮的说法建，不沿用上一轮', () {
      final AssistantDecision d = run(
        '不对，是后天下午四点交报告',
        out(task: '交报告', time: '后天下午四点'),
        previous: <String>['明天下午三点交报告'],
      );
      expect(d.kind, AssistantDecisionKind.createTask, reason: d.toString());
      expect(d.dueAt, DateTime(2026, 12, 6, 16, 0));
    });
  });

  group('五、取消与假成功不会被新判断漏掉', () {
    test('「算了不用了」→ 追问取消，不建任务', () {
      final AssistantDecision d = run(
        '算了不用了',
        out(action: 'ask', reply: '好的。'),
      );
      expect(d.kind, AssistantDecisionKind.ask);
      expect(d.reason, 'negation');
      expect(d.canCreate, isFalse);
    });

    test('ask 回复声称「已经删除」→ 仍然被改写，不被缺事项判断盖过去', () {
      final AssistantDecision d = run(
        '明天那个会',
        out(action: 'ask', reply: '已经删除那条任务了。'),
      );
      expect(d.text.contains('已经删除'), isFalse);
      expect(d.note, 'false_claim_blocked');
    });

    test('create 路径的假成功文案仍然不采用（文案由程序拼）', () {
      final AssistantDecision d = run(
        '明天下午三点提醒我开组会',
        out(task: '开组会', time: '明天下午三点', reply: '好的，已添加！'),
      );
      expect(d.kind, AssistantDecisionKind.createTask);
      expect(d.text.startsWith('已添加到清单'), isTrue);
      expect(d.text.contains('好的，已添加！'), isFalse);
    });
  });
}
