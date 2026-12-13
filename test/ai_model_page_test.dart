import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/model_file_picker.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/features/ai_local/domain/local_model_status.dart';
import 'package:taskflow/features/ai_local/presentation/ai_model_page.dart';

/// 「AI 模型管理」页面：状态必须逐级推进，**一次都不能跳级**。
///
/// 这一组用真实的 `LocalModelStore`（临时目录）+ 替身引擎，所以导入是
/// 真的写文件、真的校验 GGUF 头；只有"加载 / 推理"是替身。
///
/// ## 为什么大量用 `runAsync`
///
/// `testWidgets` 跑在假时钟里，而文件 I/O 走真实事件循环。直接在测试体里
/// `await` 一次真实写盘，会把假时钟和真实队列互相等死（表现为 "did not
/// complete"）。凡是真的碰磁盘的步骤，一律包在 `tester.runAsync` 里。
void main() {
  late Directory temp;
  late LocalModelController controller;
  late FakeLocalInferenceEngine engine;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tf_model_page_');
    engine = FakeLocalInferenceEngine();
    controller = LocalModelController(
      store: LocalModelStore(directoryProvider: () async => temp),
      engine: engine,
    );
  });

  tearDown(() async {
    controller.dispose();
    if (await temp.exists()) {
      await temp.delete(recursive: true);
    }
  });

  Future<void> pumpPage(WidgetTester tester, {ModelFilePicker? picker}) async {
    // 冷启动检查要在**真实 Zone** 里跑完：它要读 GGUF 头，是真实文件 I/O。
    // 交给页面的 initState 去做的话，在 testWidgets 的假时钟里永远完不成，
    // 状态就会一直停在"未导入"。
    await tester.runAsync(controller.initializeOnce);
    await tester.pumpWidget(
      MaterialApp(
        home: AiModelPage(
          controller: controller,
          picker: picker ?? FakeModelFilePicker(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// 模拟"用户选好了文件、原生层已写进临时路径"之后的落地过程。
  ///
  /// **必须写到 store 自己的临时路径**（`model.importing.part`）：
  /// `adoptPrepared` 找的是那个文件，随便放一个 picked.gguf 它是不认的。
  Future<void> adoptModel(WidgetTester tester) async {
    await tester.runAsync(() async {
      final String target = await controller.store.preparedTempPath();
      await File(target).writeAsBytes(_gguf());
      await controller.store.adoptPrepared(
        displayName: 'Qwen3.5 0.8B',
        availableBytes: 1 << 30,
      );
    });
  }

  testWidgets('没有模型时：写"未导入"，只有选择文件一个入口', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('未导入'), findsOneWidget);
    expect(find.text('还没有导入文件'), findsOneWidget);
    expect(find.text('选择模型文件（.gguf）'), findsOneWidget);
    // 反面断言：没导入时不给"加载 / 验证"这种看起来已经能用的按钮。
    expect(find.text('加载模型'), findsNothing);
    expect(find.text('验证一次（测试推理）'), findsNothing);
  });

  testWidgets('导入成功后只到"文件已检查"，不能说成可用', (WidgetTester tester) async {
    // 导入走 store 的真实实现（真写文件、真校验 GGUF 头），只是不经按钮触发：
    // 按钮回调里的文件 I/O 在 testWidgets 的假时钟里恢复不了，
    // 那是测试框架的约束，不是页面的问题。页面要验的是"状态怎么显示"。
    await adoptModel(tester);

    await pumpPage(tester);

    expect(controller.status.stage, LocalModelStage.fileOk);
    expect(find.text('文件已检查'), findsOneWidget);
    expect(controller.status.engineLoaded, isFalse);
    expect(find.text('验证一次（测试推理）'), findsNothing);
    // 关键反面断言：这时候不能出现"可用"。
    expect(find.text('已验证可用'), findsNothing);
    expect(find.text('加载模型'), findsOneWidget);
  });

  testWidgets('加载 → 验证：两级状态各走一次，最后才是"已验证可用"', (WidgetTester tester) async {
    await adoptModel(tester);
    await pumpPage(tester);
    await tester.runAsync(controller.loadEngine);
    await tester.pump();

    expect(controller.status.stage, LocalModelStage.engineReady);
    expect(find.text('已加载'), findsOneWidget);
    expect(controller.status.usable, isFalse);
    expect(find.text('验证一次（测试推理）'), findsOneWidget);
    expect(find.text('已验证可用'), findsNothing);

    await tester.runAsync(controller.runSmokeTest);
    await tester.pump();

    expect(controller.status.stage, LocalModelStage.verified);
    expect(controller.status.usable, isTrue);
    expect(find.text('已验证可用'), findsOneWidget);
  });

  testWidgets('加载失败：显示失败原因，状态不越过"已加载"', (WidgetTester tester) async {
    engine = FakeLocalInferenceEngine(loadFailure: '模型架构不支持');
    controller = LocalModelController(
      store: LocalModelStore(directoryProvider: () async => temp),
      engine: engine,
    );
    await adoptModel(tester);
    await pumpPage(tester);
    await tester.runAsync(controller.loadEngine);
    await tester.pump();

    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.usable, isFalse);
    expect(find.textContaining('模型架构不支持'), findsWidgets);
    expect(find.text('已验证可用'), findsNothing);
  });

  testWidgets('模型管理不展示底部检查说明卡片', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('关于这些检查'), findsNothing);
    expect(find.textContaining('本次还没有读过设备剩余空间'), findsNothing);
  });

  // ---------------------------------------------------------------------------
  // 复制期间的界面（用假选择器直接触发"复制开始"，不碰真实文件）
  // ---------------------------------------------------------------------------

  testWidgets('复制期间：显示正在复制、给出进度和可用的取消按钮', (WidgetTester tester) async {
    final FakeModelFilePicker picker = FakeModelFilePicker();
    await pumpPage(tester, picker: picker);

    picker.emitCopyStartedForTest(533 * 1024 * 1024);
    picker.emitCopyProgressForTest(120 * 1024 * 1024, 533 * 1024 * 1024);
    await tester.pump();

    expect(find.text('正在复制模型文件…'), findsOneWidget);
    // 进度要写具体量，不能只给一个空转的进度条
    expect(find.textContaining('已复制 120.0 MB'), findsOneWidget);
    expect(find.textContaining('533.0 MB'), findsOneWidget);
    expect(find.text('取消导入'), findsOneWidget);
  });

  testWidgets('复制期间不给第二次入口：选择/更换按钮都禁用', (WidgetTester tester) async {
    final FakeModelFilePicker picker = FakeModelFilePicker();
    await pumpPage(tester, picker: picker);

    picker.emitCopyStartedForTest(64 * 1024 * 1024);
    await tester.pump();

    // 没有模型时是 FilledButton"选择模型文件"，有模型时是次级"更换模型文件"。
    // 两种都查：只要按钮存在，就必须是禁用态。
    for (final String label in <String>['选择模型文件（.gguf）', '更换模型文件']) {
      final Finder button =
          find.widgetWithText(FilledButton, label).evaluate().isNotEmpty
          ? find.widgetWithText(FilledButton, label)
          : find.widgetWithText(TextButton, label);
      if (button.evaluate().isEmpty) {
        continue;
      }
      final Widget w = tester.widget(button.first);
      final VoidCallback? onPressed = w is FilledButton
          ? w.onPressed
          : (w as TextButton).onPressed;
      expect(onPressed, isNull, reason: '「$label」在复制期间必须禁用');
    }
  });

  testWidgets('点取消被受理：按钮变成"正在取消…"且不可再点', (WidgetTester tester) async {
    final FakeModelFilePicker picker = FakeModelFilePicker();
    await pumpPage(tester, picker: picker);

    picker.emitCopyStartedForTest(64 * 1024 * 1024);
    await tester.pump();

    await tester.tap(find.text('取消导入'));
    await tester.pump();

    expect(picker.cancelCount, 1);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.text('取消导入'), findsNothing);
    expect(find.textContaining('已请求取消'), findsOneWidget);

    // 再点一次没有反应（按钮已经是禁用态）
    await tester.tap(find.text('正在取消…'), warnIfMissed: false);
    await tester.pump();
    expect(picker.cancelCount, 1, reason: '重复点取消不该重复请求');
  });

  testWidgets('取消晚了一步（已经拷完）：如实说"已经复制完了"，不谎称取消', (WidgetTester tester) async {
    final FakeModelFilePicker picker = FakeModelFilePicker()
      ..cancelReturnsFalse = true;
    await pumpPage(tester, picker: picker);

    picker.emitCopyStartedForTest(64 * 1024 * 1024);
    await tester.pump();

    await tester.tap(find.text('取消导入'));
    await tester.pump();

    expect(find.textContaining('已经复制完了'), findsOneWidget);
    // 没说"已取消"
    expect(find.textContaining('已取消'), findsNothing);
    // 按钮回到可用态，用户还能再点（虽然大概率也来不及）
    expect(find.text('取消导入'), findsOneWidget);
  });

  testWidgets('复制期间「卸载」也要禁用：这一排不能只灰一半', (WidgetTester tester) async {
    final FakeModelFilePicker picker = FakeModelFilePicker();
    await adoptModel(tester);
    await pumpPage(tester, picker: picker);
    await tester.runAsync(controller.loadEngine);
    await tester.pump();

    // 前置：模型在内存里，卸载按钮确实存在
    expect(find.text('卸载（释放内存）'), findsOneWidget);

    picker.emitCopyStartedForTest(64 * 1024 * 1024);
    await tester.pump();
    expect(find.text('正在复制模型文件…'), findsOneWidget);

    // 设备上实测到过：复制途中它还是蓝色可点的，和旁边三个灰按钮并列，
    // 看起来像"这个操作不受导入影响"。
    final TextButton unload = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '卸载（释放内存）'),
    );
    expect(unload.onPressed, isNull, reason: '复制期间卸载必须禁用');
  });

  testWidgets('加载成功后：提示不再停在"已卸载"', (WidgetTester tester) async {
    await adoptModel(tester);
    await pumpPage(tester);
    await tester.runAsync(controller.loadEngine);
    await tester.pump();

    // 卸载内部要重新核对文件（真实 F I/O），只能放进 runAsync 里跑，
    // 否则那句"已卸载"永远不会出现，后半段就没有对照对象了。
    await tester.runAsync(() async {
      await tester.tap(find.text('卸载（释放内存）'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.textContaining('已卸载'), findsOneWidget);

    // 再加载：一次做完「加载 + 验证」，徽标直接到"已验证可用"；
    // 那句"已卸载"必须同时被换掉，否则同一屏的两句话互相打脸。
    await tester.runAsync(() async {
      await tester.tap(find.text('加载模型'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(find.text('已验证可用'), findsOneWidget);
    expect(find.textContaining('测试推理通过'), findsOneWidget);
    expect(find.textContaining('已卸载'), findsNothing);
  });
}

/// 最小可解析 GGUF：魔数 + 版本 3 + 3 条元数据。
Uint8List _gguf() {
  final BytesBuilder body = BytesBuilder();

  void u8(int v) => body.addByte(v);
  void u32(int v) => body.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void u64(int v) => body.add(
    (ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List(),
  );
  void str(String s) {
    final List<int> bytes = s.codeUnits;
    u64(bytes.length);
    body.add(bytes);
  }

  u8(0x47);
  u8(0x47);
  u8(0x55);
  u8(0x46);
  u32(3);
  u64(0);
  u64(3);
  str('general.architecture');
  u32(8);
  str('qwen35');
  str('general.name');
  u32(8);
  str('Qwen3.5 0.8B');
  str('qwen35.context_length');
  u32(4);
  u32(4096);

  return body.toBytes();
}
