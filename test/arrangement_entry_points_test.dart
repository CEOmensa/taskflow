import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/widgets/ai_suggestion_sheet.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/processed_messages_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/navigation/navigation_config.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/app/app.dart';
import 'support/workbench_nav.dart';

/// V2.7 B4：三类安排的两个「第二入口」。
///
/// B3 验收判定：「查看关联安排只支持任务型」可以接受，但必须作为 B4 的
/// 明确待办补齐——任务型进清单详情，考试与个人安排也要进同一个安排详情，
/// 三类都不能显示「已删除」这类错误状态。B4 拆掉了按类型分流的限制，
/// 本文件就是这条判定的证据：
///
/// 1. 消息页「查看关联安排」：考试 / 个人安排都能进 [ArrangementDetailPage]；
/// 2. 日历上的三类都进同一个详情页，也都能「标记完成」。
///
/// 另外守两条底线：
/// - 只有**任务**才有「启动专注」，考试与个人安排不该摆一个
///   「坐下来做两小时」的计时器按钮；
/// - **AI 建议**不是正式安排：点开是只读面板（有「确认加入」），
///   没有「编辑安排」这类动作。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 点详情页里的操作按钮。
  ///
  /// P4b 加了「图片附件」区域之后，操作按钮在 600px 高的测试视口里会滚出屏幕，
  /// 直接 `tap` 会点在空白处（`warnIfMissed` 只警告不失败，于是断言看到的是
  /// "勾了没生效"）。所以先滚到可见再点——真机上用户也是这么做的。
  Future<void> tapDetailAction(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await settle(tester);
  }

  /// 打开「消息 → 已处理」二级列表。
  Future<void> openProcessed(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('inbox-processed-summary')),
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);
    expect(find.byType(ProcessedMessagesPage), findsOneWidget);
  }

  testWidgets('消息「查看关联安排」：考试与个人安排都进同一个安排详情',
      (WidgetTester tester) async {
    // 两条消息分别转成考试和个人安排：B3 时这两类只能看到
    // 「考试，请在日历中查看」，B4 必须能真的点进去。
    final Arrangement? exam = await store.convert(
      'msg-001',
      type: ArrangementType.exam,
      title: '消息转来的考试安排',
      dueAt: DateTime(2026, 11, 16, 9),
    );
    final Arrangement? personal = await store.convert(
      'msg-004',
      type: ArrangementType.personal,
      title: '消息转来的个人安排',
      dueAt: DateTime(2026, 11, 16, 11),
    );
    expect(exam, isNotNull);
    expect(personal, isNotNull);

    await openProcessed(tester);

    for (final (String title, String label) in <(String, String)>[
      ('消息转来的考试安排', '考试'),
      ('消息转来的个人安排', '个人安排'),
    ]) {
      final Finder entry = find.text(title);
      if (entry.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          entry,
          300,
          scrollable: pageScrollableOf(ProcessedMessagesPage),
        );
      }
      await tester.tap(entry);
      await settle(tester);

      // 详情面板如实说出关联的是哪一类，不再有「请在日历中查看」。
      expect(find.textContaining('关联安排：$title'), findsOneWidget);
      expect(find.textContaining('请在日历中查看'), findsNothing);

      await tester.tap(find.widgetWithText(PrimaryButton, '查看关联安排'));
      await tester.pumpAndSettle();

      expect(find.text('安排详情'), findsOneWidget,
          reason: '「$label」的关联安排必须能真的打开，不是一句提示');
      expect(find.text(title), findsOneWidget);
      expect(find.text(label), findsOneWidget, reason: '详情页要标出它是「$label」');
      expect(find.text('这条安排已被删除，返回清单可以看到最新状态'), findsNothing,
          reason: '安排还活着，不能显示「已删除」这种错误状态');

      await tester.pageBack();
      await tester.pumpAndSettle();
      await settle(tester);
    }
  });

  testWidgets('清单删除消息派生的考试：原消息一起进回收站，已处理列表不再显示',
      (WidgetTester tester) async {
    final Arrangement? exam = await store.convert(
      'msg-006',
      type: ArrangementType.exam,
      title: '会被删掉的考试安排',
      dueAt: DateTime(2026, 11, 16, 9),
    );
    expect(exam, isNotNull);
    await store.removeArrangementSnapshot(exam!.id);

    // V2.11：安排与原消息成对进站，不再是「原消息留在已处理里标已删除」。
    expect(store.byId('msg-006')!.messageState, MessageState.recycle);
    expect(store.recycled.map((a) => a.messageId), contains('msg-006'));
    expect(store.processedMessages.map((a) => a.messageId),
        isNot(contains('msg-006')));

    await openProcessed(tester);
    expect(find.text('会被删掉的考试安排'), findsNothing);
  });

  testWidgets('历史「关联安排已删除」的消息：仍不给「查看关联安排」入口',
      (WidgetTester tester) async {
    // msg-003 是种子里 processed + deleted 的历史形态，V2.11 没有改写它。
    await openProcessed(tester);
    final Finder entry = find.textContaining('实验小组');
    if (entry.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        entry.first,
        300,
        scrollable: pageScrollableOf(ProcessedMessagesPage),
      );
    }
    await tester.tap(entry.first);
    await settle(tester);

    expect(find.text('关联安排已删除'), findsWidgets);
    expect(find.text('查看关联安排'), findsNothing,
        reason: '安排已经删了，不能给一个点了没反应的入口');
  });

  testWidgets('三类安排都进同一个详情页，只有任务给「启动专注」',
      (WidgetTester tester) async {
    final Arrangement exam = await store.createArrangement(
      type: ArrangementType.exam,
      title: '日历里的考试',
      dueAt: DateTime(2026, 11, 16, 9),
      durationMinutes: 90,
    );
    final Arrangement task = await store.createArrangement(
      type: ArrangementType.task,
      title: '日历里的任务',
      dueAt: DateTime(2026, 11, 16, 13),
      durationMinutes: 30,
    );
    final Arrangement personal = await store.createArrangement(
      type: ArrangementType.personal,
      title: '日历里的个人安排',
      dueAt: DateTime(2026, 11, 16, 15),
      durationMinutes: 60,
    );

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => Column(
            children: <Widget>[
              for (final (String key, Arrangement a) in <(String, Arrangement)>[
                ('open-exam', exam),
                ('open-task', task),
                ('open-personal', personal),
              ])
                TextButton(
                  onPressed: () => Navigator.of(context).pushNamed(
                    AppRoutes.arrangementDetail,
                    arguments: ArrangementDetailArgs(id: a.id),
                  ),
                  child: Text(key),
                ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // ① 考试：能标记完成，不给「启动专注」。
    await tester.tap(find.text('open-exam'));
    await tester.pumpAndSettle();
    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('标记为已完成'), findsOneWidget);
    expect(find.text('启动专注'), findsNothing,
        reason: '考试不是「坐下来做两小时」的事，摆计时器只会误导');
    await tapDetailAction(tester, '标记为已完成');
    expect(store.byId(exam.id)!.isCompleted, isTrue,
        reason: '日历上也要能把考试勾成「考过了」');
    await tester.pageBack();
    await tester.pumpAndSettle();

    // ② 个人安排：同样能标记完成，同样没有专注计时器。
    await tester.tap(find.text('open-personal'));
    await tester.pumpAndSettle();
    expect(find.text('标记为已完成'), findsOneWidget);
    expect(find.text('启动专注'), findsNothing);
    await tapDetailAction(tester, '标记为已完成');
    expect(store.byId(personal.id)!.isCompleted, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // ③ 任务：能标记完成，也有「启动专注」。
    await tester.tap(find.text('open-task'));
    await tester.pumpAndSettle();
    expect(find.text('标记为已完成'), findsOneWidget);
    expect(find.text('启动专注'), findsOneWidget,
        reason: '只有任务有专注计时入口（B6 明确要求）');
    await tapDetailAction(tester, '标记为已完成');
    expect(store.byId(task.id)!.isCompleted, isTrue);
  });

  testWidgets('AI 建议点开是只读面板：有「确认加入」，没有「编辑安排」',
      (WidgetTester tester) async {
    // 建议不是正式安排：它没有清单位置，也不该有编辑 / 删除这些动作。
    await store.add(
      Arrangement(
        id: 'suggest-enter',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: 'AI 建议的复习块',
        dueAt: DateTime(2026, 11, 16, 20),
        durationMinutes: 90,
        arrangementState: ArrangementState.active,
        isAiSuggested: true,
      ),
    );
    final Arrangement suggestion = store.byId('suggest-enter')!;
    final CalendarEvent event = DemoCalendarStore.instance.aiSuggestionEvents
        .firstWhere((CalendarEvent e) => e.id == suggestion.id);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => showAiSuggestionSheet(
              context,
              event: event,
              arrangement: suggestion,
            ),
            child: const Text('open-suggestion'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('open-suggestion'));
    await tester.pumpAndSettle();

    expect(find.text('AI 建议 · 待确认'), findsOneWidget);
    expect(find.text('确认加入'), findsOneWidget);
    expect(find.text('编辑安排'), findsNothing,
        reason: '建议还没进清单，不能给「编辑安排」这种正式安排的动作');
    // 类型标签仍然是三类之一，不是第四个类型。
    expect(find.text('任务'), findsWidgets);
    expect(find.text('学习计划'), findsNothing);

    await tester.tap(find.text('确认加入'));
    await tester.pumpAndSettle();

    expect(store.byId('suggest-enter')!.isAiSuggested, isFalse);
    expect(
      store.confirmedArrangements.any((Arrangement a) => a.id == 'suggest-enter'),
      isTrue,
      reason: '确认之后它就进了正式区，清单与概览同步可见',
    );
  });
}
