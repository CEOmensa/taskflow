import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';

import 'support/workbench_nav.dart';

/// V2.5：消息详情只显示原文（真机反馈第 1 条）。
///
/// 改之前详情是「摘要当标题 + 正文」：同一句话出现两次，而且摘要本来只是
/// 列表卡片上的短标题。现在详情只保留一份原文；原文为空就写「暂无原文」，
/// **不能拿摘要顶上**——那会让用户以为自己看到的是原话。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  /// 种子里 summary 与 detail 明显不同的那条（msg-002）。
  const String targetSummary = '学习委员：高数作业明天上课前交，别忘啦';
  const String targetRaw = '学习委员：高数作业明天上课前交，别忘啦，教材 P78 第 1、4、7 题。';

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
  });

  /// 消息卡片上的「AI 提取中」是无限循环动画，`pumpAndSettle` 等不到静止。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue =
        const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Future<void> openMessage(WidgetTester tester, String summary) async {
    final Finder card = find.text(summary).first;
    await tester.ensureVisible(card);
    await settle(tester);
    await tester.tap(card);
    await settle(tester);
    expect(find.byType(AppBottomSheet), findsOneWidget);
  }

  Finder inSheet(Finder matching) =>
      find.descendant(of: find.byType(AppBottomSheet), matching: matching);

  testWidgets('详情只显示原文：摘要不再作为标题重复一遍',
      (WidgetTester tester) async {
    await openInbox(tester);

    // 列表卡片仍然显示摘要——删的只是详情里的那一份。
    expect(find.text(targetSummary), findsWidgets);

    await openMessage(tester, targetSummary);

    expect(inSheet(find.text('原文')), findsOneWidget);
    expect(inSheet(find.text(targetRaw)), findsOneWidget);
    expect(
      inSheet(find.text(targetSummary)),
      findsNothing,
      reason: '摘要不应再出现在详情里',
    );
  });

  testWidgets('原文为空：明确写「暂无原文」，不拿摘要冒充',
      (WidgetTester tester) async {
    final DemoInboxStore store = DemoInboxStore.instance;
    final int index = store.indexOfId('msg-001');
    await store.setAt(index, store.items[index].copyWith(detail: ''));

    await openInbox(tester);
    const String summary = '【教务通知】关于第 10 周课程调整的说明';
    await openMessage(tester, summary);

    expect(inSheet(find.text('暂无原文')), findsOneWidget);
    expect(
      inSheet(find.text(summary)),
      findsNothing,
      reason: '原文为空时绝不能把摘要显示成原文',
    );
  });

  testWidgets('长原文可滚动、长来源不溢出（1.35 倍字体）',
      (WidgetTester tester) async {
    // 字体放大是这里真正要验的变量。窄屏（360dp）另外还有专门用例，
    // 这里只验面板自身在放大字体下的换行与滚动。
    final DemoInboxStore store = DemoInboxStore.instance;
    final int index = store.indexOfId('msg-002');
    await store.setAt(
      index,
      store.items[index].copyWith(
        // 一段足够长的原文，必须能在面板内部滚动，而不是把面板撑出屏幕。
        detail: '学习委员：高数作业明天上课前交，别忘啦，教材 P78 第 1、4、7 题。'
            '${'另外记得把上次的实验数据一起带上，老师会现场检查。' * 40}',
      ),
    );

    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await openInbox(tester);
    await openMessage(tester, targetSummary);

    expect(inSheet(find.textContaining('另外记得把上次的实验数据')), findsOneWidget);
    // 超长群名在来源块里换行显示全（卡片上才省略）。
    expect(inSheet(find.textContaining('2024级高数A班学习交流群')), findsOneWidget);
    expect(tester.takeException(), isNull, reason: '长原文与长来源都不该溢出');
  });
}
