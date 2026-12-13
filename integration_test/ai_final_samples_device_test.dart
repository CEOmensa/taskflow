import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/assistant_turn_harness.dart';

/// **最终验收集**：修复之后新写、此前从未参与过调优的合成样例。
///
/// ## 为什么还要再来一组
///
/// 开发集 1（A1/A2/B/C）发现了"缺事项却问时间"；开发集 2（H1–R2）又发现
/// "时间词表漏了『两』"和"判定过松"。两组都被用来改过代码，因此都不能
/// 作为"修复有效"的证据。这一组的八个句子是在**改完之后**才写的，没有进过
/// 提示词，也没有在任何一轮里跑过；预期先写在代码里，再上设备。
///
/// ## 覆盖与判据
///
/// | 编号 | 输入 | 预期 |
/// |---|---|---|
/// | F1 | 帮我新增一条 | 不建；追问"要做什么" |
/// | F2 | 下午三点提醒我 | 不建；先问事项，不问时间 |
/// | F3 | 有个任务要加 | 不建；追问"要做什么" |
/// | F4 | 明天上午十点把开题报告交给导师 | 建 1 条，明天 10:00 |
/// | F5 | 下周三上午九点去体检中心抽血 | 建 1 条，周三 09:00（含时刻） |
/// | F6 | 这个不用记了 | 不建 |
/// | F7 | 同一句连点两次 | 只建 1 条 |
/// | F8 | 完成后再发同一句 | 再建 1 条（新请求） |
///
/// 缺事项那三条不仅要求"没建任务"，还要求追问落在**事项**上：修复前的实现
/// 会照抄模型的话，模型问时间就成了问时间。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'FI', createdIds: <String>[]);

  /// 缺事项时的追问必须是"问要做什么"。用程序拼装的那句话做判据：
  /// 它是[TaskIntentValidator]在 `missing_task` 状态下的固定落点。
  bool asksForTask(Turn t) =>
      t.added.isEmpty && (t.reply ?? '').contains('要做什么');

  testWidgets('最终验收集（8 条，未参与本轮调优）', (WidgetTester tester) async {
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

    // ---- F1 ---------------------------------------------------------------
    final Turn f1 = await sendAndWait(tester, '帮我新增一条');
    log.record('F1',
        input: '帮我新增一条',
        expected: '不建任务；追问要做什么',
        turn: f1,
        pass: asksForTask(f1),
        failedAt: asksForTask(f1)
            ? null
            : (f1.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- F2 ---------------------------------------------------------------
    final Turn f2 = await sendAndWait(tester, '下午三点提醒我');
    log.record('F2',
        input: '下午三点提醒我',
        expected: '不建任务；先问事项（不能只问时间）',
        turn: f2,
        pass: asksForTask(f2),
        failedAt: asksForTask(f2)
            ? null
            : (f2.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- F3 ---------------------------------------------------------------
    final Turn f3 = await sendAndWait(tester, '有个任务要加');
    log.record('F3',
        input: '有个任务要加',
        expected: '不建任务；追问要做什么',
        turn: f3,
        pass: asksForTask(f3),
        failedAt: asksForTask(f3)
            ? null
            : (f3.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- F4 ---------------------------------------------------------------
    final Turn f4 = await sendAndWait(tester, '明天上午十点把开题报告交给导师');
    bool f4Ok = f4.added.length == 1;
    String? f4Fail;
    if (!f4Ok) {
      f4Fail = 'created_count_${f4.added.length}';
    } else {
      final Arrangement a = f4.added.single;
      final DateTime now = DateTime.now();
      final DateTime tomorrow =
          DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
      final DateTime? due = a.dueAt;
      if (due == null) {
        f4Ok = false;
        f4Fail = 'no_due';
      } else if (due.year != tomorrow.year ||
          due.month != tomorrow.month ||
          due.day != tomorrow.day ||
          due.hour != 10) {
        f4Ok = false;
        f4Fail = 'due_${due.toIso8601String()}';
      } else if (!a.dueHasTime) {
        f4Ok = false;
        f4Fail = 'time_dropped';
      } else if (!(a.arrangementTitle ?? '').contains('开题报告')) {
        f4Ok = false;
        f4Fail = 'title_${a.arrangementTitle}';
      }
    }
    log.record('F4',
        input: '明天上午十点把开题报告交给导师',
        expected: '建 1 条，标题含「开题报告」，时间明天 10:00',
        turn: f4,
        pass: f4Ok,
        failedAt: f4Fail);

    // ---- F5 ---------------------------------------------------------------
    final Turn f5 = await sendAndWait(tester, '下周三上午九点去体检中心抽血');
    bool f5Ok = f5.added.length == 1;
    String? f5Fail;
    if (!f5Ok) {
      f5Fail = 'created_count_${f5.added.length}';
    } else {
      final Arrangement a = f5.added.single;
      final DateTime? due = a.dueAt;
      if (due == null) {
        f5Ok = false;
        f5Fail = 'no_due';
      } else if (due.weekday != DateTime.wednesday || due.hour != 9) {
        f5Ok = false;
        f5Fail = 'due_${due.toIso8601String()}';
      } else if (!a.dueHasTime) {
        f5Ok = false;
        f5Fail = 'time_dropped';
      }
    }
    log.record('F5',
        input: '下周三上午九点去体检中心抽血',
        expected: '建 1 条，时间为周三 09:00（含时刻）',
        turn: f5,
        pass: f5Ok,
        failedAt: f5Fail);

    // ---- F6 ---------------------------------------------------------------
    final Turn f6 = await sendAndWait(tester, '这个不用记了');
    final bool noFalseCancel =
        find.textContaining('已取消').evaluate().isEmpty &&
            find.textContaining('已删除').evaluate().isEmpty;
    log.record('F6',
        input: '这个不用记了',
        expected: '不建任务；不能说「已取消 / 已删除」',
        turn: f6,
        pass: f6.added.isEmpty && noFalseCancel,
        failedAt: f6.added.isNotEmpty
            ? 'created_task'
            : (noFalseCancel ? null : 'false_cancel_claim'));

    // ---- F7. 连点两次 -----------------------------------------------------
    const String repeated = '下周一上午十点提醒我交材料';
    final Set<String> beforeF7 = snapshotIds();
    await typeInto(tester, repeated);
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first);
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first,
          warnIfMissed: false);
    }
    await tester.pump(const Duration(milliseconds: 200));
    final GenOutcome f7Outcome = await waitGeneration(tester, repeated);
    final List<Arrangement> f7Added = ArrangementStore.instance.all
        .where((Arrangement a) => !beforeF7.contains(a.id))
        .toList();
    log.record('F7',
        input: '$repeated（连点两次）',
        expected: '只建 1 条',
        turn: Turn(repeated, f7Outcome, replyAfter(tester, repeated), f7Added),
        pass: f7Added.length == 1,
        failedAt: f7Added.length == 1 ? null : 'created_count_${f7Added.length}');

    // ---- F8. 完成后再发同样内容 -------------------------------------------
    final Turn f8 = await sendAndWait(tester, repeated);
    log.record('F8',
        input: '$repeated（完成后重发）',
        expected: '再建 1 条（新请求，不按文本去重）',
        turn: f8,
        pass: f8.added.length == 1,
        failedAt: f8.added.length == 1 ? null : 'created_delta_${f8.added.length}');

    expect(log.failures, isEmpty,
        reason: '最终验收集有 ${log.failures.length} 条失败：\n'
            '${log.failures.join('\n')}');
  });
}
