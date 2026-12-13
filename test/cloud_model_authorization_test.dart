import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_inference_engine.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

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

class RecordingClient extends CloudApiClient {
  int calls = 0;
  List<Map<String, String>>? sentMessages;
  @override
  Future<String> send({
    required String url,
    required String model,
    required String apiKey,
    required List<Map<String, String>> messages,
  }) async {
    calls++;
    sentMessages = messages;
    return '{"decision":"task","evidence":"带电脑"}';
  }
}

void main() {
  test('云端错误区分配置、响应格式和余额', () {
    expect(
      cloudErrorMessage(const FormatException('secret')),
      '请求配置格式无效，请检查地址、模型 ID 和 API Key',
    );
    expect(
      cloudErrorMessage(const CloudResponseFormatException('empty_content')),
      '云端响应格式异常或内容为空，请重试',
    );
    expect(
      cloudErrorMessage(const HttpException('余额不足')),
      '云端账户余额不足，请检查服务商账户',
    );
  });
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cn.edu.cumt.taskflow/keystore');
  final store = CloudModelStore.instance;
  late MemorySettings settings;
  setUp(() async {
    settings = MemorySettings();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'wrap') return 'encrypted-placeholder';
      if (call.method == 'unwrap') return 'sample-test-key';
      return null;
    });
    await store.attach(settings);
  });
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  test('保存只存密文，授权分别持久化，更换配置撤销授权', () async {
    await store.save(
      url: 'https://api.example.com/v1',
      model: 'model-a',
      apiKey: 'sample-test-key',
    );
    expect(settings.values.values.single, isNot(contains('sample-test-key')));
    expect(store.config!.assistantEnabled, false);
    expect(store.config!.takeoverEnabled, false);
    await store.setAssistantEnabled(true);
    await store.setTakeoverEnabled(true);
    await store.attach(settings);
    expect(store.config!.assistantEnabled, true);
    expect(store.config!.takeoverEnabled, true);
    await store.setAssistantEnabled(false);
    expect(store.config!.takeoverEnabled, true);
    await store.save(
      url: 'https://api.example.com/v1',
      model: 'model-b',
      apiKey: 'sample-test-key',
    );
    expect(store.config!.assistantEnabled, false);
    expect(store.config!.takeoverEnabled, false);
  });

  test('解密期间撤销接管授权时不发送请求', () async {
    await store.save(
      url: 'https://api.example.com/v1',
      model: 'model-a',
      apiKey: 'sample-test-key',
    );
    await store.setTakeoverEnabled(true);
    final started = Completer<void>();
    final unblock = Completer<String>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'unwrap') {
        started.complete();
        return unblock.future;
      }
      return 'encrypted-placeholder';
    });
    final engine = CloudInferenceEngine(store.config!, forTakeover: true);
    final resultFuture = engine.generate(const [
      ChatTurn.user('测试提醒'),
    ], const GenerateOptions());
    await started.future;
    await store.setTakeoverEnabled(false);
    unblock.complete('sample-test-key');
    final result = await resultFuture.timeout(const Duration(seconds: 2));
    expect(result.stopped, true);
  });
  test('接管独立模型持久化且切换助手不会改变接管', () async {
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'a',
      apiKey: 'key',
    );
    final a = store.config!.id;
    await store.save(
      url: 'https://api.moonshot.cn/v1',
      model: 'b',
      apiKey: 'key',
    );
    final b = store.config!.id;
    await store.setAssistantEnabled(true);
    await store.selectTakeoverModel(a);
    expect(store.config!.id, b);
    expect(store.config!.assistantEnabled, isTrue);
    expect(store.takeoverConfig!.id, a);
    await store.select(a);
    expect(store.takeoverConfig!.id, a);
    await store.attach(settings);
    expect(store.takeoverConfig!.id, a);
    await store.remove(a);
    expect(store.takeoverUsesLocal, isFalse);
    expect(store.takeoverConfig, isNull);
  });
  test('仓库新增、重启和删除不会让两个功能切换到别的模型', () async {
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'a',
      apiKey: 'key',
    );
    final a = store.config!.id;
    await store.selectAssistantModel(a);
    await store.save(
      url: 'https://api.moonshot.cn/v1',
      model: 'b',
      apiKey: 'key',
      selectAsActive: false,
    );
    final b = store.configs.last.id;
    await store.selectTakeoverModel(b);
    expect(store.assistantConfig?.id, a);
    expect(store.takeoverConfig?.id, b);
    await store.attach(settings);
    expect(store.assistantConfig?.id, a);
    expect(store.takeoverConfig?.id, b);
    await store.remove(a);
    expect(store.assistantUsesLocal, isFalse);
    expect(store.assistantConfig, isNull);
    expect(store.takeoverConfig?.id, b);
    await store.attach(settings);
    expect(store.assistantConfig, isNull);
    expect(store.takeoverConfig?.id, b);
  });
  test('解密期间更改接管模型不阻止助手调用原模型', () async {
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'a',
      apiKey: 'key',
    );
    final id = store.config!.id;
    await store.selectAssistantModel(id);
    final started = Completer<void>();
    final unblock = Completer<String>();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'unwrap') {
        started.complete();
        return unblock.future;
      }
      return 'encrypted-placeholder';
    });
    final client = RecordingClient();
    final engine = CloudInferenceEngine(store.assistantConfig!, client: client);
    final pending = engine.generate(const [
      ChatTurn.user('测试'),
    ], const GenerateOptions());
    await started.future;
    await store.selectTakeoverModel(id);
    unblock.complete('key');
    expect((await pending).failed, isFalse);
    expect(client.calls, 1);
  });
  test('旧共享模式迁移时固定两边原有选择', () async {
    settings.values['cloud_models_v2'] = '{"activeId":"a","takeoverMode":"legacy","configs":[{"id":"a","url":"https://api.deepseek.com/v1","model":"chat","provider":"DeepSeek","key":"cipher","assistantEnabled":true,"takeoverEnabled":true}]}';
    await store.attach(settings);
    expect(store.assistantConfig?.id, 'a');
    expect(store.takeoverConfig?.id, 'a');
    await store.selectAssistantModel(null);
    expect(store.assistantUsesLocal, isTrue);
    expect(store.takeoverConfig?.id, 'a');
    await store.attach(settings);
    expect(store.assistantUsesLocal, isTrue);
    expect(store.takeoverConfig?.id, 'a');
  });
  test('跟随助手时未经接管授权的云模型不自动发送', () async {
    await store.followAssistantForTakeover();
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'a',
      apiKey: 'key',
    );
    await store.setAssistantEnabled(true);
    expect(store.takeoverUsesLocal, isFalse);
    expect(store.takeoverConfig, isNull);
    await store.setTakeoverEnabled(true);
    expect(store.takeoverConfig, isNotNull);
  });
  test('升级时跟随模式固定为当前模型，不会新增云端授权', () async {
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'a',
      apiKey: 'key',
    );
    await store.setAssistantEnabled(true);
    await store.setTakeoverEnabled(true);
    await store.followAssistantForTakeover();
    final selected = store.config!.id;
    await store.attach(settings);
    expect(store.takeoverMode, 'cloud');
    expect(store.takeoverConfig!.id, selected);
    await store.setAssistantEnabled(false);
    expect(store.takeoverConfig!.id, selected);
  });
  test('独立授权后才向云端发送指定消息', () async {
    await store.save(
      url: 'https://api.example.com/v1',
      model: 'model-a',
      apiKey: 'sample-test-key',
    );
    final denied = RecordingClient();
    final disabled = CloudInferenceEngine(
      store.config!,
      forTakeover: true,
      client: denied,
    );
    expect(
      (await disabled.generate(const [
        ChatTurn.user('记得明天带电脑'),
      ], const GenerateOptions())).stopped,
      true,
    );
    expect(denied.calls, 0);
    await store.setTakeoverEnabled(true);
    final client = RecordingClient();
    final enabled = CloudInferenceEngine(
      store.config!,
      forTakeover: true,
      client: client,
    );
    final result = await enabled.generate(const [
      ChatTurn.user('记得明天带电脑'),
    ], const GenerateOptions());
    expect(result.failed, false);
    expect(client.calls, 1);
    expect(client.sentMessages!.single['content'], '记得明天带电脑');
    final assistantClient = RecordingClient();
    final assistant = CloudInferenceEngine(
      store.config!,
      client: assistantClient,
    );
    expect(
      (await assistant.generate(const [
        ChatTurn.user('测试'),
      ], const GenerateOptions())).stopped,
      true,
    );
    expect(assistantClient.calls, 0);
  });
  test('旧配置迁移，多模型重启保留，切换撤销授权并按卡片删除', () async {
    settings.values.remove('cloud_models_v2');
    settings.values['cloud_model_v1'] = '{"url":"https://api.deepseek.com/v1","model":"deepseek-chat","provider":"DeepSeek","key":"encrypted-placeholder","assistantEnabled":true,"takeoverEnabled":true}';
    await store.attach(settings);
    expect(store.configs, hasLength(1));
    expect(store.config!.assistantEnabled, isTrue);
    final first = store.config!;
    await store.save(
      url: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
      apiKey: 'sample-test-key',
    );
    final second = store.config!;
    expect(store.configs, hasLength(2));
    expect(second.assistantEnabled, isFalse);
    await store.attach(settings);
    expect(store.configs.map((c) => c.model), [
      'deepseek-chat',
      'moonshot-v1-8k',
    ]);
    await store.select(first.id);
    expect(store.config!.model, 'deepseek-chat');
    expect(store.config!.assistantEnabled, isTrue);
    expect(store.config!.takeoverEnabled, isTrue);
    await store.remove(second.id);
    await store.attach(settings);
    expect(store.configs, hasLength(1));
    expect(store.config!.model, 'deepseek-chat');
    await store.remove(first.id);
    await store.attach(settings);
    expect(store.configs, isEmpty);
    expect(store.config, isNull);
  });
}
