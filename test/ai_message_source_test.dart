import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// V2.7 B7 第四节「消息来源和触发范围」。
///
/// 项目一没有通知监听，所以「新消息」只能来自两处：
/// 1. 手动导入（真的写进待处理）；
/// 2. 明确标注演示的「模拟新消息」按钮。
///
/// 这组测试守住这两条，顺便验证「来了新消息之后 AI 按当前模式处理」。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 21, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  testWidgets('模拟新消息（先确认）：生成草稿，消息仍在待处理',
      (WidgetTester tester) async {
    await AiTakeoverStore.instance.enable();
    await openInbox(tester);

    expect(store.pendingMessageCount, 8);
    await tester.tap(find.byKey(const Key('inbox-simulate')));
    await settle(tester);

    expect(store.messages.length, 11, reason: '多了一条演示消息');
    expect(store.pendingMessageCount, 9, reason: '先确认模式不写安排');

    final List<String> simulated = <String>[
      for (final Arrangement a in store.pendingMessages)
        if (a.messageId!.startsWith('sim-')) a.messageId!,
    ];
    expect(simulated, hasLength(1));

    final AiDraft draft = AiTakeoverStore.instance.draftOf(simulated.single)!;
    expect(draft.type, ArrangementType.exam, reason: '模板 0 是期中考试');
    expect(draft.isHighConfidence, isTrue);

    // 来源四件套要带全，否则详情里没法交代「这条消息从哪来」。
    final Arrangement message = store.byMessageId(simulated.single)!;
    expect(message.origin!.app!.label, '微信');
    expect(message.origin!.groupName, '2024级高数A班学习交流群');
    expect(message.origin!.sender, '李静');
    expect(message.receivedAt, fixedNow);
  });

  testWidgets('模拟新消息（全自动）：当场转成安排，四端同步',
      (WidgetTester tester) async {
    await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);
    await openInbox(tester);

    // 种子里 6 条高置信度已经转走，剩 2 条判不了的。
    expect(store.pendingMessageCount, 2);
    await tester.tap(find.byKey(const Key('inbox-simulate')));
    await settle(tester);

    expect(store.messages.length, 11);
    expect(store.pendingMessageCount, 2, reason: '新来的那条被自动转走了');

    final List<Arrangement> created = store.confirmedArrangements
        .where((Arrangement a) =>
            a.messageId != null && a.messageId!.startsWith('sim-'))
        .toList();
    expect(created, hasLength(1));
    expect(created.single.arrangementType, ArrangementType.exam);
    expect(created.single.arrangementTitle, contains('期中考试'));

    // 清单与日历都能看到它
    expect(DemoTaskStore.instance.items
        .any((TaskItem t) => t.id == created.single.id), isFalse,
        reason: '考试型安排不进「任务」投影，但仍在清单里（三类平权）');
    expect(
      store.confirmedArrangements.any((Arrangement a) => a.id == created.single.id),
      isTrue,
    );
    expect(DemoCalendarStore.instance.eventById(created.single.id), isNotNull);

    // 给用户的提示要如实说出「自动加了 1 条」
    expect(find.textContaining('AI 自动加入 1 条安排'), findsOneWidget);
  });

  testWidgets('手动导入：真的写进待处理，并带上来源', (WidgetTester tester) async {
    await AiTakeoverStore.instance.enable();
    await openInbox(tester);

    await tester.tap(find.byKey(const Key('inbox-import')));
    await tester.pumpAndSettle();

    final Finder fields = find.byType(TextField);
    await tester.enterText(
      fields.at(0),
      '班长：下周三上午 9:00 高等数学期中考试，教三楼 401',
    );
    await tester.enterText(fields.at(1), '2024级高数A班学习交流群');
    await tester.enterText(fields.at(2), '李静');
    await tester.pump();

    // 800×600 的测试视口里，这个按钮正好卡在下边缘（文字中心 y=600），
    // 直接 tap 会静默落空——先滚到可见再点。
    await tester.ensureVisible(find.text('收进待处理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收进待处理'));
    await tester.pumpAndSettle();

    final List<Arrangement> imported = <Arrangement>[
      for (final Arrangement a in store.messages)
        if (a.messageId!.startsWith('import-')) a,
    ];
    expect(imported, hasLength(1));
    final Arrangement message = imported.single;
    expect(message.messageState, MessageState.pending);
    expect(message.arrangementState, ArrangementState.none);
    expect(message.originalText, contains('高等数学期中考试'));
    expect(message.origin!.groupName, '2024级高数A班学习交流群');
    expect(message.origin!.sender, '李静');
    // AI 接管开着：导入之后就有一份草稿等着确认
    expect(AiTakeoverStore.instance.draftOf(message.messageId!), isNotNull);
    // 没转成安排
    expect(store.pendingMessageCount, 9);
  });
}
