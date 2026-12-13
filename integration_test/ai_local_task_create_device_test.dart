import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// **设备级**验收：真实本地模型 → 中文请求 → 校验层 → 真的写进加密库。
///
/// ## 为什么必须在设备上跑
///
/// 校验层和写入层都能用假引擎喂输入，但那段输入是我写的、也是我期望的。
/// 设备上要回答的是另一个问题：**这个 0.8B 模型在真实权重 + 真实 JNI +
/// 真实 GBNF 约束下，到底会不会按契约返回 JSON**；返回的 `task_text`
/// 能不能在用户原话里找到；`time_text` 能不能被 DueParser 解析。
/// 任何一件不成立，界面上就不会出现「已添加到清单」。
///
/// ## 输入方式
///
/// 用 `tester.enterText` 往**真实的 AI 助手页**输入中文，不走
/// `adb shell input text`（那条路对非 ASCII 直接 NPE）。这是测试代码，
/// 不进发布包，也没有给产品加任何"能改数据"的调试入口。
///
/// ## 数据隔离
///
/// 用的是应用真实的加密库（只有这条路能证明"真的落库了"），但：
/// - 每一条用例开始前记录 id 快照，结束后按差集清理，只删自己建的那几条；
/// - 不读、不写任何通知/微信相关数据。
///
/// 前置条件：设备上已通过「AI 模型管理」导入过模型。没有就**失败**而不是跳过
/// ——跳过会让人误以为跑过了。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const String clearSentence = '明天下午三点提醒我交实验报告';
  const String vagueSentence = '帮我加个任务';
  const String stopSentence = '明天下午三点提醒我开组会';

  /// 本次测试创建出来的安排，结束时统一清理。
  final List<String> createdIds = <String>[];

  Set<String> snapshotIds() =>
      ArrangementStore.instance.all.map((Arrangement a) => a.id).toSet();

  /// 一直泵到条件成立或超时。真实推理是秒级的，假时钟没用。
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

  void dumpUi(WidgetTester tester, String tag) {
    for (final Text text in tester.widgetList<Text>(find.byType(Text))) {
      final String line = text.data ?? text.textSpan?.toPlainText() ?? '';
      if (line.trim().isNotEmpty) {
        debugPrint('[$tag][UI] $line');
      }
    }
  }

  /// 确保当前停在助手页的输入框上。
  ///
  /// 从成功卡片的「查看」进详情、再 pop 回来时，落点不一定是助手页
  /// （详情可能是挂在根导航上的，退回来会落到列表页）。这里按"发送键在不在"
  /// 判断，不在就点底部的助手标签回去，而不是假设 pop 的落点。
  Future<void> ensureComposer(WidgetTester tester) async {
    if (find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty) {
      return;
    }
    if (find.byIcon(Icons.auto_awesome_outlined).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.auto_awesome_outlined).first);
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  /// 往真正的输入框里打一句话，并确认字确实进去了。
  ///
  /// `enterText` 在真机上依赖输入连接：从别的页面退回来时输入框没有焦点，
  /// 直接灌文本有可能落空（界面照样是占位提示），而"发送键不可用时点下去
  /// 是静默的"，于是后面的断言会假通过。先点一下聚焦，再比一次控制器里的字。
  Future<void> typeInto(WidgetTester tester, String text) async {
    await ensureComposer(tester);
    final Finder field = find.byType(TextField).first;
    await tester.tap(field);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 300));
    final String got = tester.widget<TextField>(field).controller?.text ?? '';
    if (got != text) {
      dumpUi(tester, 'type-mismatch');
    }
    expect(got, text, reason: '字没有进到输入框（实际是「$got」）');
  }

  Future<void> sendText(WidgetTester tester, String text) async {
    await typeInto(tester, text);
    final Finder send = find.byIcon(Icons.arrow_upward_rounded);
    await tester.tap(send.first);
    await tester.pump(const Duration(milliseconds: 300));
    // 发送键在"有字 + 不在生成中"时才可用，不可用时点下去是**静的**：
    // 不验证一下，后面的"没有多建任务"就会因为"根本没发出去"而假通过。
    final bool appeared = await pumpUntil(
      tester,
      () => find.text(text).evaluate().isNotEmpty,
      const Duration(seconds: 20),
    );
    if (!appeared) {
      dumpUi(tester, 'send-fail');
    }
    expect(appeared, isTrue, reason: '这句话没有出现在对话里，等于没发出去：$text');
  }

  testWidgets('真实模型：明确创建 / 连点两次 / 信息不明 / 中途停止',
      (WidgetTester tester) async {
    addTearDown(() async {
      // 无论用例成败都清理：只删本轮记录下来的 id。
      for (final String id in createdIds) {
        if (ArrangementStore.instance.byId(id) == null) {
          continue;
        }
        await ArrangementStore.instance.recycleArrangementSnapshot(id);
        await ArrangementStore.instance.purgeRecycledArrangement(id);
      }
      debugPrint('[IT] 清理 ${createdIds.length} 条测试安排');
    });

    // ---- 0. 模型必须真的可用（不是"文件检查通过"）------------------------
    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();
    expect(controller.status.filePresent, isTrue,
        reason: '设备上没有模型文件，请先在「AI 模型管理」里导入');

    if (!controller.status.engineLoaded) {
      await controller.loadEngine();
    }
    expect(controller.status.engineLoaded, isTrue,
        reason: '引擎加载失败：${controller.status.failure}');

    if (!controller.status.inferenceVerified) {
      await controller.runSmokeTest();
    }
    expect(controller.status.usable, isTrue, reason: '测试推理没通过，模型不算可用');
    debugPrint('[IT] 模型状态=${controller.status.stage.name} '
        '加载=${controller.status.loadMillis}ms '
        '上下文=${controller.status.contextLength}');

    // ---- 1. 真实启动流程（开加密库、灌数据），进 AI 助手 ------------------
    await AppBootstrap.boot();
    final bool booted = await pumpUntil(
      tester,
      () => find.byIcon(Icons.auto_awesome_outlined).evaluate().isNotEmpty,
      const Duration(seconds: 40),
    );
    expect(booted, isTrue, reason: '应用没有起到底部导航');

    await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(TextField), findsWidgets, reason: 'AI 助手页没打开');

    final NavigatorState nav =
        tester.state<NavigatorState>(find.byType(Navigator).first);

    // ---- 2. 明确创建：模型 → 校验 → 写库 → 卡片有查看入口 ----------------
    final Set<String> beforeCreate = snapshotIds();
    await sendText(tester, clearSentence);

    final bool sawCreated = await pumpUntil(
      tester,
      () => find.textContaining('已添加到清单').evaluate().isNotEmpty,
      const Duration(minutes: 12),
    );
    if (!sawCreated) {
      dumpUi(tester, 'create');
    }
    expect(sawCreated, isTrue,
        reason: '没有出现「已添加到清单」：模型没按契约返回，或校验把它拦了');

    final List<Arrangement> added = ArrangementStore.instance.all
        .where((Arrangement a) => !beforeCreate.contains(a.id))
        .toList();
    for (final Arrangement a in added) {
      createdIds.add(a.id);
    }
    expect(added.length, 1, reason: '应当只多出一条，实际 ${added.length} 条');

    final Arrangement task = added.single;
    final String title = task.arrangementTitle ?? '';
    debugPrint('[IT] 落库：title=$title dueAt=${task.dueAt} '
        'hasTime=${task.dueHasTime} type=${task.arrangementType?.name}');

    expect(task.arrangementType, ArrangementType.task,
        reason: 'AI 建出来的应当是任务，实际是 ${task.arrangementType}');
    expect(title.contains('实验报告'), isTrue,
        reason: '标题应当来自用户原话，实际是「$title」');
    expect(task.dueHasTime, isTrue, reason: '原话给了具体时刻，不能退化成全天');

    final DateTime now = DateTime.now();
    final DateTime tomorrow =
        DateTime(now.year, now.month, now.day).add(const Duration(days: 1));
    final DateTime due = task.dueAt!;
    expect(<int>[due.year, due.month, due.day],
        <int>[tomorrow.year, tomorrow.month, tomorrow.day]);
    expect(<int>[due.hour, due.minute], <int>[15, 0],
        reason: '"下午三点"应当落成 15:00');

    // 查看入口 → 详情页
    expect(find.text('查看'), findsWidgets, reason: '创建成功后必须给一个查看入口');
    final Finder viewButton = find.text('查看').last;
    // 成功卡片在消息列表底部，可能只露出一半：先滚到可见再点，
    // 否则 tap 会命中被裁剪的位置（命中测试直接落空）。
    await tester.ensureVisible(viewButton);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(viewButton);
    await tester.pump(const Duration(milliseconds: 700));
    final bool detailOpened =
        find.byType(BackButton).evaluate().isNotEmpty ||
            find.byIcon(Icons.arrow_back).evaluate().isNotEmpty;
    if (!detailOpened) {
      dumpUi(tester, 'detail');
    }
    expect(detailOpened, isTrue, reason: '点「查看」没有进到详情页');
    expect(find.textContaining(title).evaluate().isNotEmpty, isTrue,
        reason: '详情页没有显示这条任务的标题');
    nav.pop();
    await tester.pump(const Duration(milliseconds: 600));

    // ---- 3. 连点两次发送：只能建一条 ---------------------------------------
    final Set<String> beforeDouble = snapshotIds();
    await typeInto(tester, clearSentence);
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first);
    // 第二下在生成开始之后再点：这一次必须被 _thinking/_generating 挡住。
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded).first,
          warnIfMissed: false);
    }
    await tester.pump(const Duration(milliseconds: 200));

    // 这一发到底有没有被受理：看"正在思考/停止键"有没有出来。
    // 不用"数同一句话出现了几次"——消息列表是懒构建的，上面那条已经被回收了，
    // 计数会一直停在 1，看起来像没发出去。
    final bool doubleSent = await pumpUntil(
      tester,
      () => find.byIcon(Icons.stop_rounded).evaluate().isNotEmpty ||
          find.textContaining('正在思考').evaluate().isNotEmpty,
      const Duration(seconds: 60),
    );
    if (!doubleSent) {
      dumpUi(tester, 'double-send-fail');
    }
    expect(doubleSent, isTrue, reason: '这一发没有被受理（既没转圈也没停止键）');

    final bool doubleDone = await pumpUntil(
      tester,
      () => find.textContaining('已添加到清单').evaluate().length >= 2 ||
          find.textContaining('还在生成').evaluate().isNotEmpty,
      const Duration(minutes: 12),
    );
    // 等到这一轮真正结束（停止键消失）再数条数。
    await pumpUntil(
      tester,
      () => find.byIcon(Icons.stop_rounded).evaluate().isEmpty &&
          find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty,
      const Duration(minutes: 12),
    );
    debugPrint('[IT] 连点两次：出现完成文案=$doubleDone');
    final int doubleAdded =
        snapshotIds().difference(beforeDouble).length;
    for (final String id in snapshotIds().difference(beforeDouble)) {
      createdIds.add(id);
    }
    expect(doubleAdded, lessThanOrEqualTo(1),
        reason: '连点两次建出了 $doubleAdded 条，重复提交没被挡住');

    // ---- 4. 信息不明：不能编造，也不能落库 ---------------------------------
    final Set<String> beforeVague = snapshotIds();
    await sendText(tester, vagueSentence);
    await pumpUntil(
      tester,
      () => find.byIcon(Icons.stop_rounded).evaluate().isEmpty &&
          find.byIcon(Icons.arrow_upward_rounded).evaluate().isNotEmpty,
      const Duration(minutes: 12),
    );
    dumpUi(tester, 'vague');

    final int vagueAdded = snapshotIds().difference(beforeVague).length;
    for (final String id in snapshotIds().difference(beforeVague)) {
      createdIds.add(id);
    }
    expect(vagueAdded, 0,
        reason: '「$vagueSentence」没有说清做什么，不该建出 $vagueAdded 条');
    debugPrint('[IT] 信息不明：新增 $vagueAdded 条');

    // ---- 5. 生成中停止：不能误报成功 ---------------------------------------
    final Set<String> beforeStop = snapshotIds();
    await sendText(tester, stopSentence);

    final bool sawStop = await pumpUntil(
      tester,
      () => find.byIcon(Icons.stop_rounded).evaluate().isNotEmpty,
      const Duration(seconds: 60),
    );
    if (!sawStop) {
      dumpUi(tester, 'no-stop');
    }
    expect(sawStop, isTrue, reason: '生成中没有出现停止键（这一轮没有可中断的生成）');
    await tester.tap(find.byIcon(Icons.stop_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    // 等停止真正落地
    await pumpUntil(
      tester,
      () => find.byIcon(Icons.stop_rounded).evaluate().isEmpty,
      const Duration(seconds: 60),
    );
    await tester.pump(const Duration(milliseconds: 500));
    dumpUi(tester, 'stop');

    final int stopAdded = snapshotIds().difference(beforeStop).length;
    for (final String id in snapshotIds().difference(beforeStop)) {
      createdIds.add(id);
    }
    expect(stopAdded, 0, reason: '停止生成后仍然建出了 $stopAdded 条');
    // 不用"数屏幕上出现几次成功文案"来判断：消息列表是懒构建的，
    // 早先的卡片滚出屏幕就会被回收，计数会自己变小。改成查数据本身。
    final Iterable<Arrangement> stoppedOnes = ArrangementStore.instance.all
        .where((Arrangement a) => (a.arrangementTitle ?? '').contains('组会'));
    expect(stoppedOnes, isEmpty,
        reason: '停止后清单里出现了「开组会」：${stoppedOnes.map((Arrangement a) => a.arrangementTitle)}');
    debugPrint('[IT] 停止生成：新增 $stopAdded 条');
  });
}
