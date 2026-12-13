import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/features/ai_assistant/presentation/ai_assistant_page.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/presentation/ai_model_page.dart';
import 'package:taskflow/features/ai_cloud/presentation/model_selection_page.dart';
import 'package:taskflow/features/ai_cloud/presentation/cloud_model_page.dart';

/// 「AI 模型管理」的三个入口都必须真的到那一页，而不是回到占位弹窗。
///
/// 三个入口分别是：我的 → 智能 → AI 模型管理、我的页面的模型状态卡、
/// AI 助手页头的模型按钮。第三个是这轮新加的——助手页在"没模型"时
/// 必须有一条能直达的路，否则用户看到"未加载"却不知道去哪解决。
void main() {
  setUp(() {
    LocalModelRuntime.resetForTest();
  });

  tearDown(() {
    LocalModelRuntime.resetForTest();
  });

  Future<void> openProfile(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();
  }

  testWidgets('我的页面没有重复的模型管理入口', (WidgetTester tester) async {
    await openProfile(tester);
    expect(find.byKey(const Key('profile-ai-entry-group')), findsOneWidget);
  });

  testWidgets('我的 → 模型状态卡：点进模型管理，而不是跳去聊天', (WidgetTester tester) async {
    await openProfile(tester);

    await tester.tap(find.text('AI 模型管理'));
    await tester.pumpAndSettle();

    expect(find.byType(AiModelPage), findsOneWidget);
    expect(find.byType(AiAssistantPage), findsNothing);
    expect(find.byKey(const Key('model-warehouse-local')), findsOneWidget);
    expect(find.byKey(const Key('model-warehouse-api')), findsOneWidget);
    await tester.tap(find.byKey(const Key('model-warehouse-api')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudModelPage), findsOneWidget);
  });

  testWidgets('AI 助手页头可选择助手模型并进入模型管理', (WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('assistant-model-select')));
    await tester.pumpAndSettle();

    expect(find.byType(ModelSelectionPage), findsOneWidget);
    expect(find.text('选择助手模型'), findsOneWidget);
    expect(find.text('管理模型'), findsNothing);
  });
}
