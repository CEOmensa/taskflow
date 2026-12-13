import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';

class MemorySettings implements SettingsRepository {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<Map<String, String>> readAll() async => Map.of(values);
  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

class DelayedClient extends CloudApiClient {
  final started = Completer<void>();
  final response = Completer<String>();
  @override
  Future<String> send({
    required String url,
    required String model,
    required String apiKey,
    required List<Map<String, String>> messages,
  }) {
    started.complete();
    return response.future;
  }

  @override
  void cancel() {
    /* Simulate an uncooperative transport returning late. */
  }
}

class InvalidResponseClient extends CloudApiClient {
  @override
  Future<String> send({
    required String url,
    required String model,
    required String apiKey,
    required List<Map<String, String>> messages,
  }) async {
    throw const CloudResponseFormatException('empty_content');
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cn.edu.cumt.taskflow/keystore');
  final cloud = CloudModelStore.instance;
  final ai = AiTakeoverStore.instance;
  final store = ArrangementStore.instance;
  final now = DateTime(2026, 12, 7, 9);
  setUp(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'wrap' ? 'ciphertext' : 'test-key',
    );
    await cloud.attach(MemorySettings());
    await cloud.save(
      url: 'https://api.example.com/v1',
      model: 'test-model',
      apiKey: 'test-key',
    );
    await cloud.setTakeoverEnabled(true);
    AppClock.use(() => now);
    ai.resetForTest();
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
    const body = '请于12月10日前提交实验报告';
    await store.insertMessage(
      0,
      InboxMessage(
        id: 'cloud-task',
        summary: body,
        detail: body,
        receivedAt: now,
        status: MessageStatus.review,
      ),
    );
  });
  tearDown(() {
    ai.resetForTest();
    store.resetForTest();
    store.detachRepositoryForTest();
    AppClock.reset();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
  test('云端确认原文后仍通过规则门禁创建', () async {
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    client.response.complete('{"decision":"task","evidence":"提交实验报告"}');
    await pending;
    expect(store.byMessageId('cloud-task')!.isActive, isTrue);
  });
  test('云端内容为空时消息保留并显示可操作的失败原因', () async {
    ai.cloudClientForTest = () => InvalidResponseClient();
    await ai.enable(mode: AiTakeoverMode.automatic);
    expect(store.byMessageId('cloud-task')!.isActive, isFalse);
    expect(ai.draftOf('cloud-task')!.reason, contains('响应格式异常或内容为空'));
  });
  test('云端识别课程后可自动创建个人安排', () async {
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
    const body = '明天早上八点上高数课';
    await store.insertMessage(
      0,
      InboxMessage(
        id: 'course',
        summary: body,
        detail: body,
        receivedAt: now,
        status: MessageStatus.review,
      ),
    );
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    client.response.complete('{"decision":"personal","evidence":"上高数课"}');
    await pending;
    final created = store.byMessageId('course')!;
    expect(created.isActive, isTrue);
    expect(created.arrangementType, ArrangementType.personal);
    expect(created.dueAt, DateTime(2026, 12, 8, 8));
  });
  test('考试原文可用作通知标题并提取日期地点', () async {
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
    const body = '明天晚上7点我们将在博三进行本学期的高数a1期末考试。';
    await store.insertMessage(
      0,
      InboxMessage(
        id: 'exam',
        summary: body,
        detail: body,
        notificationTitle: body,
        receivedAt: now,
        status: MessageStatus.review,
      ),
    );
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    client.response.complete('{"decision":"exam","evidence":"高数a1期末考试"}');
    await pending;
    final created = store.byMessageId('exam')!;
    expect(created.isActive, isTrue);
    expect(created.arrangementType, ArrangementType.exam);
    expect(created.arrangementTitle, '高数a1期末考试');
    expect(created.dueAt, DateTime(2026, 12, 8, 19));
    expect(created.location, '博三');
  });
  test('请求中撤销云端授权，迟到结果不能创建任务', () async {
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    await cloud.setTakeoverEnabled(false);
    client.response.complete('{"decision":"task","evidence":"提交实验报告"}');
    await pending;
    expect(store.byMessageId('cloud-task')!.isActive, isFalse);
  });
  test('请求期间关闭接管后，格式错误不会触发第二次请求', () async {
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    await ai.disable();
    client.response.complete('invalid');
    await pending;
    expect(store.byMessageId('cloud-task')!.isActive, isFalse);
  });
  test('接管请求期间切换助手模型不会中断接管', () async {
    final takeover = cloud.takeoverConfig!.id;
    await cloud.save(
      url: 'https://api.moonshot.cn/v1',
      model: 'assistant',
      apiKey: 'test-key',
      selectAsActive: false,
    );
    final assistant = cloud.configs.last.id;
    ai.startMonitoring();
    final client = DelayedClient();
    ai.cloudClientForTest = () => client;
    final pending = ai.enable(mode: AiTakeoverMode.automatic);
    await client.started.future;
    await cloud.selectAssistantModel(assistant);
    expect(cloud.takeoverConfig!.id, takeover);
    client.response.complete('{"decision":"task","evidence":"提交实验报告"}');
    await pending;
    expect(store.byMessageId('cloud-task')!.isActive, isTrue);
  });
}
