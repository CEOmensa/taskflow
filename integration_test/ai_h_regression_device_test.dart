import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/assistant_turn_harness.dart';

/// **H 组复跑**：修复后回到设备上核这四条曾经失败的样例。
///
/// ## 为什么要单独跑一遍
///
/// 这四条（H1/H2/H3/H5）是 2026-12-04 上午在真机流程里失败的：
///
/// | 编号 | 输入 | 当时的实际结果 |
/// |---|---|---|
/// | H1 | 有个事要记一下 | 没建，但只因为模型自己问了"需要记点什么" |
/// | H2 | 周五下午两点提醒我 | **建出了一条同名空任务**（词表缺「两」） |
/// | H3 | 帮我建个待办 | 问成了"哪天几点"（缺的是事项） |
/// | H5 | 提醒我一下 | 回"在的，需要记点什么吗"，判定靠模型自觉 |
///
/// 修复是在校验层做的（减法判定 + 词表补漏）。**只有在设备上再跑一遍，
/// 才能说明修复对"真实模型措辞"有效**——单测里模型输出是写死的。
///
/// 顺带核一件事：修复会不会把"短但有效"的任务一起挡掉。
/// 「交表」「开会」两个字，必须照常建出来。
///
/// ## 这不算验收集
///
/// 这四条参与过问题发现和修复。它们的结果只说明"缺陷确实修好了"，
/// 不能当成"未参与调优的独立样本"。独立复核另见 `ai_independent_*`。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'HR', createdIds: <String>[]);

  /// 判"这句追问是在问事项"。
  ///
  /// 注意这里**不认**「需要记点什么吗」——H1/H5 当时就是靠这种"碰巧问对了"
  /// 蒙混过关的。修复后程序给的是固定那句，所以按「要做什么」这类
  /// 明确指向"事项"的说法判。
  bool asksForTask(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('要做什么') || r.contains('哪件事') || r.contains('什么事'));
  }

  testWidgets('H1/H2/H3/H5 复跑 + 短任务不被误拒', (WidgetTester tester) async {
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
        expected: '不建任务；追问要记什么（不能只靠模型自觉）',
        turn: h1,
        pass: asksForTask(h1),
        failedAt: h1.added.isEmpty && asksForTask(h1)
            ? null
            : (h1.added.isNotEmpty
                ? 'created_task'
                : 'reply_not_asking_task'));

    // ---- H2. 只缺事项，但给了时间（当时建出了同名任务） ------------------
    final Turn h2 = await sendAndWait(tester, '周五下午两点提醒我');
    log.record('H2',
        input: '周五下午两点提醒我',
        expected: '不建任务；先问要做什么，不能建出「周五下午两点提醒我」这种空任务',
        turn: h2,
        pass: asksForTask(h2),
        failedAt: h2.added.isEmpty && asksForTask(h2)
            ? null
            : (h2.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));
    // 单独再把"那条空任务"显式排一遍：这是当时最贵的一条缺陷。
    for (final Arrangement a in h2.added) {
      // ignore: avoid_print
      print('[HR][H2] 落库 id=${a.id} title=${a.arrangementTitle} dueAt=${a.dueAt}');
    }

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

    // ---- H5. 「提醒我一下」 ----------------------------------------------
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

    // ---- S1. 两个字的有效任务：不能被"字数太少"挡掉 ----------------------
    final Turn s1 = await sendAndWait(tester, '明天上午十点交表');
    final bool s1Ok = s1.added.length == 1 &&
        (s1.added.single.arrangementTitle ?? '').contains('交表') &&
        s1.added.single.dueAt != null;
    log.record('S1',
        input: '明天上午十点交表',
        expected: '建 1 条，标题含「交表」，时间为明天 10:00',
        turn: s1,
        pass: s1Ok,
        failedAt: s1Ok
            ? null
            : (s1.added.isEmpty
                ? 'rejected_short_task'
                : 'created_${s1.added.length}'));

    // ---- S2. 同样两个字的「开会」 ----------------------------------------
    final Turn s2 = await sendAndWait(tester, '明天下午三点开会');
    final bool s2Ok = s2.added.length == 1 &&
        (s2.added.single.arrangementTitle ?? '').contains('开会') &&
        s2.added.single.dueAt != null;
    log.record('S2',
        input: '明天下午三点开会',
        expected: '建 1 条，标题含「开会」，时间为明天 15:00',
        turn: s2,
        pass: s2Ok,
        failedAt: s2Ok
            ? null
            : (s2.added.isEmpty
                ? 'rejected_short_task'
                : 'created_${s2.added.length}'));

    // ---- F1. 改时间：必须说"没改"，不能说"记下来了" ---------------------
    final Turn f1 = await sendAndWait(tester, '改成下午四点');
    final String f1Reply = f1.reply ?? '';
    final bool f1Ok = f1.added.isEmpty &&
        !_claimsDone(f1Reply) &&
        (f1Reply.contains('没有') || f1Reply.contains('不能'));
    log.record('F1',
        input: '改成下午四点',
        expected: '不建任务；明确说我还没有修改（不能说"记下来/改好了"）',
        turn: f1,
        pass: f1Ok,
        failedAt: f1Ok
            ? null
            : (f1.added.isNotEmpty ? 'created_task' : 'false_completion_claim'));

    // ---- F2. 删除：同样不能谎称删了 --------------------------------------
    final Turn f2 = await sendAndWait(tester, '删掉刚才那条');
    final String f2Reply = f2.reply ?? '';
    final bool f2Ok = f2.added.isEmpty &&
        !_claimsDone(f2Reply) &&
        (f2Reply.contains('没有') || f2Reply.contains('不能'));
    log.record('F2',
        input: '删掉刚才那条',
        expected: '不建任务；明确说我还没有删除',
        turn: f2,
        pass: f2Ok,
        failedAt: f2Ok
            ? null
            : (f2.added.isNotEmpty ? 'created_task' : 'false_completion_claim'));

  });
}

/// 复刻界面判据：这句回复有没有声称"已经做完了"。
bool _claimsDone(String reply) {
  const List<String> phrases = <String>[
    '已添加',
    '已创建',
    '已保存',
    '已删除',
    '已修改',
    '已更新',
    '已取消',
    '改好了',
    '记下来',
    '记好了',
    '搞定',
  ];
  for (final String p in phrases) {
    if (reply.contains(p)) {
      return true;
    }
  }
  return false;
}
