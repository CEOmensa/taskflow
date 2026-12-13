// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/task_intent_validator.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import '../test/support/fake_arrangement_repository.dart';
import 'support/assistant_turn_harness.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('真实模型与页面：自然陈述保存考试', (tester) async {
    final repository = FailingArrangementRepository();
    await tester.runAsync(() async {
      ArrangementStore.instance.detachRepositoryForTest();
      await ArrangementStore.instance.loadFromRepository(repository);
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      if (!controller.status.inferenceVerified) await controller.runSmokeTest();
      expect(controller.status.usable, isTrue);
      final raw = await LocalModelRuntime.engine.generate(
        buildAssistantMessages(userText: '明天下午3点我有一场数学考试', previousUserTurns: const []),
        const GenerateOptions(grammar: assistantJsonGrammar, maxTokens: 256, temperature: 0),
      );
      print('EXAM_SYNTHETIC_RAW ${raw.text}');
    });
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AiAssistantPage())));
    await tester.pump(const Duration(milliseconds: 300));
    final today = DateTime.now();
    final turn = await sendAndWait(tester, '明天下午3点我有一场数学考试');
    print('EXAM_PROBE outcome=${turn.outcome.name} added=${turn.added.length} reply=${turn.reply}');
    expect(turn.outcome, GenOutcome.finished);
    expect(turn.added, hasLength(1));
    final item = turn.added.single;
    print('EXAM_PROBE type=${item.arrangementType} title=${item.arrangementTitle} due=${item.dueAt}');
    expect(item.arrangementType, ArrangementType.exam);
    expect(item.arrangementTitle, contains('数学考试'));
    final tomorrow = DateTime(today.year, today.month, today.day + 1, 15);
    expect(item.dueAt, tomorrow);
    expect(repository.rows.length, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    ArrangementStore.instance.detachRepositoryForTest();
  }, timeout: const Timeout(Duration(minutes: 3)));
  testWidgets('真实模型：规划及补充信息', (tester) async {
    await tester.runAsync(() async {
      final assistant = LocalAssistantReplyEngine(engine: LocalModelRuntime.engine);
      final now = DateTime(2026, 12, 7, 10);
      final planning = await assistant.respond(
        userText: '帮我规划明天的数学复习', previousUserTurns: const [], now: now,
        planningFacts: '明天有数学考试；任务清单里有高等数学复习。',
        planningFallback: '先复习高等数学；没有修改任何任务。',
      );
      print('DIALOG_PROBE planning kind=${planning.kind.name} text=${planning.text}');
      expect(planning.kind, AssistantDecisionKind.chat);
      final first = await assistant.respond(
        userText: '帮我加个任务', previousUserTurns: const [], now: now,
      );
      print('DIALOG_PROBE first kind=${first.kind.name} reason=${first.reason}');
      expect(first.kind, AssistantDecisionKind.ask);
      final second = await assistant.respond(
        userText: '明天下午三点开会', previousUserTurns: const ['帮我加个任务'],
        previousAssistantReplies: [first.text], now: now,
      );
      print('DIALOG_PROBE second kind=${second.kind.name} reason=${second.reason} due=${second.dueAt}');
      expect(second.kind, AssistantDecisionKind.createTask);
      expect(second.dueAt, DateTime(2026, 12, 8, 15));
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
