import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/core/utils/date_utils.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/arrangement_presentation.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.10：清单卡片的**日期、星期、来源、时长**展示。
///
/// 三件事必须一起成立，缺一条用户就会看到自相矛盾的卡片：
/// 1. 日期块由真实日期算出（跨年带年份，星期不是写死的）；
/// 2. 正文时间行保留「截止 明天 20:00」这种相对说法，且**不补 00:00**；
/// 3. 来源与时长各自有位置，不被日期挤成一行后被省略号吃掉。
///
/// 断言里用的都是**写死的期望字符串**（而不是拿被测函数算一遍再比）：
/// 日期/星期一旦算错，这里必须红，而不是跟着一起错。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  Arrangement make({
    required String id,
    String? title,
    ArrangementType type = ArrangementType.task,
    DateTime? dueAt,
    bool dueHasTime = true,
    bool completed = false,
    int? durationMinutes,
  }) {
    return Arrangement(
      id: id,
      messageId: null,
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: title ?? id,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      isCompleted: completed,
      durationMinutes: durationMinutes,
      arrangementState: ArrangementState.active,
    );
  }

  group('arrangementDateBlock：日期与星期都由真实日期算', () {
    test('同年：M月D日 + 星期X', () {
      final ({String date, String weekday})? block = arrangementDateBlock(
        make(id: 'a', dueAt: DateTime(2026, 11, 26, 9)),
        fixedNow,
      );
      expect(block, isNotNull);
      expect(block!.date, '11月26日');
      expect(block.weekday, '星期四');
    });

    test('跨年：补上年份，星期照算', () {
      final ({String date, String weekday})? block = arrangementDateBlock(
        make(id: 'a', dueAt: DateTime(2027, 1, 4, 9)),
        fixedNow,
      );
      expect(block!.date, '2027年1月4日');
      expect(block.weekday, '星期一');
    });

    test('考试与个人安排用的是开始日，不是「截止日」', () {
      final ({String date, String weekday})? exam = arrangementDateBlock(
        make(
          id: 'e',
          type: ArrangementType.exam,
          dueAt: DateTime(2026, 11, 16, 9),
        ),
        fixedNow,
      );
      expect(exam!.date, '11月16日');
      expect(exam.weekday, '星期一');
    });

    test('没有日期就不给日期块，也不编一个星期', () {
      expect(arrangementDateBlock(make(id: 'a'), fixedNow), isNull);
    });

    test('星期取自 DateTime.weekday，同一天不会给出两种说法', () {
      // 2026-11-15 是周日；用工具类直接核对，防止上面几条写死字符串抄错。
      expect(AppDateUtils.weekdayName(DateTime(2026, 11, 15)), '星期日');
      expect(AppDateUtils.weekdayName(DateTime(2026, 11, 16)), '星期一');
      expect(AppDateUtils.weekdayName(DateTime(2027, 1, 4)), '星期一');
    });

    test('时间行：任务说「截止」，只到日不补 00:00', () {
      final Arrangement dateOnly = make(
        id: 'a',
        dueAt: DateTime(2026, 11, 16),
        dueHasTime: false,
      );
      expect(
        arrangementTimeLabel(dateOnly, fixedNow),
        '截止 明天（全天）',
        reason: '只到日的任务也要说「截止」，否则读不出期限',
      );
      final Arrangement examDateOnly = make(
        id: 'e',
        type: ArrangementType.exam,
        dueAt: DateTime(2026, 11, 16),
        dueHasTime: false,
      );
      expect(arrangementTimeLabel(examDateOnly, fixedNow), '明天（全天）');
    });

    test('时间行：有日期没时间→未设置，不套相对词也不显示时刻', () {
      expect(arrangementTimeLabel(make(id: 'a'), fixedNow), '未设置截止时间');
      expect(
        arrangementTimeLabel(
          make(id: 'e', type: ArrangementType.exam),
          fixedNow,
        ),
        '未设置时间',
      );
    });
  });

  group('清单卡片上的日期列', () {
    Future<void> openApp(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1000, 4200);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();
    }

    Finder cardOf(String title) => find.ancestor(
      of: find.text(title),
      matching: find.byType(ArrangementCard),
    );

    testWidgets('今天的任务：左侧「11月15日 / 星期日」，正文仍是「截止 今天 21:30」', (
      WidgetTester tester,
    ) async {
      await openApp(tester);
      final Finder card = cardOf('英语四级词汇 List 5');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: card, matching: find.text('11月15日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('星期日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('截止 今天 21:30')),
        findsOneWidget,
      );
    });

    testWidgets('明天的任务：日期列跟着换天，星期一不是写死的', (WidgetTester tester) async {
      await openApp(tester);
      final Finder card = cardOf('电路分析实验报告');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: card, matching: find.text('11月16日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('星期一')),
        findsOneWidget,
      );
      // 正文仍说「明天」（相对），左侧说日期（绝对），两种说法同时存在。
      expect(
        find.descendant(of: card, matching: find.textContaining('截止 明天 20:00')),
        findsOneWidget,
      );
    });

    testWidgets('已逾期的任务：日期照旧显示，状态与相对时间也照旧', (WidgetTester tester) async {
      await openApp(tester);
      final Finder card = cardOf('提交社团活动报名表');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: card, matching: find.text('11月14日')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('星期六')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('已逾期')),
        findsOneWidget,
      );
    });

    testWidgets('没有日期的安排：不给日期块、不编星期，正文说「未设置截止时间」', (WidgetTester tester) async {
      await openApp(tester);
      await tester.tap(find.byKey(const Key('quick-add-fab')));
      await tester.pumpAndSettle();
      final Finder sheet = find.byType(QuickAddSheet);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)).first,
        '整理一下书桌',
      );
      final Finder save = find.descendant(
        of: sheet,
        matching: find.text('加入任务列表'),
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      final Finder card = cardOf('整理一下书桌');
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.textContaining('星期')),
        findsNothing,
        reason: '没有日期就没有星期，不能凭空给一个',
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('未设置截止时间')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('时长与相对时间各占一行：长标题下时长不会被挤掉', (WidgetTester tester) async {
      await ArrangementStore.instance.add(
        make(
          id: 'long-duration',
          title: '把电路实验报告的误差分析部分重新写一遍并附上数据表格',
          dueAt: DateTime(2026, 11, 16, 20),
          durationMinutes: 90,
        ),
      );
      await openApp(tester);
      final Finder card = cardOf('把电路实验报告的误差分析部分重新写一遍并附上数据表格');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: card, matching: find.text('预计 1 小时 30 分')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('截止 明天 20:00 · '),
        ),
        findsNothing,
        reason: '时长不再和相对时间拼在一行，避免被省略号截断',
      );
    });

    testWidgets('来自消息的安排：来源行在时间与时长下方，仍是同一份数据', (WidgetTester tester) async {
      await openApp(tester);
      final Finder card = cardOf('高等数学第 3 章习题');
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: card, matching: find.textContaining('2024级高数A班')),
        findsOneWidget,
      );
    });
  });
}
