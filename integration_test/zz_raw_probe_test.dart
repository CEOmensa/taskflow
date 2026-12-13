import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_assistant/data/assistant_engine.dart';
import 'package:taskflow/features/ai_assistant/domain/assistant_contract.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

/// 临时探针：把模型对特定输入的**原始输出**打出来。
///
/// 存在的唯一理由：S2「明天下午三点开会」被回了「我没有真的写进清单」，
/// 到底是模型选了 chat 并谎称已记，还是 create_task 被校验层拦下？
/// 不看到原始 JSON，任何修法都是猜。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('打印原始模型输出', (WidgetTester tester) async {
    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();
    expect(controller.status.filePresent, isTrue, reason: '设备上没有模型文件');
    if (!controller.status.engineLoaded) {
      await controller.loadEngine();
    }
    final LocalInferenceEngine engine = LocalModelRuntime.engine;

    const List<String> inputs = <String>[
      '明天下午三点开会',
      '明天上午十点交表',
      '明天下午三点开会',
    ];
    for (final String input in inputs) {
      final GenerateResult r = await engine.generate(
        buildAssistantMessages(userText: input, previousUserTurns: const <String>[]),
        const GenerateOptions(
          grammar: assistantJsonGrammar,
          maxTokens: LocalAssistantReplyEngine.maxTokens,
          temperature: 0,
        ),
      );
      // ignore: avoid_print
      print('[RAW] input=「$input」 failed=${r.failed} empty=${r.isEmpty} '
          'error=${r.error} text=<<<${r.text}>>>');
      if (!r.failed && !r.isEmpty) {
        final AssistantModelOutput o = AssistantModelOutput.parse(r.text);
        // ignore: avoid_print
        print('[RAW]   parsed action=${o.action.name} task=「${o.taskText}」 '
            'time=「${o.timeText}」 reply=「${o.reply}」 err=${o.error}');
      }
    }
    expect(engine.isLoaded, isTrue);
  });
}
