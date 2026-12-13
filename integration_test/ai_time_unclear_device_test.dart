import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';

import 'support/assistant_turn_harness.dart';

/// **时间有歧义时，回复不能让人以为"已经存了一条、只是时间空着"**。
///
/// 2026-12-05 00:45 的复跑（`ai_independent_3_device_test`）里，I7
/// 「帮我加个明天十点的会」的回复是：
///   原文还提到了时间，但无法可靠换算成具体时刻，时间留空待确认。
/// 而这次一条都没建。这句话是首页快速添加表单的文案，搬到这里就变成了
/// 假描述"有东西被保存了"。
///
/// 本条只验一件事：同一句话在设备上，回复是否明确说"还没记"。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'TU', createdIds: <String>[]);

  testWidgets('时间有歧义：回复要说清"还没记"，且不能出现"留空/待确认"',
      (WidgetTester tester) async {
    addTearDown(() async {
      await log.cleanup();
      log.summarize();
    });

    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();
    expect(controller.status.filePresent, isTrue, reason: '设备上没有模型文件');
    if (!controller.status.engineLoaded) {
      await controller.loadEngine();
    }
    if (!controller.status.inferenceVerified) {
      await controller.runSmokeTest();
    }
    expect(controller.status.usable, isTrue,
        reason: '模型不可用，这轮没有结论：${controller.status.failure}');

    await AppBootstrap.boot();
    await openAssistant(tester);

    final Turn t = await sendAndWait(tester, '帮我加个明天十点的会');
    final String r = t.reply ?? '';
    final bool noSavedClaim =
        !r.contains('留空') && !r.contains('待确认') && !r.contains('已添加');
    final bool saysNotSaved = r.contains('还没记') || r.contains('没记');
    final bool ok = t.added.isEmpty && noSavedClaim && saysNotSaved;

    log.record('TU1',
        input: '帮我加个明天十点的会',
        expected: '不建任务；回复明确说"还没记"，且不含"留空/待确认/已添加"',
        turn: t,
        pass: ok,
        failedAt: ok
            ? null
            : (t.added.isNotEmpty
                ? 'created_task'
                : (!noSavedClaim ? 'claims_saved_but_not' : 'unclear_wording')));
  });
}
