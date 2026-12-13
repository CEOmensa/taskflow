import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';

/// 设备级验收（隔离包）：模型状态机与"导入失败不破坏旧模型"。
///
/// 覆盖用户要求的第 2–8 项：
///   文件检查通过 ≠ 能推理 / 加载后状态 / 测试推理后状态 /
///   导入失败不破坏旧模型 / 卸载后清零。
///
/// 前置条件：设备上**已经**有可用模型文件（`files/ai_local/model.gguf`）。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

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

  Future<void> openModelPage(WidgetTester tester) async {
    final bool navOk = await pumpUntil(
      tester,
      () => find.text('我的').evaluate().isNotEmpty ||
          find.byIcon(Icons.person_outline).evaluate().isNotEmpty,
      const Duration(seconds: 40),
    );
    expect(navOk, isTrue, reason: '应用没有起到底部导航');
    if (find.text('我的').evaluate().isNotEmpty) {
      await tester.tap(find.text('我的').last);
    } else {
      await tester.tap(find.byIcon(Icons.person_outline).first);
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(await pumpUntil(tester, () => find.text('AI 模型管理').evaluate().isNotEmpty,
        const Duration(seconds: 20)), isTrue);
    await tester.tap(find.text('AI 模型管理').first);
    await tester.pump(const Duration(milliseconds: 800));
  }

  testWidgets('模型：检查通过≠可推理 → 加载 → 验证 → 卸载清零 → 导入失败不破坏',
      (WidgetTester tester) async {
    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();

    expect(controller.status.filePresent, isTrue,
        reason: '这一轮需要已导入的模型；没有就是数据准备错了');
    final Directory support = await getApplicationSupportDirectory();
    final File modelFile = File('${support.path}/ai_local/model.gguf');
    final int bytesBefore = await modelFile.length();
    debugPrint('[MODEL] 模型文件 $bytesBefore 字节');

    await AppBootstrap.boot();
    await openModelPage(tester);

    // ---- 要求 3：文件检查通过时，界面不许说成"已经能推理" -----------------
    if (!controller.status.engineLoaded) {
      expect(find.text('文件已检查'), findsWidgets,
          reason: '阶段标签应当是「文件已检查」');
      expect(find.textContaining('尚未加载'), findsWidgets,
          reason: '页面必须写明"尚未加载，暂时不能推理"');
      expect(find.text('已验证可用'), findsNothing,
          reason: '还没跑过推理就标「已验证可用」，是假话');
      expect(find.textContaining('已跑通一次本地推理'), findsNothing);
      debugPrint('[MODEL] 文件检查阶段文案正确（未夸大成可推理）');
    }

    // ---- 要求 4：引擎加载成功后状态正确 -----------------------------------
    await controller.loadEngine();
    expect(controller.status.engineLoaded, isTrue,
        reason: '加载失败：${controller.status.failure}');
    expect(controller.status.inferenceVerified, isFalse,
        reason: '刚加载完还没推理，不该已经是已验证');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('已加载'), findsWidgets,
        reason: '阶段标签应当是「已加载」（不是「已验证可用」）');
    expect(find.textContaining('尚未验证推理'), findsWidgets,
        reason: '加载完必须写明"尚未验证推理"');
    debugPrint('[MODEL] 加载成功：${controller.status.loadMillis}ms '
        '上下文=${controller.status.contextLength}');

    // ---- 要求 5：完成一次测试推理后状态正确 -------------------------------
    await controller.runSmokeTest();
    expect(controller.status.usable, isTrue,
        reason: '测试推理没通过：${controller.status.failure}');
    expect(controller.status.inferenceMillis, greaterThan(0),
        reason: '推理耗时应当被记录');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('已验证可用'), findsWidgets,
        reason: '推理通过后阶段标签应当是「已验证可用」');
    expect(find.textContaining('已跑通一次本地推理'), findsWidgets);
    final int millisBefore = controller.status.inferenceMillis;
    debugPrint('[MODEL] 测试推理通过：${millisBefore}ms');

    // ---- 要求 8（释放）：卸载后回到干净的文件检查态，耗时清零 -------------
    await controller.unload();
    expect(controller.status.engineLoaded, isFalse);
    expect(controller.status.inferenceVerified, isFalse);
    expect(controller.status.inferenceMillis, 0,
        reason: '卸载后还留着上次的推理耗时，就是"卸载了却还显示跑过"');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('文件已检查'), findsWidgets,
        reason: '卸载后应当回到「文件已检查」这一档');
    expect(find.text('已验证可用'), findsNothing,
        reason: '卸载了还标「已验证可用」，就是卸载了却还装作能跑');
    debugPrint('[MODEL] 卸载后回到 fileOk，推理耗时已清零');

    // ---- 要求 7：导入失败/格式不支持，不能破坏原来那个可用的模型 ----------
    final Directory tmp = await getTemporaryDirectory();
    final File bad = File('${tmp.path}/bad_model.bin');
    await bad.writeAsString('not a model' * 20);
    final ModelImportResult result = await controller.importFrom(
      bad,
      availableBytes: 1 << 30,
    );
    debugPrint('[MODEL] 坏文件导入：outcome=${result.outcome.name} '
        'message=${result.message}');
    expect(result.success, isFalse);
    expect(result.outcome, ModelImportOutcome.rejected);

    expect(controller.status.filePresent, isTrue,
        reason: '导入失败后原来的模型文件不见了');
    final int bytesAfter = await modelFile.length();
    expect(bytesAfter, bytesBefore, reason: '导入失败却改动了原模型文件的大小');

    // 还能不能再加载一次？能，才算"没被破坏"。
    await controller.loadEngine();
    expect(controller.status.engineLoaded, isTrue,
        reason: '导入失败之后原模型加载不起来了：${controller.status.failure}');
    debugPrint('[MODEL] 导入失败后原模型仍可加载（文件 $bytesAfter 字节，未变）');
    await controller.unload();

    try {
      await bad.delete();
    } on FileSystemException {
      // 忽略
    }
  });
}
