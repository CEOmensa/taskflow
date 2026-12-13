import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_cloud/data/cloud_model_store.dart';
import 'package:taskflow/features/ai_cloud/presentation/cloud_model_page.dart';

void main() {
  testWidgets('四家模型卡片与旧模型可选择，小屏放大字体不溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.35)),
          child: child!,
        ),
        home: const CloudModelPage(),
      ),
    );
    await tester.tap(find.text('通义千问（百炼）'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('更多模型'), 300, scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('更多模型'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('千问 Qwen3.5 Plus'), 300, scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('千问 Qwen3.5 Plus'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('cloud-model-id')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester.widget<TextField>(find.byKey(const Key('cloud-model-id'))).controller!.text,
      'qwen3.5-plus',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('服务商预设填写地址并清除上个服务商的模型和密钥', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MaterialApp(home: CloudModelPage()));
    await tester.tap(find.text('DeepSeek'));
    await tester.pump();
    final fields = find.byType(TextField);
    expect(
      tester.widget<TextField>(fields.at(0)).controller!.text,
      'https://api.deepseek.com/v1',
    );
    expect(find.text('DeepSeek V4.1 Flash'), findsOneWidget);
    await tester.enterText(fields.at(1), 'old-model');
    await tester.enterText(fields.at(2), 'example-key');
    await tester.tap(find.text('月之暗面'));
    await tester.pump();
    expect(
      tester.widget<TextField>(fields.at(0)).controller!.text,
      'https://api.moonshot.cn/v1',
    );
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      'kimi-k3.1-pro',
    );
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, isEmpty);
    expect(find.text('Kimi K3.1 Pro'), findsOneWidget);
    await tester.ensureVisible(find.text('Kimi K3.1 Pro 高速版'));
    await tester.tap(find.text('Kimi K3.1 Pro 高速版'));
    await tester.pump();
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      'kimi-k3.1-pro-highspeed',
    );
    await tester.enterText(fields.at(1), 'custom-model');
    expect(
      tester.widget<TextField>(fields.at(1)).controller!.text,
      'custom-model',
    );
    for (final item in cloudProviderPresets.entries) {
      expect(
        identifyProvider(validateCloudBase(item.value)),
        isNotNull,
        reason: item.key,
      );
    }
  });
}
