import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';
import 'package:taskflow/features/ai_local/presentation/ai_model_page.dart';

class MemorySettings implements SettingsRepository {
  final data = <String, String>{};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }

  @override
  Future<Map<String, String>> readAll() async => Map.of(data);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('有模型时显示列表和添加菜单', (tester) async {
    const channel = MethodChannel('cn.edu.cumt.taskflow/keystore');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => 'cipher',
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final cloud = CloudModelStore.instance;
    await cloud.attach(MemorySettings());
    await cloud.save(
      url: 'https://api.deepseek.com/v1',
      model: 'test-model',
      apiKey: 'test',
    );
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AiModelPage())),
    );
    await tester.pump();
    expect(find.text('DeepSeek · test-model'), findsOneWidget);
    expect(find.byKey(const Key('model-warehouse-local')), findsNothing);
    expect(find.byKey(const Key('model-warehouse-api')), findsNothing);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('本地模型导入'), findsOneWidget);
    expect(find.text('API 导入'), findsOneWidget);
  });
}
