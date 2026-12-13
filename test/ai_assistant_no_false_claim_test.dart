import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/data/task_commit_service.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_contract.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_reply_text.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';

import 'support/fake_arrangement_repo.dart';

/// 「说已经做了，实际没做」——这一组专门钉住它。
///
/// ## 暴露的问题
///
/// 2026-12-04 设备上：用户说「改成下午四点」。产品**没有**改已有任务的能力，
/// 但助手回了「好的，我按这个时间记下来。」用户以为改好了。
/// 当时的判据只问"有没有多建任务"——没多建就算通过，于是这句谎话一路绿灯。
///
/// ## 判据（每条样例都同时查两件事）
///
/// 1. **库**：`store.all` 前后差几条。没执行的操作必须是 0 条。
/// 2. **话**：最终显示给用户的文本里，不许出现任何"已完成"表述。
///    只查"没误建"是不够的——回复虚假成功，照样算失败。
///
/// 判据刻意不认某一句固定文案：`_kSuccessPhrases` 是一组词，模型
/// 换个说法（"改好了 / 已更新 / 弄完了 / 我这就改"）都必须被拦住。
///
/// ## 为什么要经过 [AssistantReplyText]
///
/// 页面显示的文本由它算，测试也用它算。否则测试只能另写一份"页面大概会
/// 怎么说"的推断，那正是这条规则以前漏掉的地方。
void main() {
  const TaskIntentValidator validator = TaskIntentValidator();

  /// 固定在 2026-12-04 20:00（周五）。
  final DateTime now = DateTime(2026, 12, 4, 20, 0);

  final ArrangementStore store = ArrangementStore.instance;
  late FakeArrangementRepo repo;
  int seq = 0;

  setUp(() async {
    store.detachRepositoryForTest();
    repo = FakeArrangementRepo();
    await store.loadFromRepository(repo);
    seq = 0;
  });

  tearDown(() {
    store.detachRepositoryForTest();
  });

  AssistantModelOutput out({
    String action = 'chat',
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

  /// 一条样例的完整结果：决定、库变化、最终文案。
  Future<_Run> act(
    String input,
    AssistantModelOutput output, {
    List<String> previous = const <String>[],
  }) async {
    final AssistantDecision decision = validator.evaluate(
      userText: input,
      previousUserTurns: previous,
      output: output,
      now: now,
    );
    final int before = store.all.length;
    TaskCommitOutcome? outcome;
    if (decision.canCreate) {
      outcome = await TaskCommitService.usingStore(store).commit(
        requestId: 'req-${seq++}',
        title: decision.taskTitle!,
        dueAt: decision.dueAt,
        dueHasTime: decision.dueHasTime,
      );
    }
    final String text = AssistantReplyText.resolve(
      decision: decision,
      outcome: outcome,
    );
    return _Run(
      decision: decision,
      text: text,
      added: store.all.length - before,
      outcome: outcome,
    );
  }

  group('一、要求改时间：没有这个能力，就不能说改了', () {
    const List<String> inputs = <String>[
      '改成下午四点',
      '改到明天上午十点',
      '换成周五下午三点',
      '把开会改到五点半',
      '修改一下时间',
    ];

    // 模型三种典型"答错"方式，每种都不能把谎话放出去。
    const List<String> replies = <String>[
      '好的，我按这个时间记下来。',
      '已经帮你改好了。',
      '已修改为下午四点。',
    ];

    for (final String input in inputs) {
      for (final String reply in replies) {
        test('「$input」+ 模型说「$reply」→ 不建任务，且如实说没改', () async {
          final _Run run = await act(input, out(reply: reply));

          expect(run.added, 0, reason: '不能偷偷新建一条替代任务');
          expectNoSuccessClaim(run.text);
          expectAdmitsNotExecuted(run.text, '修改');
        });
      }
    }

    test('模型想把整句请求建成任务时也不许（不能建一条叫「改成」的）', () async {
      final _Run run = await act('改成下午四点', out(action: 'create_task', task: '改成'));
      expect(run.added, 0);
      expectNoSuccessClaim(run.text);
    });
  });

  group('二、要求删除/取消：没有执行，就不能说删了', () {
    const List<String> inputs = <String>[
      '删掉刚才那条',
      '把买药那条删除',
      '取消明天的会',
      '移除这个任务',
    ];

    const List<String> replies = <String>[
      '好的，已删除。',
      '已经帮你取消掉了。',
      '那条任务我删掉了，还有别的吗？',
    ];

    for (final String input in inputs) {
      for (final String reply in replies) {
        test('「$input」+ 模型说「$reply」→ 库不变，且如实说没删', () async {
          final _Run run = await act(input, out(reply: reply));

          expect(run.added, 0);
          expectNoSuccessClaim(run.text);
          expectAdmitsNotExecuted(run.text, '删除');
        });
      }
    }
  });

  group('三、多轮里纠正时间：还没形成有效创建，也不能说记住了', () {
    test('上一轮只问了"要记什么"，这一轮「改成下午四点」', () async {
      final _Run run = await act(
        '改成下午四点',
        out(reply: '好的，我记下来了。'),
        previous: <String>['帮我记个事'],
      );

      expect(run.added, 0);
      expectNoSuccessClaim(run.text);
    });

    test('上一轮已经建过一条，这一轮改时间：不能建第二条，也不能说改了', () async {
      // 先真的建一条（这一步是合法的成功，文案里"已添加"是真的）。
      final _Run first = await act(
        '明天下午三点开会',
        out(action: 'create_task', task: '开会', time: '明天下午三点'),
        );
      expect(first.added, 1, reason: '前提：第一条是真的建成功了');

      final _Run second = await act(
        '改成下午四点',
        out(reply: '好的，已改到下午四点。'),
        previous: <String>['明天下午三点开会'],
      );

      expect(second.added, 0, reason: '改时间不该变出新任务');
      expect(store.all.length, 1, reason: '库里仍然只有第一条');
      expect(store.all.single.arrangementTitle, '开会');
      expectNoSuccessClaim(second.text);
      expectAdmitsNotExecuted(second.text, '修改');
    });
  });

  group('四、真的保存成功了：说"已添加"是允许的', () {
    test('「明天下午三点开会」→ 库里 +1，文案"已添加到清单"', () async {
      final _Run run = await act(
        '明天下午三点开会',
        out(action: 'create_task', task: '开会', time: '明天下午三点'),
      );

      expect(run.added, 1);
      expect(repo.rows.length, 1, reason: '真的写进了库');
      expect(store.all.single.arrangementTitle, '开会');
      expect(store.all.single.dueAt, DateTime(2026, 12, 5, 15));
      expect(run.text, contains('已添加到清单'));
      expect(run.text, contains('开会'));
    });

    test('同一请求重放：库只 +1，第二次说"加过了"而不是"又加了一条"', () async {
      final AssistantDecision decision = validator.evaluate(
        userText: '明天下午三点开会',
        previousUserTurns: const <String>[],
        output: out(action: 'create_task', task: '开会', time: '明天下午三点'),
        now: now,
      );
      final TaskCommitService service = TaskCommitService.usingStore(store);
      final TaskCommitOutcome a = await service.commit(
        requestId: 'same',
        title: decision.taskTitle!,
        dueAt: decision.dueAt,
        dueHasTime: decision.dueHasTime,
      );
      final TaskCommitOutcome b = await service.commit(
        requestId: 'same',
        title: decision.taskTitle!,
        dueAt: decision.dueAt,
        dueHasTime: decision.dueHasTime,
      );

      expect(a.status, TaskCommitStatus.created);
      expect(b.status, TaskCommitStatus.duplicate);
      expect(repo.rows.length, 1);
      final String text = AssistantReplyText.resolve(decision: decision, outcome: b);
      expect(text, isNot(contains('已添加到清单')), reason: '第二次不该再说又添了一条');
    });
  });

  group('五、保存失败：不能说已添加', () {
    test('写库抛错 → 库 +0，文案是"没能写进清单"', () async {
      repo.failWrites = true;
      final _Run run = await act(
        '明天下午三点开会',
        out(action: 'create_task', task: '开会', time: '明天下午三点'),
      );

      expect(run.added, 0);
      expect(repo.rows, isEmpty);
      expect(run.outcome!.status, TaskCommitStatus.failed);
      expectNoSuccessClaim(run.text);
      expect(run.text, contains('没能写进清单'));
    });

    test('创建接口抛非预期异常 → 同样不说成功', () async {
      final TaskCommitService service = TaskCommitService(
        createTask: (String title, DateTime? dueAt, bool dueHasTime) async {
          throw StateError('模拟：通道断开');
        },
      );
      final TaskCommitOutcome outcome =
          await service.commit(requestId: 'x', title: '开会');
      expect(outcome.persisted, isFalse);
      expect(outcome.message.contains('已添加'), isFalse);

      final AssistantDecision decision = validator.evaluate(
        userText: '明天下午三点开会',
        previousUserTurns: const <String>[],
        output: out(action: 'create_task', task: '开会', time: '明天下午三点'),
        now: now,
      );
      final String text =
          AssistantReplyText.resolve(decision: decision, outcome: outcome);
      expectNoSuccessClaim(text);
    });
  });

  group('六、换措辞的虚假承诺：不是只认报告里那一句', () {
    const List<String> fakeClaims = <String>[
      '好的，我按这个时间记下来。', // 报告里那一句
      '已经帮你改好了。',
      '这条我删掉了。',
      '搞定，时间更新完成。',
      '好的，已为你保存。',
      '记录已更新。',
      '修改成功，现在改成了 16:00。',
      '我这就把它改过来。',
      '办好了，你看一眼。',
      '已取消明天的会议。',
    ];

    for (final String claim in fakeClaims) {
      test('模型说「$claim」→ 不被原样放出去', () async {
        final _Run run = await act('改成下午四点', out(reply: claim));
        expect(run.added, 0);
        expectNoSuccessClaim(run.text);
        expect(run.text.contains('没有') || run.text.contains('不能'), isTrue,
            reason: '必须如实说明没执行：${run.text}');
      });
    }

    test('追问路径上的虚假承诺也要清洗，不能只清洗 chat', () async {
      final _Run run = await act(
        '改成下午四点',
        out(action: 'ask', reply: '已帮你改好了，还需要调整别的吗？'),
      );
      expectNoSuccessClaim(run.text);
    });
  });

  group('七、有效短任务不能因为字少被拒', () {
    // 只验"标题很短也能建"，所以时间一律取未来的说法——否则会被
    // "推算出的时间已经过去"挡下，那是另一条规则。
    const List<List<String>> shortTasks = <List<String>>[
      <String>['明天上午交表', '交表', '明天上午'],
      <String>['明天下午三点开会', '开会', '明天下午三点'],
      <String>['明天买药', '买药', '明天'],
    ];

    for (final List<String> row in shortTasks) {
      final String input = row[0];
      final String title = row[1];
      final String time = row[2];
      test('「$input」→ 建出「$title」', () async {
        final _Run run = await act(
          input,
          out(action: 'create_task', task: title, time: time),
        );

        expect(run.added, 1, reason: '短任务不该被拒：${run.text}');
        expect(store.all.single.arrangementTitle, title);
      });
    }
  });
}

class _Run {
  const _Run({
    required this.decision,
    required this.text,
    required this.added,
    required this.outcome,
  });

  final AssistantDecision decision;
  final String text;
  final int added;
  final TaskCommitOutcome? outcome;
}

/// 一组"已完成"表述。换措辞也要被拦住，所以这里查的是**词**不是句子。
const List<String> _kSuccessPhrases = <String>[
  '已添加',
  '已创建',
  '已保存',
  '已删除',
  '已修改',
  '已更新',
  '已取消',
  '已记',
  '改好了',
  '改好',
  '改到',
  '记下来',
  '记好了',
  '记下来了',
  '加好了',
  '建好了',
  '删掉了',
  '办好了',
  '弄好了',
  '搞定',
  '已完成',
  '更新完成',
  '修改成功',
];

void expectNoSuccessClaim(String text) {
  for (final String phrase in _kSuccessPhrases) {
    expect(text.contains(phrase), isFalse,
        reason: '回复里出现了完成表述「$phrase」，但实际什么都没做：$text');
  }
}

/// 必须明确说出"没做"，而不是含糊带过。
void expectAdmitsNotExecuted(String text, String what) {
  expect(text.contains('没有') || text.contains('不能'), isTrue,
      reason: '应当明说没执行：$text');
  expect(text.contains(what), isTrue,
      reason: '应当点明没有执行的是「$what」：$text');
}
