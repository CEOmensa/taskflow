// ignore_for_file: avoid_print

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_contract.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

// 合成输入，不读取业务数据，也不输出提示词或模型回复。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('本地模型分段性能基线', (tester) async {
    await tester.runAsync(() async {
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      final engine = LocalModelRuntime.engine;
      expect(engine.isLoaded, isTrue);
      final cases = <(String, List<ChatTurn>, GenerateOptions)>[
        ('short', [ChatTurn.user('你好')],
            const GenerateOptions(maxTokens: 16, temperature: 0)),
        ('create', buildAssistantMessages(userText: '明天下午三点开会', previousUserTurns: const []),
            const GenerateOptions(grammar: assistantJsonGrammar, maxTokens: 256, temperature: 0)),
        ('suggestion', buildQuerySuggestionMessages(const QuerySuggestionRequest(
            userText: '整理未完成任务', intentLabel: '未完成任务', facts: '未完成任务共2项。')),
            const GenerateOptions(grammar: assistantJsonGrammar, maxTokens: 96, temperature: 0)),
      ];
      for (final item in cases) {
        final watch = Stopwatch()..start();
        // 只请求停止，仍等待原生返回，避免下一项与其重叠。
        final timer = Timer(const Duration(seconds: 60), () { unawaited(engine.stopGeneration()); });
        print('PERF_BEGIN ${item.$1}');
        final result = await engine.generate(item.$2, item.$3);
        timer.cancel();
        print('PERF_END ${item.$1} elapsed_ms=${watch.elapsedMilliseconds} '
            'prompt_tokens=${result.promptTokens} completion_tokens=${result.completionTokens} '
            'stopped=${result.stopped} failed=${result.failed} empty=${result.isEmpty}');
        if (item.$1 == 'create' && !result.failed && !result.isEmpty) {
          final parsed = AssistantModelOutput.parse(result.text);
          final decision = LocalAssistantReplyEngine(engine: engine).evaluateModelText(
            raw: result.text, userText: '明天下午三点开会',
            previousUserTurns: const [], now: DateTime(2026, 12, 6, 12),
          );
          print('PERF_QUALITY create json=${parsed.usable} action=${parsed.action.name} '
              'can_create=${decision.canCreate} reason=${decision.reason}');
        }
        if (item.$1 == 'suggestion' && !result.failed && !result.isEmpty) {
          final parsed = AssistantModelOutput.parse(result.text);
          final accepted = parsed.usable && parsed.action == AssistantAction.chat &&
              parsed.reply.trim().isNotEmpty &&
              !TaskIntentValidator.containsWriteClaimInAdvice(parsed.reply);
          print('PERF_QUALITY suggestion json=${parsed.usable} action=${parsed.action.name} accepted=$accepted');
        }
      }
    });
  }, timeout: const Timeout(Duration(minutes: 6)));
}
