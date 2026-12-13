import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/tasks/presentation/widgets/today_progress_summary.dart';
import 'package:taskflow/shared/data/arrangement_progress.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.10：概览取消后，**今日进度**保留在清单顶部。
///
/// 口径与概览原来完全一致（[todayProgress]）：
/// - 只数 `dueAt` 落在今天的正式安排，没时间的不进分母；
/// - 已完成 / 待完成是两半，逾期是待完成的子集；
/// - 统计范围是全部正式安排，**不是清单当前筛选出来的那几条**；
/// - 数据变化、跨分钟、跨天、回前台都会刷新。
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
    ArrangementType type = ArrangementType.task,
    DateTime? dueAt,
    bool completed = false,
  }) {
    return Arrangement(
      id: id,
      messageId: null,
      messageState: MessageState.processed,
      arrangementType: type,
      arrangementTitle: id,
      dueAt: dueAt,
      arrangementState: ArrangementState.active,
      isCompleted: completed,
    );
  }

  /// 按当前 Store 与时间算出应该显示的那行字。
  String expectedLabel(DateTime now) {
    final ({int completed, int pending, int overdue}) p = todayProgress(
      ArrangementStore.instance.confirmedArrangements,
      now,
    );
    return '已完成 ${p.completed} / ${p.completed + p.pending} 项';
  }

  /// 进度卡第二行提示语（含逾期条数）。标签只显示完成/总数，逾期变化要靠它体现。
  String expectedHint(DateTime now) {
    final ({int completed, int pending, int overdue}) p = todayProgress(
      ArrangementStore.instance.confirmedArrangements,
      now,
    );
    if (p.completed + p.pending == 0) {
      return '今天还没有安排';
    }
    if (p.pending == 0) {
      return '今天的安排都完成了';
    }
    if (p.overdue > 0) {
      return '还有 ${p.pending} 项待完成，其中 ${p.overdue} 项已过时间';
    }
    return '还有 ${p.pending} 项待完成';
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    // 视口给足：勾选测试要把「今天」组里的卡片和顶部进度卡同时留在树上，
    // 否则 ensureVisible 会把进度卡滚出缓存区，断言变成「找不到」。
    tester.view.physicalSize = const Size(1000, 4200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  group('todayProgress 口径（纯函数）', () {
    test('只数 dueAt 在今天的安排，没时间的进不了分母', () {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(<Arrangement>[
            make(id: 'done', dueAt: DateTime(2026, 11, 15, 8), completed: true),
            make(
              id: 'pending',
              type: ArrangementType.exam,
              dueAt: DateTime(2026, 11, 15, 20),
            ),
            make(id: 'no-time'),
            make(
              id: 'tomorrow',
              type: ArrangementType.personal,
              dueAt: DateTime(2026, 11, 16, 9),
            ),
          ], fixedNow);

      expect(progress.completed, 1);
      expect(progress.pending, 1);
      expect(progress.overdue, 0);
    });

    test('今天已经过了时刻的算进 overdue（pending 的子集，不相加）', () {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(<Arrangement>[
            make(id: 'late', dueAt: DateTime(2026, 11, 15, 8)),
          ], fixedNow);
      expect(progress.pending, 1);
      expect(progress.overdue, 1);
    });

    test('三类安排一视同仁：考试与个人安排也算今天的进度', () {
      final ({int completed, int pending, int overdue}) progress =
          todayProgress(<Arrangement>[
            make(
              id: 'exam',
              type: ArrangementType.exam,
              dueAt: DateTime(2026, 11, 15, 20),
            ),
            make(
              id: 'personal',
              type: ArrangementType.personal,
              dueAt: DateTime(2026, 11, 15, 22),
            ),
            make(
              id: 'task',
              type: ArrangementType.task,
              dueAt: DateTime(2026, 11, 15, 23),
            ),
          ], fixedNow);
      expect(progress.pending, 3);
    });
  });

  group('清单顶部的今日进度', () {
    testWidgets('显示全部正式安排的统计，切换筛选不改变数字', (WidgetTester tester) async {
      await openApp(tester);

      final String all = expectedLabel(fixedNow);
      expect(find.text(all), findsOneWidget);

      // 切到「已完成」：列表只剩已完成的，但进度仍统计全部。
      await tester.tap(find.widgetWithText(AppFilterChip, '已完成'));
      await tester.pumpAndSettle();
      expect(find.text(all), findsOneWidget, reason: '进度不能用当前筛选结果冒充全部统计');

      // 搜索同样不改变进度；搜一个匹配不到的词也一样。
      await tester.tap(find.byIcon(Icons.search_rounded).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '不存在的安排');
      await tester.pumpAndSettle();
      expect(find.text(all), findsOneWidget);
    });

    testWidgets('勾选完成后，今日进度立即刷新', (WidgetTester tester) async {
      await openApp(tester);

      final String before = expectedLabel(fixedNow);
      expect(find.text(before), findsOneWidget);

      // task-003 今天 21:30 截止，勾掉它 → 完成 +1、待完成 -1。
      final Finder card = find.ancestor(
        of: find.text('英语四级词汇 List 5'),
        matching: find.byType(ArrangementCard),
      );
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: card, matching: find.byType(InkResponse)).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1200));

      expect(ArrangementStore.instance.byId('task-003')!.isCompleted, isTrue);
      final String after = expectedLabel(fixedNow);
      expect(after, isNot(before), reason: '完成一条今天的安排，数字必须变');
      expect(find.text(after), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('快速添加一条没有截止时间的安排，不进今天的进度', (WidgetTester tester) async {
      await openApp(tester);
      final String before = expectedLabel(fixedNow);

      await tester.tap(find.byKey(const Key('quick-add-fab')));
      await tester.pumpAndSettle();
      final Finder sheet = find.byType(QuickAddSheet);
      await tester.enterText(
        find.descendant(of: sheet, matching: find.byType(TextField)).first,
        '写一份实验报告提纲',
      );
      final Finder save = find.descendant(
        of: sheet,
        matching: find.text('加入任务列表'),
      );
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('写一份实验报告提纲'), findsOneWidget);
      expect(
        find.text(before),
        findsOneWidget,
        reason: '没定时间的安排不在今天的日程里，不计入分母',
      );
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('跨过午夜后自动重算：昨天的安排不再算今天', (WidgetTester tester) async {
      DateTime fake = DateTime(2026, 11, 15, 23, 50);
      AppClock.use(() => fake);
      await openApp(tester);

      final String todayLabel = expectedLabel(fake);
      expect(find.text(todayLabel), findsOneWidget);

      // 应用一直开着，时间跨到第二天 00:05；20 秒轮询触发一次刷新。
      fake = DateTime(2026, 11, 16, 0, 5);
      await tester.pump(const Duration(seconds: 21));
      await tester.pump();

      final String tomorrowLabel = expectedLabel(fake);
      expect(find.text(tomorrowLabel), findsOneWidget);
      expect(tomorrowLabel, isNot(todayLabel), reason: '跨天后「今天」换了一批安排，进度必须重算');
    });

    testWidgets('从后台切回前台立即重算，不等下一次轮询', (WidgetTester tester) async {
      DateTime fake = DateTime(2026, 11, 15, 9, 30);
      AppClock.use(() => fake);
      await openApp(tester);
      final String morning = expectedLabel(fake);
      final String morningHint = expectedHint(fake);
      expect(find.text(morning), findsOneWidget);
      expect(find.text(morningHint), findsOneWidget);

      // 按合法顺序进入后台（resumed → inactive → hidden → paused）。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      // 在后台待了几个小时，回前台只 pump 一帧，靠的是「回前台刷新」这条路径。
      fake = DateTime(2026, 11, 15, 23, 55);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      final String night = expectedLabel(fake);
      final String nightHint = expectedHint(fake);
      expect(find.text(night), findsOneWidget);
      expect(
        find.text(nightHint),
        findsOneWidget,
        reason: '到了晚上，逾期条数会变，提示语必须跟着刷新',
      );
      expect(
        nightHint,
        isNot(morningHint),
        reason:
            '这条用例的前提是「晚上确实有安排过了时刻」；'
            '若种子数据变了导致提示语不变，应换一条更晚的安排来测',
      );
    });

    testWidgets('进度卡只展示，不跳转、不偷偷改筛选', (WidgetTester tester) async {
      await openApp(tester);

      final Finder summary = find.byType(TodayProgressSummary);
      await tester.tap(summary);
      await tester.pumpAndSettle();

      // 没有跳到别的页面（清单还在、没有新路由）。
      expect(find.byType(TasksPage), findsOneWidget);
      expect(find.text('近期安排'), findsNothing);
      // 「全部」筛选仍是选中态：点进度不该等价于点「今日」。
      expect(
        tester
            .widget<AppFilterChip>(find.widgetWithText(AppFilterChip, '全部'))
            .selected,
        isTrue,
      );
    });
  });
}
