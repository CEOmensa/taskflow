import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';
import 'package:taskflow/features/ai_cloud/presentation/cloud_model_page.dart';
import 'package:taskflow/features/ai_takeover/presentation/ai_takeover_sheet.dart';

class MemorySettings implements SettingsRepository {
  final data = <String, String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<Map<String, String>> readAll() async => Map.of(data);
  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }
}

class TestCloudClient extends CloudApiClient {
  TestCloudClient({this.fail = false});
  final bool fail;
  int calls = 0;

  @override
  Future<String> send({
    required String url,
    required String model,
    required String apiKey,
    required List<Map<String, String>> messages,
  }) async {
    calls++;
    if (fail) throw const HttpException('认证失败，请检查 API Key 或权限');
    return '收到';
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cn.edu.cumt.taskflow/keystore');
  testWidgets('验证失败不保存模型，修正后验证成功才保存', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => 'encrypted',
    );
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await tester.binding.setSurfaceSize(const Size(1000, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = CloudModelStore.instance;
    await store.attach(MemorySettings());
    final client = TestCloudClient(fail: true);
    await tester.pumpWidget(MaterialApp(home: CloudModelPage(client: client)));
    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    final keyField = find.byType(TextField).last;
    await tester.enterText(keyField, 'wrong-key');
    await tester.ensureVisible(find.text('保存为新模型'));
    await tester.tap(find.text('保存为新模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('验证并保存'));
    await tester.pumpAndSettle();
    expect(client.calls, 1);
    expect(store.configs, isEmpty);
    expect(find.text('云端认证失败，请检查 API Key 或权限'), findsOneWidget);
    expect(find.text('验证失败'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(keyField).controller!.text, 'wrong-key');

    final success = TestCloudClient();
    await tester.pumpWidget(MaterialApp(home: CloudModelPage(key: const Key('retry'), client: success)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'correct-key');
    await tester.ensureVisible(find.text('保存为新模型'));
    await tester.tap(find.text('保存为新模型'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('验证并保存'));
    await tester.pumpAndSettle();
    expect(success.calls, 1);
    expect(store.configs, hasLength(1));
    expect(find.text('验证成功，模型已保存'), findsOneWidget);
    await store.attach(MemorySettings());
  });
  testWidgets('模型仓库展示用途，不提供共享模型切换', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => 'encrypted',
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1000, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = CloudModelStore.instance;
    await store.attach(MemorySettings());
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'test',
    );
    await store.save(
      url: 'https://api.moonshot.cn/v1',
      model: 'moonshot-v1-8k',
      apiKey: 'test',
    );
    await store.selectAssistantModel(store.configs.first.id);
    await tester.pumpWidget(const MaterialApp(home: CloudModelPage()));
    expect(find.text('DeepSeek · deepseek-chat'), findsOneWidget);
    expect(find.text('Moonshot AI · moonshot-v1-8k'), findsOneWidget);
    expect(find.text('切换'), findsNothing);
    expect(find.textContaining('助手使用中'), findsNothing);
    await store.attach(MemorySettings());
  });
  testWidgets('接管模型切换需要确认，取消不变，确认后启用云端', (tester) async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => 'encrypted',
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(1000, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = CloudModelStore.instance;
    await store.attach(MemorySettings());
    await store.save(
      url: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
      apiKey: 'test',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AiTakeoverSheet())),
      ),
    );
    await tester.pump();
    expect(find.textContaining('本地模型'), findsOneWidget);
    expect(find.text('跟随 AI 助手'), findsNothing);
    await tester.tap(find.byKey(const Key('takeover-manage-models')));
    await tester.pumpAndSettle();
    expect(find.text('DeepSeek · deepseek-chat'), findsOneWidget);
    await tester.tap(find.text('DeepSeek · deepseek-chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('通知正文会发送至 api.deepseek.com'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.takeoverUsesLocal, isTrue);
    await tester.tap(find.text('DeepSeek · deepseek-chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用'));
    await tester.pumpAndSettle();
    expect(store.takeoverConfig!.id, store.config!.id);
    expect(store.assistantUsesLocal, isTrue);
    await store.attach(MemorySettings());
  });
}

