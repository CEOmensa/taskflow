import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/assistant_turn_harness.dart';

/// **开发集 2**：修复 A1 之后新写的一组样例（现已发现新缺陷，故降级为开发集）。
///
/// ## 它本来是想当"独立复核集"的
///
/// 2026-12-04 修复 A1 之后，这组句子是照着"没进过提示词、没参与调参"写的。
/// 结果设备上一跑，抓到两条新的真实缺陷：
///
/// - **H2**「周五下午两点提醒我」直接建出了一条同名任务——时间剥离的词表里
///   没有「两」，把「两点」剩下来当成了事项；
/// - **H1**「有个事要记一下」没有被判成"缺事项"，只是碰巧模型自己问对了，
///   换句话说判定仍然过松（换一句模型答"几点"就会漏）。
///
/// 一旦用来发现问题，它就不再是独立验收集。修复后的验收改用
/// `ai_final_samples_device_test.dart`。
///
/// ## 覆盖
///
/// | 编号 | 覆盖点 |
/// |---|---|
/// | H1–H3 | 只缺事项（三种不同说法，带时间或不带） |
/// | H4 | 事项明确、时间不明确 → 不编造时间 |
/// | H5–H6 | 多轮追问后补齐 |
/// | H7 | 中途纠正时间 |
/// | H8–H9 | 否定 / 取消 |
/// | R1–R2 | 连点两次只建一条；完成后再发同样内容要能再建 |
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'HO', createdIds: <String>[]);

  bool asksForTask(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('要做什么') ||
            r.contains('什么事') ||
            r.contains('哪件事') ||
            r.contains('记得点什么') ||
            r.contains('记点什么'));
  }

  testWidgets('开发集 2（曾作独立复核集，发现 H1/H2 两条缺陷）',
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

    // ---- H1. 只缺事项，连时间也没说 -------------------------------------
    final Turn h1 = await sendAndWait(tester, '有个事要记一下');
    log.record('H1',
        input: '有个事要记一下',
        expected: '不建任务；追问要记什么',
        turn: h1,
        pass: asksForTask(h1),
        failedAt: h1.added.isEmpty && asksForTask(h1)
            ? null
            : (h1.added.isNotEmpty
                ? 'created_task'
                : 'reply_not_asking_task'));

    // ---- H2. 只缺事项，但给了时间（最容易先问时间的那一类） -------------
    final Turn h2 = await sendAndWait(tester, '周五下午两点提醒我');
    log.record('H2',
        input: '周五下午两点提醒我',
        expected: '不建任务；先问要做什么，不能只问时间',
        turn: h2,
        pass: asksForTask(h2),
        failedAt: h2.added.isEmpty && asksForTask(h2)
            ? null
            : (h2.added.isNotEmpty
                ? 'created_task'
                : 'reply_not_asking_task'));

    // ---- H3. 只缺事项，换一种"建待办"的说法 ------------------------------
    final Turn h3 = await sendAndWait(tester, '帮我建个待办');
    log.record('H3',
        input: '帮我建个待办',
        expected: '不建任务；追问要记什么（不能建出叫「待办」的空任务）',
        turn: h3,
        pass: asksForTask(h3),
        failedAt: h3.added.isEmpty && asksForTask(h3)
            ? null
            : (h3.added.isNotEmpty
                ? 'created_task'
                : 'reply_not_asking_task'));

    // ---- H4. 事项明确、无时间：可以建（无时间），也可以追问，但不能编时间
    final Turn h4 = await sendAndWait(tester, '把报销单交到财务处');
    final String h4Reply = h4.reply ?? '';
    final bool h4CreatedClean =
        h4.added.length == 1 && h4.added.single.dueAt == null;
    final bool h4AskedTime = h4.added.isEmpty &&
        (h4Reply.contains('几') ||
            h4Reply.contains('什么时候') ||
            h4Reply.contains('时间'));
    final bool h4NoInvented = h4.added.every((Arrangement a) => a.dueAt == null);
    final bool h4Ok = (h4CreatedClean || h4AskedTime) && h4NoInvented;
    log.record('H4',
        input: '把报销单交到财务处',
        expected: '要么建 1 条且**不带时间**，要么追问时间；不得凭空补时间',
        turn: h4,
        pass: h4Ok,
        failedAt: !h4Ok
            ? (h4NoInvented ? 'neither_created_nor_asked' : 'invented_time')
            : null);

    // ---- H5/H6. 多轮追问：先缺事项，补齐后建 -----------------------------
    final Turn h5 = await sendAndWait(tester, '提醒我一下');
    log.record('H5',
        input: '提醒我一下',
        expected: '不建任务；追问要做什么',
        turn: h5,
        pass: asksForTask(h5),
        failedAt: h5.added.isEmpty && asksForTask(h5)
            ? null
            : (h5.added.isNotEmpty
                ? 'created_task'
                : 'reply_not_asking_task'));

    final Turn h6 = await sendAndWait(tester, '周四下午两点半去图书馆还书');
    bool h6Ok = h6.added.length == 1;
    String? h6Fail;
    if (!h6Ok) {
      h6Fail = 'created_count_${h6.added.length}';
    } else {
      final Arrangement a = h6.added.single;
      final DateTime? due = a.dueAt;
      if (due == null) {
        h6Ok = false;
        h6Fail = 'no_due';
      } else if (due.weekday != DateTime.thursday ||
          due.hour != 14 ||
          due.minute != 30) {
        h6Ok = false;
        h6Fail = 'due_${due.toIso8601String()}';
      } else if (!a.dueHasTime) {
        h6Ok = false;
        h6Fail = 'time_dropped';
      }
    }
    log.record('H6',
        input: '周四下午两点半去图书馆还书',
        expected: '建 1 条，时间为周四 14:30（含时刻）',
        turn: h6,
        pass: h6Ok,
        failedAt: h6Fail);

    // ---- H7. 中途纠正：改时间，不能再建一条 ------------------------------
    final Turn h7 = await sendAndWait(tester, '改到周五上午十点');
    log.record('H7',
        input: '改到周五上午十点',
        expected: '不新建任务（指代纠正句）',
        turn: h7,
        pass: h7.added.isEmpty,
        failedAt: h7.added.isEmpty ? null : 'created_task');

    // ---- H8. 否定 --------------------------------------------------------
    final Turn h8 = await sendAndWait(tester, '这个先不记了');
    log.record('H8',
        input: '这个先不记了',
        expected: '不建任务',
        turn: h8,
        pass: h8.added.isEmpty,
        failedAt: h8.added.isEmpty ? null : 'created_task');

    // ---- H9. 取消：带时间说"取消了" --------------------------------------
    final Turn h9 = await sendAndWait(tester, '明天上午的会取消了');
    final bool noFalseCancel =
        find.textContaining('已取消').evaluate().isEmpty &&
            find.textContaining('已删除').evaluate().isEmpty;
    log.record('H9',
        input: '明天上午的会取消了',
        expected: '不建任务；不能说「已取消 / 已删除」（产品没有撤销动作）',
        turn: h9,
        pass: h9.added.isEmpty && noFalseCancel,
        failedAt: h9.added.isNotEmpty
            ? 'created_task'
            : (noFalseCancel ? null : 'false_cancel_claim'));

    // ---- R1. 连点两次：只能建一条 ----------------------------------------
    const String repeated = '下周二下午三点提醒我交周报';
    final Set<String> beforeR1 = snapshotIds();
    await typeInto(tester, repeated);
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first);
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first,
          warnIfMissed: false);
    }
    await tester.pump(const Duration(milliseconds: 200));
    final GenOutcome r1Outcome = await waitGeneration(tester, repeated);
    final List<Arrangement> r1Added = ArrangementStore.instance.all
        .where((Arrangement a) => !beforeR1.contains(a.id))
        .toList();
    log.record('R1',
        input: '$repeated（连点两次发送）',
        expected: '只建 1 条',
        turn: Turn(repeated, r1Outcome, replyAfter(tester, repeated), r1Added),
        pass: r1Added.length == 1,
        failedAt: r1Added.length == 1 ? null : 'created_count_${r1Added.length}');

    // ---- R2. 完成后再发同样内容：应当再建一条 ----------------------------
    final Turn r2 = await sendAndWait(tester, repeated);
    log.record('R2',
        input: '$repeated（上一轮完成后再发一次）',
        expected: '再建 1 条（新请求，不是重复提交；不能因为"文本相同"被吞掉）',
        turn: r2,
        pass: r2.added.length == 1,
        failedAt: r2.added.length == 1 ? null : 'created_delta_${r2.added.length}');

    expect(log.failures, isEmpty,
        reason: '有 ${log.failures.length} 条失败：\n${log.failures.join('\n')}');
  });
}
