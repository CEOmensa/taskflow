import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalModelController controller;
  final ai = AiTakeoverStore.instance;
  final store = ArrangementStore.instance;
  final now = DateTime(2026, 12, 7, 9);
  setUp(() async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: ['{"decision":"task","evidence":"提交实验报告"}'],
    );
    await engine.load(File('fake'));
    controller = LocalModelController(
      engine: engine,
      store: LocalModelStore(
        directoryProvider: () async => Directory.systemTemp,
      ),
    );
    LocalModelRuntime.useForTest(controller);
    AppClock.use(() => now);
    ai.resetForTest();
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
  });
  tearDown(() {
    ai.resetForTest();
    store.resetForTest();
    store.detachRepositoryForTest();
    AppClock.reset();
    LocalModelRuntime.resetForTest();
    controller.dispose();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  InboxMessage message(String id, String body) => InboxMessage(
    id: id,
    summary: body,
    detail: body,
    receivedAt: now,
    status: MessageStatus.review,
  );

  test('开启后消息成功入库会自动处理，重复通知不生成第二条安排', () async {
    await ai.enable(mode: AiTakeoverMode.automatic);
    ai.startMonitoring();
    await store.insertMessage(0, message('task-1', '请于12月10日前提交实验报告'));
    await store.insertMessage(0, message('noise-1', '实验报告已经提交'));
    await settle();
    expect(store.byMessageId('task-1')!.isActive, isTrue);
    expect(store.byMessageId('noise-1')!.isActive, isFalse);
    expect(ai.draftOf('noise-1'), isNotNull);
    await ai.runPending();
    expect(store.all.where((a) => a.messageId == 'task-1'), hasLength(1));
  });

  test('关闭后新消息不会被后台接管', () async {
    await ai.enable(mode: AiTakeoverMode.automatic);
    ai.startMonitoring();
    await ai.disable();
    await store.insertMessage(0, message('task-2', '请于12月10日前提交实验报告'));
    await settle();
    expect(store.byMessageId('task-2')!.isActive, isFalse);
  });
  test('消息写入排队期间关闭接管，不会在后续写入清单', () async {
    final repo = GatedArrangementRepository();
    await store.loadFromRepository(repo, seedIfEmpty: const <Arrangement>[]);
    await ai.enable(mode: AiTakeoverMode.automatic);
    ai.startMonitoring();
    repo.gate = Completer<void>();
    final inserting = store.insertMessage(
      0,
      message('task-race', '请于12月10日前提交实验报告'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await ai.disable();
    repo.gate!.complete();
    await inserting;
    await settle();
    expect(store.byMessageId('task-race')!.isActive, isFalse);
  });
}
