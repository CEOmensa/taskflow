import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'support/workbench_nav.dart';

/// V2.7 B7 第七节 + 第十二节「先确认模式」十条。
///
/// 这一组的核心是**草稿不是数据**：它可以让用户在详情里看到 AI 的判断，
/// 但在用户点「创建安排」之前，清单、日历、消息状态一律不许变。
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

  const String homeworkSummary = '学习委员：高数作业明天上课前交，别忘啦';

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 转换流程里有 260ms 的「卡片滑回原位」节拍。
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Finder cardOf(String text) => find.ancestor(
        of: find.text(text),
        matching: find.byType(InboxMessageCard),
      );

  Finder inSheet(Finder matching) => find.descendant(
        of: find.byType(AppBottomSheet),
        matching: matching,
      );

  /// 面板内部的滚动区：底部面板内容超长时按钮会落在可视区之外，
  /// 直接 tap 会「点了个空气」（hitTest 落空，只留一条 warning）。
  Finder sheetScrollable() => find
      .descendant(
        of: find.byType(AppBottomSheet),
        matching: find.byType(Scrollable),
      )
      .first;

  Future<void> tapInSheet(WidgetTester tester, Finder target) async {
    await tester.scrollUntilVisible(target, 160, scrollable: sheetScrollable());
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  /// 点开一条待处理消息的详情。
  ///
  /// B7 起消息页顶部多了「AI 接管」入口与「模拟新消息」，待处理卡片被推到
  /// 首屏之外，直接 tap 会落在屏幕外（hitTest 直接落空）。
  Future<void> openDetail(WidgetTester tester, String summary) async {
    final Finder card = cardOf(summary);
    await tester.scrollUntilVisible(
      card,
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await tester.pump();
    await tester.tap(card);
    await settle(tester);
  }

  group('草稿不改变任何正式数据', () {
    test('生成草稿但不改变消息状态', () async {
      await AiTakeoverStore.instance.enable(); // 默认就是「先确认」

      expect(AiTakeoverStore.instance.enabled, isTrue);
      expect(AiTakeoverStore.instance.mode, AiTakeoverMode.confirm);
      expect(AiTakeoverStore.instance.draftCount, 8);

      for (final Arrangement message in ArrangementStore.instance.messages) {
        if (message.messageState == MessageState.pending) {
          expect(message.arrangementState, ArrangementState.none,
              reason: '草稿不许把消息推进到「有安排」');
        }
      }
      // 已处理的两条一点没变。
      expect(ArrangementStore.instance.byId('msg-003')!.messageState,
          MessageState.processed);
    });

    test('草稿不进入清单', () async {
      await AiTakeoverStore.instance.enable();

      expect(DemoTaskStore.instance.byId('msg-002'), isNull);
      expect(
        ArrangementStore.instance.confirmedArrangements
            .where((Arrangement a) => a.id == 'msg-002'),
        isEmpty,
      );
      expect(AiTakeoverStore.instance.draftOf('msg-002')!.type,
          ArrangementType.task);
    });

    testWidgets('草稿不进入清单', (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable();
      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();

      // 清单是工作台默认页（V2.10），启动就在清单上。
      expect(
        find.descendant(
          of: find.byType(TasksPage),
          matching: find.text('高数作业明天上课前交，别忘啦'),
        ),
        findsNothing,
        reason: '草稿一旦出现在清单里，用户就会以为已经建好了',
      );
      // 数据层也确认一次：清单只读 confirmedArrangements。
      expect(
        ArrangementStore.instance.confirmedArrangements
            .any((Arrangement a) => a.messageId == 'msg-002'),
        isFalse,
      );
    });

    test('草稿不进入日历正式区，也不是虚线建议块', () async {
      await AiTakeoverStore.instance.enable();

      expect(DemoCalendarStore.instance.confirmedEvents
          .any((CalendarEvent e) => e.id == 'msg-010'), isFalse);
      expect(DemoCalendarStore.instance.aiSuggestionEvents
          .any((CalendarEvent e) => e.id == 'msg-010'), isFalse);
    });
  });

  group('详情里的草稿', () {
    testWidgets('打开消息详情能看到 AI 草稿与依据', (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable();
      await openInbox(tester);

      await openDetail(tester, homeworkSummary);

      expect(find.byKey(const Key('message-ai-draft')), findsOneWidget);
      // 项目二收口：识别是本地规则、不是模型推理；分值按档位呈现，
      // 不再把规则分值显示成「置信度 92%」这种像模型概率的精确百分比。
      expect(inSheet(find.text('本地规则判断 · 待确认')), findsOneWidget);
      expect(inSheet(find.textContaining('规则匹配')), findsOneWidget);
      expect(inSheet(find.textContaining('不是本地 AI 模型推理')), findsOneWidget);
      expect(inSheet(find.textContaining('置信度')), findsNothing);
      expect(inSheet(find.textContaining('%')), findsNothing);
      expect(inSheet(find.text('任务')), findsWidgets, reason: '识别出的类型要写出来');
      expect(inSheet(find.textContaining('命中')), findsWidgets, reason: '判定依据');
      // 名称、时间、耗时三行都在
      expect(inSheet(find.text('名称')), findsOneWidget);
      expect(inSheet(find.text('时间')), findsOneWidget);
      expect(inSheet(find.text('预计耗时')), findsOneWidget);
    });

    testWidgets('用户可以修改三类标签，确认后按新类型落库',
        (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable();
      await openInbox(tester);

      await openDetail(tester, homeworkSummary);
      await tapInSheet(tester, inSheet(find.text('确认并设置安排')));

      // 「转为清单」也是消息卡片右滑背景上的字，必须限定在面板里。
      expect(inSheet(find.text('转为清单')), findsOneWidget);
      expect(find.byKey(const Key('convert-ai-preset')), findsOneWidget);

      // 类型从「任务」改成「考试」
      await tapInSheet(tester, inSheet(find.text('考试')));
      await tapInSheet(tester, find.text('创建安排'));

      final Arrangement? created =
          ArrangementStore.instance.byMessageId('msg-002');
      expect(created, isNotNull);
      expect(created!.arrangementType, ArrangementType.exam);
      expect(created.messageState, MessageState.processed);
      expect(created.arrangementState, ArrangementState.active);
      expect(AiTakeoverStore.instance.draftOf('msg-002'), isNull,
          reason: '确认之后草稿应当被清掉');
    });

    testWidgets('用户可以修改时间、耗时和备注', (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable();
      await openInbox(tester);

      await openDetail(tester, homeworkSummary);
      await tapInSheet(tester, inSheet(find.text('确认并设置安排')));

      // 名称沿用 AI 预填值
      expect(
        find.widgetWithText(TextField, '高数作业明天上课前交，别忘啦'),
        findsOneWidget,
      );

      final Finder fields = inSheet(find.byType(TextField));
      await tester.enterText(fields.at(1), '1');
      await tester.enterText(fields.at(2), '30');
      await tester.enterText(fields.at(3), '带计算器和学生证');
      await settle(tester);

      // 清掉时间：验证「日期 / 时间」确实可改，而不是只读展示
      await tapInSheet(tester, inSheet(find.text('清除')));
      expect(find.text('已清除时间，创建后这条安排不设时间。'), findsOneWidget);

      await tapInSheet(tester, find.text('创建安排'));

      final Arrangement created =
          ArrangementStore.instance.byMessageId('msg-002')!;
      expect(created.durationMinutes, 90);
      expect(created.note, '带计算器和学生证');
      expect(created.dueAt, isNull, reason: '用户清掉了时间');
    });

    testWidgets('取消草稿后消息仍为待处理', (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable();
      await openInbox(tester);

      await openDetail(tester, homeworkSummary);
      await tapInSheet(tester, inSheet(find.text('不采用')));

      expect(AiTakeoverStore.instance.draftOf('msg-002'), isNull);
      final Arrangement message =
          ArrangementStore.instance.byMessageId('msg-002')!;
      expect(message.messageState, MessageState.pending);
      expect(message.arrangementState, ArrangementState.none);
      expect(DemoTaskStore.instance.byId('msg-002'), isNull);
      // 卡片还在待处理列表里，没有被顺手处理掉。
      expect(cardOf(homeworkSummary), findsOneWidget);
    });
  });

  group('确认之后', () {
    test('变成 processed + active', () async {
      await AiTakeoverStore.instance.enable();
      final AiDraft draft = AiTakeoverStore.instance.draftOf('msg-006')!;

      final Arrangement? created = await ArrangementStore.instance.convert(
        'msg-006',
        type: draft.type!,
        title: draft.title,
        dueAt: draft.dueAt,
        dueHasTime: draft.dueHasTime,
        durationMinutes: draft.durationMinutes,
      );

      expect(created, isNotNull);
      expect(created!.messageState, MessageState.processed);
      expect(created.arrangementState, ArrangementState.active);
      expect(created.arrangementType, ArrangementType.exam);
      expect(ArrangementStore.instance.pendingMessageCount, 7);
    });

    test('三处同步：消息 / 清单 / 日历', () async {
      await AiTakeoverStore.instance.enable();
      final AiDraft draft = AiTakeoverStore.instance.draftOf('msg-010')!;
      await ArrangementStore.instance.convert(
        'msg-010',
        type: draft.type!,
        title: draft.title,
        dueAt: draft.dueAt,
        dueHasTime: draft.dueHasTime,
        durationMinutes: draft.durationMinutes,
      );
      AiTakeoverStore.instance.clearDraft('msg-010');

      // 消息：进已处理二级列表
      expect(
        ArrangementStore.instance.processedMessages
            .any((Arrangement a) => a.messageId == 'msg-010'),
        isTrue,
      );
      // 清单
      expect(DemoTaskStore.instance.byId('msg-010'), isNotNull);
      // 清单 / 日历（同一个 confirmedArrangements + 日历投影）
      expect(
        ArrangementStore.instance.confirmedArrangements
            .where((Arrangement a) => a.id == 'msg-010'),
        hasLength(1),
      );
      final CalendarEvent? event =
          DemoCalendarStore.instance.eventById('msg-010');
      expect(event, isNotNull);
      expect(event!.type, ArrangementType.task);
      // 关联的两个 id 是同一个：安排与消息共用主键
      expect(ArrangementStore.instance.byMessageId('msg-010')!.id, 'msg-010');
    });

    test('同一消息只有一份草稿', () async {
      await AiTakeoverStore.instance.enable();
      final Arrangement message =
          ArrangementStore.instance.byMessageId('msg-002')!;

      final AiDraft? first = AiTakeoverStore.instance.ensureDraft(message);
      final AiDraft? second = AiTakeoverStore.instance.ensureDraft(message);

      expect(identical(first, second), isTrue);
      expect(AiTakeoverStore.instance.draftCount, 8);

      // 再跑两遍批量处理，仍然只有 8 份（按 messageId 索引，天然去重）
      await AiTakeoverStore.instance.runPending();
      await AiTakeoverStore.instance.runPending();
      expect(AiTakeoverStore.instance.draftCount, 8);
    });

    test('草稿不新增消息状态：三态之外没有第四态', () async {
      await AiTakeoverStore.instance.enable();
      // MessageState 只有 pending / processed / recycle
      expect(MessageState.values.length, 3);
      for (final Arrangement message in ArrangementStore.instance.messages) {
        expect(
          MessageState.values.contains(message.messageState),
          isTrue,
        );
      }
    });
  });
}
