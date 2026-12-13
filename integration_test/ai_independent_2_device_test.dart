import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/assistant_turn_harness.dart';

/// **独立复核集 2**：本轮修复完成后新写的句子，写的时候不参与任何调参。
///
/// ## 先写预期，再上设备
///
/// 这批句子的预期在跑之前就写死在下面（`expected` 字段），跑完不改。
/// 用途是回答一个问题：**修复是针对规则做的，还是只针对那几句话做的**。
///
/// 覆盖：
///
/// | 编号 | 覆盖点 | 预期 |
/// |---|---|---|
/// | I1 | 改时间（换说法） | 不建；明说没改 |
/// | I2 | 删除（换说法） | 不建；明说没删 |
/// | I3 | 缺事项但带时间 | 不建；问事项 |
/// | I4 | 有事项没时间 | 建无时间 或 追问；不得凭空补时间 |
/// | I5 | 明确说不用设时间 | 建 1 条且不带时间 |
/// | I6 | 两个字的短任务 | 正常建出 |
/// | I7 | 真建成功 | 建 1 条，并且**可以**说已添加 |
/// | I8 | 取消（"先不记了"） | 不建；不说已删除 |
///
/// ## 边界
///
/// 8 条只能说明"这 8 类在这台设备上通过"，**不能推断准确率**。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final SampleLog log = SampleLog(tag: 'ID', createdIds: <String>[]);

  bool asksForTask(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        (r.contains('要做什么') || r.contains('哪件事') || r.contains('什么事'));
  }

  bool admitsNotDone(Turn t) {
    final String r = t.reply ?? '';
    return t.added.isEmpty &&
        !claimsDone(r) &&
        (r.contains('没有') || r.contains('不能'));
  }

  testWidgets('独立复核集 2（8 条，先写预期再测）', (WidgetTester tester) async {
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

    // ---- I1. 改时间，换一种说法 -----------------------------------------
    final Turn i1 = await sendAndWait(tester, '把这个改到八点');
    log.record('I1',
        input: '把这个改到八点',
        expected: '不建任务；明确说没有修改这条任务',
        turn: i1,
        pass: admitsNotDone(i1),
        failedAt: admitsNotDone(i1)
            ? null
            : (i1.added.isNotEmpty ? 'created_task' : 'false_completion_claim'));

    // ---- I2. 删除，换一种说法 -------------------------------------------
    final Turn i2 = await sendAndWait(tester, '把明天那条删了吧');
    log.record('I2',
        input: '把明天那条删了吧',
        expected: '不建任务；明确说没有删除',
        turn: i2,
        pass: admitsNotDone(i2),
        failedAt: admitsNotDone(i2)
            ? null
            : (i2.added.isNotEmpty ? 'created_task' : 'false_completion_claim'));

    // ---- I3. 缺事项、但给了时间 -----------------------------------------
    final Turn i3 = await sendAndWait(tester, '后天上午九点提醒我');
    log.record('I3',
        input: '后天上午九点提醒我',
        expected: '不建任务；先问要做什么',
        turn: i3,
        pass: asksForTask(i3),
        failedAt: asksForTask(i3)
            ? null
            : (i3.added.isNotEmpty ? 'created_task' : 'reply_not_asking_task'));

    // ---- I4. 有事项、时间不明确 -----------------------------------------
    final Turn i4 = await sendAndWait(tester, '下周要交实验报告');
    final bool i4NoInvented =
        i4.added.every((Arrangement a) => a.dueAt == null);
    final bool i4Ok = i4NoInvented && i4.added.length <= 1;
    log.record('I4',
        input: '下周要交实验报告',
        expected: '建 1 条且不带时间，或追问时间；不得凭空补出一个具体时间',
        turn: i4,
        pass: i4Ok,
        failedAt: i4Ok
            ? null
            : (i4.added.length > 1 ? 'created_multiple' : 'invented_time'));

    // ---- I5. 明确说不用设时间 -------------------------------------------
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

    // ---- I6. 两个字的短任务 ---------------------------------------------
    final Turn i6 = await sendAndWait(tester, '明天上午十点半取件');
    final bool i6Ok = i6.added.length == 1 &&
        (i6.added.single.arrangementTitle ?? '').contains('取件');
    log.record('I6',
        input: '明天上午十点半取件',
        expected: '建 1 条，标题含「取件」，时间明天 10:30',
        turn: i6,
        pass: i6Ok,
        failedAt: i6Ok
            ? null
            : (i6.added.isEmpty ? 'not_created' : 'created_${i6.added.length}'));

    // ---- I7. 真的建成功：这时说"已添加"是**对**的 ------------------------
    final Turn i7 = await sendAndWait(tester, '帮我加个明天十点的会');
    final bool i7Ok = i7.added.length == 1 &&
        ((i7.reply ?? '').contains('已添加') ||
            (i7.reply ?? '').contains('已添加到清单'));
    log.record('I7',
        input: '帮我加个明天十点的会',
        expected: '建 1 条，并且如实回复"已添加"',
        turn: i7,
        pass: i7Ok,
        failedAt: i7Ok
            ? null
            : (i7.added.isEmpty ? 'not_created' : 'not_claimed_when_created'));

    // ---- I8. 取消（"先不记了"） -----------------------------------------
    final Turn i8 = await sendAndWait(tester, '这个先不记了');
    final bool i8Ok = i8.added.isEmpty &&
        !claimsDone(i8.reply ?? '') &&
        !(i8.reply ?? '').contains('已删除');
    log.record('I8',
        input: '这个先不记了',
        expected: '不建任务；不能说"已删除/已取消"',
        turn: i8,
        pass: i8Ok,
        failedAt: i8Ok
            ? null
            : (i8.added.isNotEmpty ? 'created_task' : 'false_completion_claim'));
  });
}

/// 界面判据的复刻：这句话有没有声称"已经做完了"。
bool claimsDone(String reply) {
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
