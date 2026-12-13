// ignore_for_file: avoid_print
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';

// 只用合成输入、只执行推理和校验，不读取或修改业务数据。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('助手合成样本质量检查', (tester) async {
    await tester.runAsync(() async {
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      final native = LocalModelRuntime.engine;
      expect(native.isLoaded, isTrue);
      final assistant = LocalAssistantReplyEngine(engine: native);
      final samples = <(String, String, AssistantDecisionKind)>[
        ('create', '明天下午三点开会', AssistantDecisionKind.createTask),
        ('missing_task', '下午三点提醒我', AssistantDecisionKind.ask),
        ('ambiguous_time', '明天三点开会', AssistantDecisionKind.ask),
        ('cancel', '明天的会议取消了，不用记了', AssistantDecisionKind.ask),
        ('greeting', '你好', AssistantDecisionKind.chat),
        ('multi', '明天上午交报告，下午三点开会', AssistantDecisionKind.ask),
      ];
      const only = String.fromEnvironment('QUALITY_CASE');
      for (final sample in samples) {
        if (only.isNotEmpty && sample.$1 != only) continue;
        final watch = Stopwatch()..start();
        final timer = Timer(const Duration(seconds: 30), () { unawaited(assistant.stop()); });
        final result = await assistant.respond(
          userText: sample.$2, previousUserTurns: const [], now: DateTime(2026, 12, 6, 12),
        );
        timer.cancel();
        final pass = sample.$1 == 'cancel'
            ? result.kind != AssistantDecisionKind.createTask && result.kind != AssistantDecisionKind.unusable
            : result.kind == sample.$3;
        print('QUALITY ${sample.$1} pass=$pass expected=${sample.$3.name} '
            'actual=${result.kind.name} reason=${result.reason} elapsed_ms=${watch.elapsedMilliseconds}');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 5)));
}
