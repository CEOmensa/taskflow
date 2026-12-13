import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_takeover/domain/takeover_model_classifier.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import '../test/support/fake_arrangement_repository.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('真实模型执行接管判断', (tester) async {
    final dir = await getApplicationSupportDirectory();
    final result = File('${dir.path}/takeover_real_model_result.txt');
    Future<void> record(String value) =>
        result.writeAsString('$value\n', mode: FileMode.append, flush: true);
    await record('START');
    try {
      final model = File('${dir.path}/ai_local/model.gguf');
      expect(await model.exists(), isTrue);
      final engine = LocalModelRuntime.engine;
      final loaded = await tester.runAsync(() => engine.load(model));
      expect(loaded?.success, isTrue);
      await record('LOADED');
      final decision = await tester.runAsync(
        () => TakeoverModelClassifier(engine).classify('请提交实验报告'),
      );
      await record(
        'RESULT ${decision?.decision ?? 'unusable'} evidence=${decision?.evidence ?? ''}',
      );
      expect(decision?.decision, 'task');
      await record('MODEL_PASS');
      final store = ArrangementStore.instance;
      final ai = AiTakeoverStore.instance;
      ai.resetForTest();
      store.resetForTest();
      await store.loadFromRepository(
        FailingArrangementRepository(),
        seedIfEmpty: const <Arrangement>[],
      );
      final now = DateTime.now();
      await store.insertMessage(
        0,
        InboxMessage(
          id: 'device-model-task',
          summary: '请提交实验报告',
          detail: '请提交实验报告',
          receivedAt: now,
          status: MessageStatus.review,
        ),
      );
      final converted = await tester.runAsync(
        () => ai.enable(mode: AiTakeoverMode.automatic),
      );
      await record('CONVERT ${converted?.converted ?? -1}');
      expect(converted?.converted, 1);
      expect(store.byMessageId('device-model-task')?.isActive, isTrue);
      await record('MODEL_TO_LIST_PASS');
    } catch (e, stack) {
      await record('FAIL $e $stack');
      rethrow;
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
