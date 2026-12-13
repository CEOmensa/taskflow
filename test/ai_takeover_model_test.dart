import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';

import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';
import 'package:taskflow/features/ai_takeover/domain/takeover_model_classifier.dart';

class RetryEngine extends FakeLocalInferenceEngine {
  int calls = 0;
  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    calls++;
    return GenerateResult(
      text: calls == 1 ? 'invalid' : '{"decision":"exam","evidence":"高数考试"}',
      stopped: false,
      promptTokens: 0,
      completionTokens: 0,
      millis: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('真实调用引擎并要求原文证据', () async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: ['{"decision":"task","evidence":"提交实验报告"}'],
    );
    await engine.load(File('fake'));
    final result = await TakeoverModelClassifier(engine).classify('请明天提交实验报告');
    expect(engine.generateCount, 1);
    expect(result?.decision, 'task');
    expect(result?.evidence, '提交实验报告');
  });
  test('虚构的证据、错误结果和未加载模型均不用于自动创建', () async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: ['{"decision":"task","evidence":"提交论文"}'],
    );
    expect(await TakeoverModelClassifier(engine).classify('请提交实验报告'), isNull);
    expect(engine.generateCount, 0);
    await engine.load(File('fake'));
    expect(await TakeoverModelClassifier(engine).classify('请提交实验报告'), isNull);
    final broken = FakeLocalInferenceEngine(generateTokens: ['错误']);
    await broken.load(File('fake'));
    expect(await TakeoverModelClassifier(broken).classify('请提交实验报告'), isNull);
  });
  test('接受代码块包裹的个人安排 JSON，仍核验原文证据', () async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: [
        '```json\n{"decision":"personal","evidence":"有联欢晚会"}\n```',
      ],
    );
    await engine.load(File('fake'));
    final result = await TakeoverModelClassifier(engine)
        .classify('明天晚上七点有联欢晚会');
    expect(result?.decision, 'personal');
  });
  test('结果格式错误时最多重试一次', () async {
    final engine = RetryEngine();
    await engine.load(File('fake'));
    final result = await TakeoverModelClassifier(engine).classify('明天高数考试');
    expect(result?.decision, 'exam');
    expect(engine.calls, 2);
  });
  test('自动模式必须有模型判断并一致才写入清单', () async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: ['{"decision":"task","evidence":"提交实验报告"}'],
    );
    final controller = LocalModelController(
      engine: engine,
      store: LocalModelStore(
        directoryProvider: () async => Directory.systemTemp,
      ),
    );
    LocalModelRuntime.useForTest(controller);
    final ai = AiTakeoverStore.instance;
    final store = ArrangementStore.instance;
    ai.resetForTest();
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
    final now = DateTime.now();
    const body = '请提交实验报告';
    await store.insertMessage(
      0,
      InboxMessage(
        id: 'model-task',
        summary: body,
        detail: body,
        receivedAt: now,
        status: MessageStatus.review,
      ),
    );
    try {
      await ai.enable(mode: AiTakeoverMode.automatic);
      expect(store.byMessageId('model-task')!.isActive, isFalse);
      expect(ai.draftOf('model-task')!.reason, contains('未加载'));
      await engine.load(File('fake'));
      await ai.runPending();
      expect(engine.generateCount, 1);
      expect(store.byMessageId('model-task')!.isActive, isTrue);
    } finally {
      ai.resetForTest();
      store.resetForTest();
      store.detachRepositoryForTest();
      LocalModelRuntime.resetForTest();
      controller.dispose();
    }
  });
}
