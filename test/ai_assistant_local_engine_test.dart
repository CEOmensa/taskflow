import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/shared/models/arrangement_type.dart';

/// 「本地模型 → 结构化输出 → 程序校验」这一段。
///
/// 用替身引擎喂固定的模型输出，覆盖的是真机上很难稳定复现的六类异常：
/// 未加载、推理失败、被停止、输出为空、输出不是 JSON、输出合法但与原话不符。
void main() {
  final DateTime now = DateTime(2026, 12, 3, 20, 0);

  /// 替身引擎「加载成功」之后包成真实引擎。
  Future<LocalAssistantReplyEngine> engineWith(
    FakeLocalInferenceEngine fake,
  ) async {
    await fake.load(_noFile());
    return LocalAssistantReplyEngine(engine: fake);
  }

  group('一、引擎层异常', () {
    test('未加载 → 明确说"还没加载"，不编一句话出来', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine();
      final LocalAssistantReplyEngine engine = LocalAssistantReplyEngine(engine: fake);

      final decision = await engine.respond(
        userText: '帮我记一下交表',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
      expect(decision.reason, 'engine_not_loaded');
      expect(decision.text.contains('模型管理'), isTrue,
          reason: '要告诉用户去哪里解决');
    });

    test('推理失败 → 不可用，并留下原始错误供排错', () async {
      final FakeLocalInferenceEngine fake =
          FakeLocalInferenceEngine(generateFailure: '内存不足');
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '你好',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
      expect(decision.reason, 'engine_failed');
      expect(engine.lastError, '内存不足');
    });

    test('用户停止生成 → 不可用，不把半句当回复', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: const <String>['{"action":"chat",', '"reply":"好'],
      );
      final LocalAssistantReplyEngine engine = await engineWith(fake);
      await fake.stopGeneration();

      final decision = await engine.respond(
        userText: '你好',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
      expect(decision.reason, 'stopped');
    });

    test('输出为空 → 不可用', () async {
      final FakeLocalInferenceEngine fake =
          FakeLocalInferenceEngine(generateTokens: const <String>[]);
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '你好',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
      expect(decision.reason, 'empty_output');
    });
  });

  group('二、输出内容异常', () {
    test('被截断的 JSON → 不可用，不猜缺的字段', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: const <String>['{"action":"create_task","task_text":"交'],
      );
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '帮我记一下交表',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
    });

    test('输出是散文不是 JSON → 不可用', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: const <String>['好的，我帮你记下了。'],
      );
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '帮我记一下交表',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.unusable);
    });

    test('格式合法但事项与原话不符 → 追问，不建', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: const <String>[
          '{"action":"create_task","task_text":"提交奖学金申请表",',
          '"time_text":"","multi":false,"reply":""}',
        ],
      );
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '帮我记一下交表',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.ask);
      expect(decision.reason, 'task_not_grounded');
    });

    test('格式合法、内容也对 → 通过校验，可以建', () async {
      final FakeLocalInferenceEngine fake = FakeLocalInferenceEngine(
        generateTokens: const <String>[
          '```json\n{"action":"create_task","task_text":"研讨会",',
          '"time_text":"明天下午三点","category":"personal","multi":false,"reply":"好的"}\n```',
        ],
      );
      final LocalAssistantReplyEngine engine = await engineWith(fake);

      final decision = await engine.respond(
        userText: '帮我添加明天下午三点的研讨会',
        previousUserTurns: const <String>[],
        now: now,
      );

      expect(decision.kind, AssistantDecisionKind.createTask);
      expect(decision.taskTitle, '研讨会');
      expect(decision.dueAt, DateTime(2026, 12, 4, 15, 0));
      // 文案由程序拼装，不取模型的 reply。
      expect(decision.text.contains('已添加到清单'), isTrue);
    });
  });

  group('三、提示词', () {
    test('提示词里不出现当前时间（否则小模型会把时间戳抄进 time_text）', () {
      final List<ChatTurn> messages = buildAssistantMessages(
        userText: '明天下午三点开会',
        previousUserTurns: const <String>[],
      );
      final String joined = messages.map((ChatTurn t) => t.content).join('\n');
      expect(joined.contains('2026'), isFalse);
      expect(joined.contains('12-03'), isFalse);
      expect(joined.contains(':00'), isFalse);
    });

    test('多轮时把之前的用户话语放进上下文，且不重复当前这句', () {
      final List<ChatTurn> messages = buildAssistantMessages(
        userText: '明天下午三点开会',
        previousUserTurns: <String>['帮我加个任务'],
      );
      expect(messages.length, 2);
      expect(messages.first.content.contains('帮我加个任务'), isTrue);
      expect(messages.last.content, '明天下午三点开会');
    });

    test('规划摘要作为上下文传入且标明不可编造', () {
      final messages = buildAssistantMessages(
        userText: '帮我规划明天的复习', previousUserTurns: const [],
        planningFacts: '明天有数学考试。',
      );
      expect(messages.first.content, contains('明天有数学考试'));
      expect(messages.first.content, contains('不能编造'));
      expect(messages.first.content, contains('规划只是建议'));
    });

    test('上一轮问时间后只补时间，可结合上一句事项', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"create_task","task_text":"数学考试",'
            '"time_text":"明天下午三点","category":"exam","multi":false,"reply":"好"}',
      ]));
      final decision = await engine.respond(
        userText: '明天下午三点', previousUserTurns: const ['数学考试'],
        previousAssistantReplies: const ['什么时候开始？'], now: now,
      );
      expect(decision.canCreate, isTrue);
      expect(decision.taskTitle, '数学考试');
      expect(decision.dueAt, DateTime(2026, 12, 4, 15));
    });

    test('没有上一轮时间追问时不借旧事项创建', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"create_task","task_text":"数学考试",'
            '"time_text":"明天下午三点","category":"exam","multi":false,"reply":"好"}',
      ]));
      final decision = await engine.respond(
        userText: '明天下午三点', previousUserTurns: const ['数学考试'],
        previousAssistantReplies: const ['你好'], now: now,
      );
      expect(decision.canCreate, isFalse);
    });

    test('类型来自模型，而非标题关键词', () async {
      for (final entry in <(String, ArrangementType)>[
        ('task', ArrangementType.task), ('personal', ArrangementType.personal),
        ('exam', ArrangementType.exam),
      ]) {
        final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: [
          '{"action":"create_task","task_text":"数学考试",'
              '"time_text":"明天下午三点","category":"${entry.$1}","multi":false,"reply":"好"}',
        ]));
        final decision = await engine.respond(
          userText: '明天下午三点数学考试', previousUserTurns: const [], now: now,
        );
        expect(decision.itemType, entry.$2);
      }
    });

    test('模型未确定类型时追问且不创建', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"create_task","task_text":"聚会",'
            '"time_text":"明天下午三点","category":"unknown","multi":false,"reply":"好"}',
      ]));
      final decision = await engine.respond(
        userText: '明天下午三点聚会', previousUserTurns: const [], now: now,
      );
      expect(decision.canCreate, isFalse);
      expect(decision.reason, 'category_unclear');
    });

    test('用户回答类型追问后，按用户选择保存类型', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"create_task","task_text":"聚会",'
            '"time_text":"明天下午三点","category":"unknown","multi":false,"reply":"好"}',
      ]));
      final decision = await engine.respond(
        userText: '个人安排', previousUserTurns: const ['明天下午三点聚会'],
        previousAssistantReplies: const ['这件事应该记为任务、个人安排还是考试？'], now: now,
      );
      expect(decision.canCreate, isTrue);
      expect(decision.itemType, ArrangementType.personal);
    });

    test('规划建议不能被模型输出变成创建任务', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"create_task","task_text":"数学考试","time_text":"",'
            '"multi":false,"reply":"已添加"}',
      ]));
      final decision = await engine.respond(
        userText: '帮我规划明天的复习', previousUserTurns: const [], now: now,
        planningFacts: '明天有数学考试',
      );
      expect(decision.canCreate, isFalse);
    });

    test('规划建议只以对话呈现', () async {
      final engine = await engineWith(FakeLocalInferenceEngine(generateTokens: const [
        '{"action":"chat","task_text":"","time_text":"",'
            '"multi":false,"reply":"先复习数学。"}',
      ]));
      final decision = await engine.respond(
        userText: '帮我规划明天的复习', previousUserTurns: const [], now: now,
        planningFacts: '明天有数学考试',
      );
      expect(decision.kind, AssistantDecisionKind.chat);
      expect(decision.text, contains('复习数学'));
    });

    test('语法约束只覆盖五个字段，且 action 是白名单', () {
      // GBNF 里的引号是转义过的（`\"chat\"`），所以只比关键字。
      expect(assistantJsonGrammar.contains('action ::='), isTrue);
      expect(assistantJsonGrammar.contains('create_task'), isTrue);
      expect(assistantJsonGrammar.contains('chat'), isTrue);
      expect(assistantJsonGrammar.contains('ask'), isTrue);
      expect(assistantJsonGrammar.contains('multi'), isTrue);
    });
  });
}

/// 替身引擎的 `load` 要求一个 File，但这里根本不会去读它。
File _noFile() => File('/tmp/never-read.gguf');
