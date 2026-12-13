import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/data/cloud_assistant_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

class ScriptedEngine implements LocalInferenceEngine {
  final List<List<ChatTurn>> calls = [];
  final List<String> replies;
  ScriptedEngine(this.replies);
  @override
  bool get isLoaded => true;
  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    calls.add(messages);
    return GenerateResult(
      text: replies.removeAt(0),
      stopped: false,
      promptTokens: 0,
      completionTokens: 0,
      millis: 0,
    );
  }

  @override
  Future<EngineLoadResult> load(File model, {int contextLength = 4096}) async =>
      const EngineLoadResult.ok(millis: 0);
  @override
  Future<bool> refreshStatus() async => true;
  @override
  void setTokenListener(void Function(String)? listener) {}
  @override
  Future<void> stopGeneration() async {}
  @override
  Future<void> unload() async {}
}

void main() {
  final now = DateTime(2026, 12, 10, 10);
  test('普通追问发送按顺序排列的角色上下文，自然回复不写清单', () async {
    final fake = ScriptedEngine(['可以提前准备教材和笔记。']);
    final engine = CloudAssistantReplyEngine(fake);
    final answer = await engine.respondWithHistory(
      userText: '需要准备什么？',
      history: const [
        ChatTurn.user('明天有高数课'),
        ChatTurn.assistant('好的，明天有高数课。'),
      ],
      now: now,
    );
    expect(answer.text, contains('教材'));
    expect(answer.canCreate, false);
    expect(fake.calls.single.map((t) => t.role), [
      'system',
      'user',
      'assistant',
      'user',
    ]);
    expect(fake.calls.single[1].content, '明天有高数课');
  });
  test('明天8点先明确上午或晚上，补充后保留事项和日期', () async {
    final fake = ScriptedEngine([
      '{"action":"create_task","task_text":"上高数课","time_text":"明天8点","category":"personal","multi":false,"reply":"好的"}',
      '{"action":"create_task","task_text":"上高数课","time_text":"明天上午8点","category":"personal","multi":false,"reply":"好的"}',
    ]);
    final engine = CloudAssistantReplyEngine(fake);
    final first = await engine.respondWithHistory(
      userText: '我明天8点要上高数课',
      history: const [],
      now: now,
    );
    expect(first.canCreate, false);
    expect(first.text, contains('上午'));
    final second = await engine.respondWithHistory(
      userText: '上午',
      history: const [],
      now: now,
    );
    expect(second.canCreate, true, reason: second.text);
    expect(second.taskTitle, contains('高数'));
    expect(second.dueAt, DateTime(2026, 12, 11, 8));
  });
  test('普通聊天中虚假声称写入会被拦截', () async {
    final fake = ScriptedEngine(['已经帮你添加到清单了']);
    final engine = CloudAssistantReplyEngine(fake);
    final decision = await engine.respondWithHistory(
      userText: '你好',
      history: const [],
      now: now,
    );
    expect(decision.canCreate, false);
    expect(decision.note, 'false_claim_blocked');
  });
}
