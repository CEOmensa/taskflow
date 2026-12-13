import '../../ai_local/domain/local_inference.dart';
import '../domain/task_intent_validator.dart';
import 'assistant_engine.dart';

/// Cloud chat uses ordered conversation turns; writes still use the existing validator.
class CloudAssistantReplyEngine implements AssistantReplyEngine {
  CloudAssistantReplyEngine(this.engine)
    : _task = LocalAssistantReplyEngine(engine: engine, cloud: true);
  final LocalInferenceEngine engine;
  final LocalAssistantReplyEngine _task;
  String? _pendingTimeSource;
  String? _lastError;
  @override
  String get label => '云端模型';
  @override
  bool get isLocalModel => false;
  @override
  String? get lastError => _lastError;
  @override
  Future<void> stop() => engine.stopGeneration();
  @override
  Future<QuerySuggestion> suggestForQuery(QuerySuggestionRequest request) =>
      _task.suggestForQuery(request);

  @override
  Future<AssistantDecision> respond({
    required String userText,
    required List<String> previousUserTurns,
    required DateTime now,
    List<String> previousAssistantReplies = const [],
    String planningFacts = '',
    String planningFallback = '',
  }) => respondWithHistory(
    userText: userText,
    history: const [],
    now: now,
    previousUserTurns: previousUserTurns,
    previousAssistantReplies: previousAssistantReplies,
    planningFacts: planningFacts,
    planningFallback: planningFallback,
  );

  Future<AssistantDecision> respondWithHistory({
    required String userText,
    required List<ChatTurn> history,
    required DateTime now,
    List<String> previousUserTurns = const [],
    List<String> previousAssistantReplies = const [],
    String planningFacts = '',
    String planningFallback = '',
  }) async {
    final text = userText.trim();
    final pending = _pendingTimeSource;
    final period = RegExp(r'^(上午|早上|下午|晚上|中午|早晨|早|晚)[。！! ]*$').firstMatch(text);
    String taskText = text;
    if (pending != null && period != null) {
      final marker = period.group(1)!;
      taskText = pending.replaceFirstMapped(
        RegExp(r'(?<![上下午晚早中])([0-9一二三四五六七八九十两]{1,2}[点时])'),
        (m) => '$marker${m.group(1)}',
      );
      _pendingTimeSource = null;
    } else if (period == null) {
      _pendingTimeSource = null;
    }
    final question = RegExp(r'[？?]|吗$|么$|如何|怎么|为什么|是否|有没有|是什么|哪些|什么是')
        .hasMatch(text);
    final writeRequest = RegExp(r'提醒我|帮我记|记下来|记录一下|添加|新增|创建|加入清单|加个任务|记个事')
        .hasMatch(text);
    final scheduledStatement =
        RegExp(r'今天|明天|后天|周[一二三四五六日天]|星期[一二三四五六日天]|\d{1,2}月\d{1,2}')
            .hasMatch(text) &&
        RegExp(r'上课|上.{1,12}课|课程|开会|考试|交作业|提交|体检|会议').hasMatch(text);
    final useTask =
        period != null && pending != null ||
        writeRequest ||
        (!question && scheduledStatement);
    if (useTask) {
      final decision = await _task.respond(
        userText: taskText,
        previousUserTurns: previousUserTurns,
        previousAssistantReplies: previousAssistantReplies,
        now: now,
      );
      if (decision.reason == 'time_unclear' &&
          RegExp(r'[0-9一二三四五六七八九十两]{1,2}[点时]').hasMatch(taskText) &&
          !RegExp(r'上午|早上|下午|晚上|中午|凌晨').hasMatch(taskText)) {
        _pendingTimeSource = taskText;
        return const AssistantDecision.ask('是上午还是晚上？', reason: 'time_unclear');
      }
      return decision;
    }
    final limited = history.length > 12
        ? history.sublist(history.length - 12)
        : history;
    final turns = <ChatTurn>[
      ChatTurn.system(
        '你是 TaskFlow 助手。自然、简洁地回答用户。你没有直接修改清单的能力，不要声称已经添加、删除或修改事项。${planningFacts.isEmpty ? '' : '\n以下是应用提供的日程事实，不要编造：\n$planningFacts'}',
      ),
      for (final turn in limited)
        if ((turn.role == 'user' || turn.role == 'assistant') &&
            turn.content.trim().isNotEmpty)
          ChatTurn(
            turn.role,
            turn.content.length > 1200
                ? turn.content.substring(0, 1200)
                : turn.content,
          ),
      ChatTurn.user(text),
    ];
    final result = await engine.generate(
      turns,
      const GenerateOptions(maxTokens: 256, stream: false),
    );
    if (result.stopped)
      return const AssistantDecision.unusable('已停止生成。', reason: 'stopped');
    if (result.failed || result.isEmpty) {
      _lastError = result.error;
      return const AssistantDecision.unusable(
        '这次没有得到可用回复，请稍后重试。',
        reason: 'engine_failed',
      );
    }
    if (TaskIntentValidator.containsCompletionClaim(result.text)) {
      return const AssistantDecision.chat(
        '我无法确认这次回复中的清单操作。请告诉我你希望做什么。',
        note: 'false_claim_blocked',
      );
    }
    return AssistantDecision.chat(result.text.trim());
  }
}
