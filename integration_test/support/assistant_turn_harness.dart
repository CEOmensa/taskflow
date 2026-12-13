import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 设备测试共用的"发一句话 → 等生成 → 读结果"骨架。
///
/// ## 为什么抽出来
///
/// 这套逻辑原来在每个集成测试文件里各写一份。2026-12-04 发现 `replyAfter`
/// 会把"卡片标题恰好等于原话"的情况抓成按钮文案（A2 的回复被记成了「查看」），
/// 而它有两份拷贝——同一个坑要改两遍，漏改一次就多一份错证据。
///
/// ## 三条纪律，写在这里一次
///
/// 1. **必须观察到"开始"再等"结束"**。点发送之后、第一帧之前，停止键还没
///    出现、发送键还在，"已结束"的条件会立刻成立 → 在模型还没出结果时判
///    "新增 0 条"，假通过/假失败都会出现。观察不到开始就是 [GenOutcome.neverStarted]，
///    **没有结论**，不能算通过。
/// 2. **判据看库，不看界面**。消息列表是 `ListView.builder`，滚出屏幕会被回收，
///    数卡片会数错。
/// 3. **单条失败不中断**。一条样例的失败不该让后面几条没跑——那会把"没跑"
///    伪装成"没问题"。

/// 一次生成的三态结果。
enum GenOutcome {
  /// 正常观察到开始并等到结束。
  finished,

  /// 一直没观察到"开始"。这一条**没有有效结论**。
  neverStarted,

  /// 观察到开始，但等到超时还没结束。
  timedOut,

  /// 这句话根本没出现在对话里，等于没发出去。
  sendFailed,
}

/// 一句话的完整往返记录。
class Turn {
  const Turn(this.input, this.outcome, this.reply, this.added);

  final String input;
  final GenOutcome outcome;
  final String? reply;
  final List<Arrangement> added;
}

/// 当前清单里的安排 id 集合。
Set<String> snapshotIds() =>
    ArrangementStore.instance.all.map((Arrangement a) => a.id).toSet();

/// 用真实时间轮询，直到条件成立或超时。真实推理是秒级的，假时钟没用。
Future<bool> pumpUntil(
  WidgetTester tester,
  bool Function() done,
  Duration limit,
) async {
  final DateTime deadline = DateTime.now().add(limit);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (done()) {
      return true;
    }
  }
  return false;
}

bool _stopVisible() => find.byIcon(Icons.stop_rounded).evaluate().isNotEmpty;

/// 用户气泡后面紧跟的那个文本，就是这一轮的助手回复。
///
/// 两个坑：
/// - 成功卡片的**标题**常常就是这句原话（模型把整句抄成标题时），取"最后一个
///   等于原话的文本"会落在卡片上，把回复抓成按钮「查看」；
/// - 取"第一个"在重复发送同一句话时会抓到上一轮。
///
/// 所以从后往前找，跳过后面紧跟卡片按钮的那种命中。
String? replyAfter(WidgetTester tester, String userText) {
  final List<String> texts = tester
      .widgetList<Text>(find.byType(Text))
      .map((Text t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .toList(growable: false);
  const Set<String> cardActions = <String>{'查看', '打开', '确认加入'};
  for (int at = texts.length - 1; at >= 0; at--) {
    if (texts[at] != userText) {
      continue;
    }
    for (int i = at + 1; i < texts.length; i++) {
      final String line = texts[i].trim();
      if (line.isEmpty) {
        continue;
      }
      if (cardActions.contains(line)) {
        break; // 这是卡片标题，不是用户气泡 → 往前找
      }
      return line;
    }
  }
  return null;
}

/// 等到这一轮生成结束。返回的 [GenOutcome] 不是"成功/失败"，而是"有没有结论"。
Future<GenOutcome> waitGeneration(
  WidgetTester tester,
  String userText, {
  Duration startLimit = const Duration(seconds: 120),
  Duration finishLimit = const Duration(minutes: 12),
}) async {
  final bool started = await pumpUntil(
    tester,
    () {
      if (_stopVisible()) {
        return true;
      }
      final String? reply = replyAfter(tester, userText);
      return reply != null && reply != '正在思考…';
    },
    startLimit,
  );
  debugPrint('[GEN] 生成开始=$started（$userText）');
  if (!started) {
    return GenOutcome.neverStarted;
  }
  final bool finished = await pumpUntil(
    tester,
    () {
      if (_stopVisible()) {
        return false;
      }
      final String? reply = replyAfter(tester, userText);
      return reply != null && reply != '正在思考…';
    },
    finishLimit,
  );
  if (!finished) {
    return GenOutcome.timedOut;
  }
  // 收尾几帧：让写库后的卡片、列表刷新落定。
  await tester.pump(const Duration(milliseconds: 600));
  return GenOutcome.finished;
}

/// 往真正的输入框里打一句话，并确认字确实进去了。
Future<void> typeInto(WidgetTester tester, String text) async {
  final Finder field = find.byType(TextField).first;
  await tester.tap(field);
  await tester.pump(const Duration(milliseconds: 250));
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 250));
  final String got = tester.widget<TextField>(field).controller?.text ?? '';
  expect(got, text, reason: '字没进输入框（实际「$got」）');
}

/// 发一句话并等它跑完，返回实际回复与测试库新增。
Future<Turn> sendAndWait(WidgetTester tester, String text) async {
  final Set<String> before = snapshotIds();
  await typeInto(tester, text);
  await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first);
  await tester.pump(const Duration(milliseconds: 300));
  final bool appeared = await pumpUntil(
    tester,
    () => find.text(text).evaluate().isNotEmpty,
    const Duration(seconds: 20),
  );
  if (!appeared) {
    return Turn(text, GenOutcome.sendFailed, null, const <Arrangement>[]);
  }
  final GenOutcome outcome = await waitGeneration(tester, text);
  final String? reply = replyAfter(tester, text);
  final List<Arrangement> added = ArrangementStore.instance.all
      .where((Arrangement a) => !before.contains(a.id))
      .toList();
  return Turn(text, outcome, reply, added);
}

/// 打开 AI 助手页（先等底部导航起来）。
Future<void> openAssistant(WidgetTester tester) async {
  final bool booted = await pumpUntil(
    tester,
    () => find.byIcon(Icons.auto_awesome_outlined).evaluate().isNotEmpty,
    const Duration(seconds: 40),
  );
  expect(booted, isTrue, reason: '应用没有起到底部导航');
  await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
  await tester.pump(const Duration(milliseconds: 500));
}

/// 把当前界面上的文字全打出来，排错用。
void dumpUi(WidgetTester tester, String tag) {
  for (final Text t in tester.widgetList<Text>(find.byType(Text))) {
    final String line = t.data ?? t.textSpan?.toPlainText() ?? '';
    if (line.trim().isNotEmpty) {
      debugPrint('[$tag][UI] $line');
    }
  }
}

/// 逐条记账 + 最后汇总断言。
///
/// 失败不抛异常（否则后面的样例不跑），汇总时才一次性列出来。
class SampleLog {
  SampleLog({required this.tag, required this.createdIds});

  /// 日志前缀，例如 `UN` / `HO` / `FI`。
  final String tag;

  /// 本用例建出来的安排 id，tearDown 时按 id 清理。
  final List<String> createdIds;

  final List<String> results = <String>[];
  final List<String> failures = <String>[];
  final List<String> invalid = <String>[];

  void record(
    String id, {
    required String input,
    required String expected,
    required Turn turn,
    required bool pass,
    String? failedAt,
    bool contextOnly = false,
  }) {
    for (final Arrangement a in turn.added) {
      if (!createdIds.contains(a.id)) {
        createdIds.add(a.id);
      }
    }
    final String line = '[$id] pass=$pass outcome=${turn.outcome.name} '
        'input=「$input」 expected=$expected '
        'reply=「${turn.reply ?? '<无回复>'}」 added=${turn.added.length}'
        '${failedAt == null ? '' : ' failedAt=$failedAt'}'
        '${contextOnly ? ' (上下文，不判定)' : ''}';
    results.add(line);
    debugPrint('[$tag][$id] $line');
    for (final Arrangement a in turn.added) {
      debugPrint('[$tag][$id] 落库 id=${a.id} title=${a.arrangementTitle} '
          'dueAt=${a.dueAt} hasTime=${a.dueHasTime}');
    }
    if (contextOnly) {
      return;
    }
    if (turn.outcome != GenOutcome.finished) {
      invalid.add('$id：${turn.outcome.name}');
      return;
    }
    if (!pass) {
      failures.add(line);
    }
  }

  /// 打印汇总。调用方随后自己 `expect(failures, isEmpty)`。
  void summarize() {
    final int valid = results.length - invalid.length;
    debugPrint('[$tag] ===== 汇总：共 ${results.length} 条 / 有效 $valid 条 / '
        '通过 ${valid - failures.length} 条 / 失败 ${failures.length} 条 / '
        '无结论 ${invalid.length} 条');
    for (final String line in results) {
      debugPrint('[$tag][ALL] $line');
    }
    for (final String line in invalid) {
      debugPrint('[$tag][INVALID] $line');
    }
    for (final String line in failures) {
      debugPrint('[$tag][FAIL] $line');
    }
  }

  /// 清理本用例建出来的安排（按 id，只删自己建的）。
  Future<void> cleanup() async {
    for (final String id in createdIds) {
      if (ArrangementStore.instance.byId(id) == null) {
        continue;
      }
      await ArrangementStore.instance.recycleArrangementSnapshot(id);
      await ArrangementStore.instance.purgeRecycledArrangement(id);
    }
    debugPrint('[$tag] 清理 ${createdIds.length} 条测试安排');
  }
}
