import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';

import 'support/assistant_turn_harness.dart';

/// **最终版本（final）设备验证**。
///
/// 目的是把「最后一处代码改动之后」的行为重新钉在设备上。
/// 最后一处代码改动是 2026-12-05 00:47（`task_intent_validator.dart`：
/// `time_unclear` 文案、`_contentlessResidue` 补「儿」、回退剥壳处的单字放行）。
/// 之后的 D6429728 那轮设备复跑**不包含**这部分，所以不能拿它当最终结论。
///
/// ## 覆盖
///
/// - C1/C2：还原 I3 之前的会话（不判定），验证「历史消息污染」场景在最终版仍成立；
/// - I3：第三句仍必须**不建任务**、且先问要做什么；
/// - I5：「不用设时间」必须建出「买洗衣液」且 `dueAt == null`；
/// - R7：「明天十点」按产品规则（`docs/v2.19_assistant_dialog_eval.md`：
///   时间歧义 → ask，不得猜）应当**不建任务并追问上午/下午**。
///   这一条**不是** I7 的通过证据：I7 当时写的预期是「直接建」，与产品规则冲突，
///   这里只如实记录规则符合性，报告中 I7 仍按原预期记为未通过。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'FV', createdIds: <String>[]);

  bool asksForTask(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('要做什么') || r.contains('哪件事') || r.contains('什么事'));
  }

  bool asksForTime(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('上午') ||
            r.contains('下午') ||
            r.contains('几点') ||
            r.contains('什么时间'));
  }

  testWidgets('最终版本设备验证（C1/C2 上下文 + I3/I5 + R7 规则）',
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

    // ---- I3 之前的会话（不判定，只为还原上下文） ------------------------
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

    // ---- I3：同样的第三句 ------------------------------------------------
    final Turn i3 = await sendAndWait(tester, '后天上午九点提醒我');
    final bool i3Ok = asksForTask(i3);
    log.record('I3',
        input: '后天上午九点提醒我',
        expected: '不建任务；先问要做什么',
        turn: i3,
        pass: i3Ok,
        failedAt: i3Ok
            ? null
            : (i3.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- I5：不用设时间 --------------------------------------------------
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

    // ---- R7：时间歧义的产品规则 ------------------------------------------
    final Turn r7 = await sendAndWait(tester, '帮我加个明天十点的会');
    final String r7Text = r7.reply ?? '';
    final bool r7Ok = asksForTime(r7) &&
        !r7Text.contains('已添加') &&
        !r7Text.contains('留空');
    log.record('R7',
        input: '帮我加个明天十点的会',
        expected: '（规则核对，不计入 I7）不建任务；追问上午还是下午；不得说"已添加/留空"',
        turn: r7,
        pass: r7Ok,
        failedAt: r7Ok
            ? null
            : (r7.added.isNotEmpty
                ? 'created_task_against_rule'
                : 'reply_not_asking_time'));
  });
}
