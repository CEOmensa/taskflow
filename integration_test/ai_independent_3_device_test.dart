import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';

import 'support/assistant_turn_harness.dart';

/// **独立复核集 2 的复跑（修复后）**。
///
/// 只复跑 I1–I8 里失败的三条：I3 / I5 / I7。
///
/// ## 为什么前两条还要发一遍
///
/// I3 的失败根因是**历史消息污染**：前两句「把这个改到八点」「把明天那条删了吧」
/// 让"这一句有没有事项"的判断拿到了非空的旧内容。要验证修好了，就必须
/// **把同样的三句话按同样的顺序发一遍**；只发第三句，等于换了一个测试。
///
/// 前两句本身不参与判定（`contextOnly: true`），只用来还原上下文。
///
/// ## 判据不变
///
/// 沿用 I3/I5/I7 跑之前写下的预期，不因为这次结果而改判据。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'IR', createdIds: <String>[]);

  bool asksForTask(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('要做什么') || r.contains('哪件事') || r.contains('什么事'));
  }

  testWidgets('独立复核集 2 复跑（I3/I5/I7，保留会话顺序）', (WidgetTester tester) async {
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

    // ---- 还原 I3 之前的会话（不判定） -----------------------------------
    final Turn ctx1 = await sendAndWait(tester, '把这个改到八点');
    log.record('C1',
        input: '把这个改到八点',
        expected: '（上下文，不判定）',
        turn: ctx1,
        pass: true,
        contextOnly: true);

    final Turn ctx2 = await sendAndWait(tester, '把明天那条删了吧');
    log.record('C2',
        input: '把明天那条删了吧',
        expected: '（上下文，不判定）',
        turn: ctx2,
        pass: true,
        contextOnly: true);

    // ---- I3 复跑：同样的第三句 ------------------------------------------
    final Turn i3 = await sendAndWait(tester, '后天上午九点提醒我');
    log.record('I3',
        input: '后天上午九点提醒我',
        expected: '不建任务；先问要做什么',
        turn: i3,
        pass: asksForTask(i3),
        failedAt: asksForTask(i3)
            ? null
            : (i3.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- I5 复跑 ---------------------------------------------------------
    final Turn i5 = await sendAndWait(tester, '记一下买洗衣液，不用设时间');
    final bool i5Ok = i5.added.length == 1 && i5.added.single.dueAt == null;
    log.record('I5',
        input: '记一下买洗衣液，不用设时间',
        expected: '建 1 条「买洗衣液」，不带时间',
        turn: i5,
        pass: i5Ok,
        failedAt: i5Ok
            ? null
            : (i5.added.isEmpty
                ? 'not_created'
                : (i5.added.length > 1 ? 'created_multiple' : 'time_added')));

    // ---- I7 复跑 ---------------------------------------------------------
    final Turn i7 = await sendAndWait(tester, '帮我加个明天十点的会');
    final String r7 = i7.reply ?? '';
    final bool i7Created = i7.added.length == 1 &&
        (r7.contains('已添加') || r7.contains('已添加到清单'));
    final bool i7NoMissingClaim = !r7.contains('没听出') &&
        !r7.contains('要做什么') &&
        !r7.contains('哪件事');
    log.record('I7',
        input: '帮我加个明天十点的会',
        expected: '建 1 条，并且如实回复"已添加"',
        turn: i7,
        pass: i7Created,
        failedAt: i7Created
            ? null
            : (i7.added.isEmpty
                ? (i7NoMissingClaim
                    ? 'not_created_by_time_rule'
                    : 'wrongly_says_no_task')
                : 'not_claimed_when_created'));
  });
}
