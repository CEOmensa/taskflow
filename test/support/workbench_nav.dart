import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';

/// 打开工作台的某个内部 Tab（概览 / 任务 / 消息）。
///
/// 导航重构后，「任务」「消息」不再是底部栏目，而是工作台里的胶囊 Tab。
/// 测试统一走这个入口，避免每个文件各写一套点击顺序。
///
/// 顺序说明：
/// 1. 若当前不在工作台（底部第一个图标是未选中的 `dashboard_outlined`），
///    先点它切回来；已经选中时该图标不存在，直接跳过。
/// 2. 再点胶囊分段控件里的文字。用 `AppSegmentedControl` 作为祖先限定，
///    避免和页面正文里的同名文字（例如任务卡片的「任务」标签）撞车。
Future<void> openWorkbenchTab(WidgetTester tester, String label) async {
  final Finder workbenchEntry = find.byIcon(Icons.dashboard_outlined);
  if (workbenchEntry.evaluate().isNotEmpty) {
    await tester.tap(workbenchEntry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  final Finder segment = find.descendant(
    of: find.byType(AppSegmentedControl),
    matching: find.text(label),
  );
  expect(segment, findsOneWidget, reason: '工作台应当有「$label」这个 Tab');
  await tester.tap(segment);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}
