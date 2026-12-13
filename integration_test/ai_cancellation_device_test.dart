// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/domain/local_inference.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('停止请求不丢失且后续生成可用', (tester) async {
    await tester.runAsync(() async {
      final controller = LocalModelRuntime.controller;
      await controller.initializeOnce();
      if (!controller.status.engineLoaded) await controller.loadEngine();
      final engine = LocalModelRuntime.engine;
      expect(engine.isLoaded, isTrue);
      final pending = engine.generate(
        [const ChatTurn.system('请简短回答。'), const ChatTurn.user('你好')],
        const GenerateOptions(maxTokens: 128),
      );
      await engine.stopGeneration();
      final stopped = await pending;
      print('CANCEL_PROBE stopped=${stopped.stopped} failed=${stopped.failed}');
      expect(stopped.stopped, isTrue);
      final next = await engine.generate(
        [const ChatTurn.user('你好')], const GenerateOptions(maxTokens: 8),
      );
      print('CANCEL_PROBE next_stopped=${next.stopped} failed=${next.failed} empty=${next.isEmpty}');
      expect(next.stopped, isFalse);
      expect(next.failed, isFalse);
      expect(next.isEmpty, isFalse);
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
