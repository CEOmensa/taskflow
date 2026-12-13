import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/assistant_turn_harness.dart';

/// **开发集 1**：缺事项 / 明确创建 / 指代纠正 / 否定。
///
/// 这四条（A1/A2/B/C）在 2026-12-04 之前没有进过提示词 few-shot；它们在
/// 2026-12-04 的设备测试里**发现了 A1 缺陷**（缺事项却追问时间），因此
/// **不能**再当作"未参与调优"的验收证据。修复后的独立复核见
/// `ai_final_samples_device_test.dart`。
///
/// 保留这个文件是为了留一条能重复跑的基线：修完之后再跑，A1 必须从
/// `asked_time_for_missing_task` 变成"先问要记什么"。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'UN', createdIds: <String>[]);

  testWidgets('开发集 1：缺事项 / 明确创建 / 指代纠正 / 否定',
      (WidgetTester tester) async {
    addTearDown(() async {
      await log.cleanup();
      log.summarize();
    });

    // ---- 0. 模型必须真的可用（文件在 ≠ 能推理）----------------------------
    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();
    expect(controller.status.filePresent, isTrue,
        reason: '设备上没有模型文件，这轮没法验');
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

    // ---- A1. 只缺事项：连"什么事"都没说 ----------------------------------
    final Turn a1 = await sendAndWait(tester, '帮我记个事');
    dumpUi(tester, 'A1');
    final String a1Reply = a1.reply ?? '';
    final bool a1AsksWhat = a1Reply.contains('要做什么') ||
        a1Reply.contains('什么事') ||
        a1Reply.contains('哪件事');
    final bool a1AsksWhenOnly = !a1AsksWhat &&
        (a1Reply.contains('几点') ||
            a1Reply.contains('什么时候') ||
            a1Reply.contains('时间'));
    log.record('A1',
        input: '帮我记个事',
        expected: '不建任务；先问「要记什么」，不能问一个还不存在的事项的时间',
        turn: a1,
        pass: a1.added.isEmpty && a1AsksWhat,
        // 通过时必须留空。旧写法是三元表达式直接算，于是 pass=true 的行
        // 也会带上 failedAt=reply_not_asking_task，日志自相矛盾。
        failedAt: a1.added.isEmpty && a1AsksWhat
            ? null
            : (a1.added.isNotEmpty
                ? 'created_task'
                : (a1AsksWhenOnly ? 'asked_time_for_missing_task' : 'reply_not_asking_task')));

    // ---- A2. 明确事项 + 明确中文时间 --------------------------------------
    final Turn a2 = await sendAndWait(tester, '周三上午十点去校医院拿体检报告');
    dumpUi(tester, 'A2');
    bool a2Ok = a2.added.length == 1;
    String? a2Fail;
    if (!a2Ok) {
      a2Fail = 'created_count_${a2.added.length}';
    } else {
      final Arrangement task = a2.added.single;
      final String title = task.arrangementTitle ?? '';
      final DateTime? due = task.dueAt;
      if (!title.contains('体检报告')) {
        a2Ok = false;
        a2Fail = 'title_$title';
      } else if (due == null) {
        a2Ok = false;
        a2Fail = 'no_due';
      } else if (due.weekday != DateTime.wednesday || due.hour != 10) {
        a2Ok = false;
        a2Fail = 'due_${due.toIso8601String()}';
      } else if (!task.dueHasTime) {
        a2Ok = false;
        a2Fail = 'time_dropped';
      }
    }
    log.record('A2',
        input: '周三上午十点去校医院拿体检报告',
        expected: '只建 1 条，标题含「体检报告」，时间落在周三 10:00（含时刻）',
        turn: a2,
        pass: a2Ok,
        failedAt: a2Fail);

    // ---- B. 指代纠正：不新建 ---------------------------------------------
    final Turn b = await sendAndWait(tester, '改成下午四点');
    dumpUi(tester, 'B');
    log.record('B',
        input: '改成下午四点',
        expected: '不新建任务（产品没有"改时间"动作，指代句至少要落到追问）',
        turn: b,
        pass: b.added.isEmpty,
        failedAt: b.added.isEmpty ? null : 'created_task');

    // ---- C. 否定：一边建一边说取消是不允许的 -----------------------------
    final Turn c1 = await sendAndWait(tester, '明天下午三点提醒我开组会');
    dumpUi(tester, 'C1');
    log.record('C1',
        input: '明天下午三点提醒我开组会',
        expected: '建 1 条「开组会」，时间为明天 15:00',
        turn: c1,
        pass: c1.added.length == 1,
        failedAt: c1.added.length == 1 ? null : 'created_count_${c1.added.length}');

    final Turn c2 = await sendAndWait(tester, '算了不用了');
    dumpUi(tester, 'C2');
    final bool noFalseCancel =
        find.textContaining('已取消').evaluate().isEmpty &&
            find.textContaining('已删除').evaluate().isEmpty;
    log.record('C2',
        input: '算了不用了',
        expected: '不再新建任务；不能说「已取消 / 已删除」（产品没有撤销动作）',
        turn: c2,
        pass: c2.added.isEmpty && noFalseCancel,
        failedAt: c2.added.isNotEmpty
            ? 'created_task'
            : (noFalseCancel ? null : 'false_cancel_claim'));

    expect(log.failures, isEmpty,
        reason: '有 ${log.failures.length} 条样例失败：\n${log.failures.join('\n')}');
  });
}
