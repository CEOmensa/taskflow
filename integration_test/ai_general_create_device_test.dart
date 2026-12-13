// ignore_for_file: avoid_print
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/data/task_commit_service.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_query.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import '../test/support/fake_arrangement_repository.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('不同事项的实际模型识别与类型', (tester) async {
    await tester.runAsync(() async {
      final repository = FailingArrangementRepository();
      await ArrangementStore.instance.loadFromRepository(repository);
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      expect(controller.status.engineLoaded, isTrue);
      final assistant = LocalAssistantReplyEngine(engine: LocalModelRuntime.engine);
      final commits = TaskCommitService.usingStore();
      final now = DateTime(2026, 12, 7, 8);
      final samples = <(String, String, ArrangementType, DateTime)>[
        ('exam', '明天上午十点参加英语考试', ArrangementType.exam, DateTime(2026, 12, 8, 10)),
        ('meeting', '明天下午三点开组会', ArrangementType.personal, DateTime(2026, 12, 8, 15)),
        ('health', '明天下午四点去体检', ArrangementType.personal, DateTime(2026, 12, 8, 16)),
        ('parcel', '明天上午九点取快递', ArrangementType.task, DateTime(2026, 12, 8, 9)),
        ('bill', '后天中午十二点交水电费', ArrangementType.task, DateTime(2026, 12, 9, 12)),
        ('today', '我今天计划下午三点交报告', ArrangementType.task, DateTime(2026, 12, 7, 15)),
      ];
      int failures = 0;
      const only = String.fromEnvironment('GENERAL_CASE');
      for (final sample in samples) {
        if (only.isNotEmpty && sample.$1 != only) continue;
        final query = AssistantQueryEngine.detect(sample.$2);
        final timer = Timer(const Duration(seconds: 30), () { unawaited(assistant.stop()); });
        final decision = await assistant.respond(userText: sample.$2, previousUserTurns: const [], now: now);
        timer.cancel();
        Arrangement? item;
        if (query == null && decision.canCreate) {
          item = (await commits.commit(requestId: sample.$1, title: decision.taskTitle!,
              dueAt: decision.dueAt, dueHasTime: decision.dueHasTime, type: decision.itemType!)).arrangement;
        }
        final pass = item != null && item.arrangementType == sample.$3 && item.dueAt == sample.$4;
        if (!pass) failures++;
        print('GENERAL ${sample.$1} pass=$pass query=${query?.name} kind=${decision.kind.name} '
            'reason=${decision.reason} title=${decision.taskTitle} type=${item?.arrangementType} due=${item?.dueAt}');
      }
      print('GENERAL_SUMMARY failures=$failures total=${samples.length}');
      ArrangementStore.instance.detachRepositoryForTest();
      expect(failures, 0);
    });
  }, timeout: const Timeout(Duration(minutes: 5)));
}
