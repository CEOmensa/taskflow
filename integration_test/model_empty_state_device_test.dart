import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';

/// 设备级验收（隔离包）：**没有模型**时的界面与导入拒绝。
///
/// 前置条件：`/data/data/<pkg>/files/ai_local/` 下**没有** model.gguf。
/// 有模型时这条用例应当直接失败，而不是"跳过"——跳过会让人以为验过了。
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

    final bool sawEntry = await pumpUntil(
      tester,
      () => find.text('AI 模型管理').evaluate().isNotEmpty,
      const Duration(seconds: 20),
    );
    expect(sawEntry, isTrue, reason: '「我的」页没有 AI 模型管理入口');
    await tester.tap(find.text('AI 模型管理').first);
    await tester.pump(const Duration(milliseconds: 800));
  }

  testWidgets('没有模型时的提示；坏文件导入被拒且不留下模型', (WidgetTester tester) async {
    final LocalModelController controller = LocalModelRuntime.controller;
    await controller.initializeOnce();

    expect(controller.status.filePresent, isFalse,
        reason: '这一轮必须处于"没有模型"的状态；设备上有模型说明数据没准备好，结论无效');

    await AppBootstrap.boot();
    await openModelPage(tester);

    // ---- 要求 1：未导入模型时的提示 --------------------------------------
    expect(find.textContaining('还没有导入模型'), findsWidgets,
        reason: '没有模型时页面必须写「还没有导入模型」');
    expect(find.text('未导入'), findsWidgets, reason: '阶段标签应当是「未导入」');
    expect(find.text('已验证可用'), findsNothing,
        reason: '没有模型却标「已验证可用」，这是假话');
    debugPrint('[MODEL] 未导入提示：可见');

    // ---- 要求 6（格式不支持）：坏文件被拒，且不产生"可用" -----------------
    final Directory tmp = await getTemporaryDirectory();
    final File bad = File('${tmp.path}/not_a_model.txt');
    await bad.writeAsString('this is not a gguf file\n' * 10);

    final ModelImportResult result = await controller.importFrom(
      bad,
      availableBytes: 1 << 30,
    );
    debugPrint('[MODEL] 坏文件导入：outcome=${result.outcome.name} '
        'message=${result.message}');

    expect(result.success, isFalse, reason: '非 GGUF 文件不该被当成导入成功');
    expect(result.outcome, ModelImportOutcome.rejected,
        reason: '格式不支持应当归到 rejected');
    expect(controller.status.filePresent, isFalse,
        reason: '被拒绝的导入不能留下一个 model.gguf');
    expect(controller.status.usable, isFalse, reason: '拒绝之后不能变成可用');

    await tester.pump(const Duration(milliseconds: 500));
    // 导入被拒之后，页面要**说明原因**（这时候不再显示"还没有导入模型"是对的：
    // 用户刚选了一个文件，需要知道为什么没成）。要保证的是：
    // ① 不能说成可用；② 原因要看得见。
    expect(find.text('已验证可用'), findsNothing,
        reason: '导入被拒之后不能标成可用');
    expect(find.textContaining('GGUF'), findsWidgets,
        reason: '导入被拒之后必须把原因告诉用户（而不是静默退回未导入）');
    debugPrint('[MODEL] 坏文件导入后：未标成可用，且界面给出了原因');

    // 清理：只删自己造的临时文件
    try {
      await bad.delete();
    } on FileSystemException {
      // 忽略
    }
  });
}
