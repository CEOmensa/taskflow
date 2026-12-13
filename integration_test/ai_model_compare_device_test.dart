// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/models/arrangement_type.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('相同条件比较本地模型类型判断', (tester) async {
    await tester.runAsync(() async {
      final root = await getExternalStorageDirectory();
      final dir = Directory('${root!.path}/taskflow_model_comparison');
      await dir.create(recursive: true);
      const candidateName = String.fromEnvironment('CANDIDATE_FILE', defaultValue: 'candidate.gguf');
      const label = String.fromEnvironment('CANDIDATE_LABEL', defaultValue: '1.7B');
      const runBaseline = bool.fromEnvironment('RUN_BASELINE', defaultValue: true);
      final candidate = File('${dir.path}/$candidateName');
      final results = File('${dir.path}/comparison_results.txt');
      await results.writeAsString('');
      Future<void> record(String value) async {
        print(value);
        await results.writeAsString('$value\n', mode: FileMode.append, flush: true);
      }
      if (!await candidate.exists()) {
        await record('MODEL_COMPARE_READY ${dir.path}');
        return;
      }
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      final native = LocalModelRuntime.engine;
      expect(native.isLoaded, isTrue);
      final samples = <(String, String, ArrangementType)>[
        ('exam', '明天上午十点参加英语考试', ArrangementType.exam),
        ('apply', '明天上午十点报名英语考试', ArrangementType.task),
        ('meeting', '明天下午三点开组会', ArrangementType.personal),
        ('ticket', '明天下午三点去取演唱会门票', ArrangementType.task),
        ('film', '明天下午三点去看电影', ArrangementType.personal),
        ('report', '明天下午三点领取体检报告', ArrangementType.task),
      ];
      Future<void> run(String name) async {
        final assistant = LocalAssistantReplyEngine(engine: native);
        var correct = 0;
        for (final sample in samples) {
          final watch = Stopwatch()..start();
          final timer = Timer(const Duration(seconds: 30), () { unawaited(assistant.stop()); });
          final decision = await assistant.respond(userText: sample.$2,
              previousUserTurns: const [], now: DateTime(2026, 12, 7, 8));
          timer.cancel();
          final pass = decision.canCreate && decision.itemType == sample.$3 && decision.dueAt != null;
          if (pass) correct++;
          await record('COMPARE model=$name case=${sample.$1} pass=$pass kind=${decision.kind.name} '
              'type=${decision.itemType?.name} expected=${sample.$3.name} '
              'reason=${decision.reason} ms=${watch.elapsedMilliseconds} rss=${ProcessInfo.currentRss}');
        }
        await record('COMPARE_SUMMARY model=$name correct=$correct total=${samples.length}');
      }
      if (runBaseline) await run('0.8B');
      await native.unload();
      final watch = Stopwatch()..start();
      final load = await native.load(candidate, contextLength: 4096);
      await record('COMPARE_LOAD model=$label ok=${load.success} ms=${watch.elapsedMilliseconds} rss=${ProcessInfo.currentRss}');
      if (!load.success) {
        await record('COMPARE_ERROR candidate_load_failed');
        return;
      }
      await run(label);
      await native.unload();
      await record('COMPARE_DONE');
    });
  }, timeout: const Timeout(Duration(minutes: 12)));
}
