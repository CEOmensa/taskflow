import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';

/// 打开工作台的某个内部 Tab（清单 / 消息）。
///
/// 导航重构后，「清单」「消息」不再是底部栏目，而是工作台里的胶囊 Tab。
/// 测试统一走这个入口，避免每个文件各写一套点击顺序。
///
/// ⚠️ V2.10 起工作台只剩两个 Tab，「概览」已并入清单，不存在这个入口。
///
/// ⚠️ V2.7 B9 起第二个 Tab 的文案是「清单」，不是「任务」。
/// **「任务」仍然是一类安排的类型名**：卡片标签、类型胶囊、详情页里都还在，
/// 所以这里用 `AppSegmentedControl` 作祖先限定——否则 `find.text('任务')`
/// 会同时命中页面正文里的类型标签。
///
/// 顺序说明：
/// 1. 若当前不在工作台（底部第一个图标是未选中的 `dashboard_outlined`），
///    先点它切回来；已经选中时该图标不存在，直接跳过。
/// 2. 再点胶囊分段控件里的文字。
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

/// 某个页面**自己**的纵向滚动区。
///
/// 为什么不能再用 `find.byType(Scrollable).first`：V2.5 起工作台用
/// [PageView] 承载内部 Tab，PageView 自己就是一个 `Scrollable`，而且排在
/// 所有页面之前；各页面又都保活，切走的页面仍留在树里。于是 `.first`
/// 拿到的是**页面容器**——拖它只会左右翻页，纵向滚动永远不生效，
/// `scrollUntilVisible` 会一直转圈直到超时报「No element」。
///
/// 用法：`scrollable: pageScrollableOf(InboxPage)`
Finder pageScrollableOf(Type page) => find
    .descendant(of: find.byType(page), matching: find.byType(Scrollable))
    .first;
