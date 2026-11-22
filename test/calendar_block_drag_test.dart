import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/time_grid.dart';
import 'package:taskflow/features/calendar/presentation/widgets/timeline_board.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';

/// 日历时间块的拖动（V2.6 起「长按才拖」，V2.7 B6 补冲突与中断）。
///
/// | 用户动作 | 结果 |
/// |---|---|
/// | 点一下 | 进统一安排详情，时间不变 |
/// | 直接上下/左右滑 | 交给外层（纵向滚动 / 横向换页），时间不变 |
/// | 长按约 500ms | 块抖一下 + 触觉，进入「拿起来」 |
/// | 继续按住并移动 | 块跟手，块内实时显示目标时间 |
/// | 松手（无冲突） | 直接写回 |
/// | 松手（有冲突） | 弹确认框；取消 = 一个字不写，确认 = 才写 |
/// | 中断（指针取消 / 切后台） | 回原位，不写 |
///
/// 断言为什么多半读 `DemoCalendarStore` 而不找文字：拖动后块的位置、详情里的
/// 时间、清单里的时间是三处显示，读数据源才是「真的改了」。
DemoCalendarStore get store => DemoCalendarStore.instance;
ArrangementStore get arrangements => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  /// 打开日历页。
  ///
  /// 视口拉到 2400：日视图的时间轴高 1008dp，加上月份栏 / 筛选 / 下方列表，
  /// 600dp 的默认视口里时间块根本不在可点区域，`tap` 会打空并给出警告。
  ///
  /// 必须带 `onGenerateRoute`：B6 起点时间块是 push 到统一的安排详情页，
  /// 没有路由表会直接抛「Could not find a generator for route」。
  Future<void> openCalendar(
    WidgetTester tester, {
    bool reduceMotion = false,
    double height = 2400,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(1000, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        onGenerateRoute: AppNavigation.onGenerateRoute,
        // 单独 pump 日历页时补一层 Material/Scaffold：InkResponse 找不到
        // Material 会报红，SnackBar 也需要 ScaffoldMessenger。
        //
        // 「减少动画」必须**基于已有 MediaQuery 复制**再改这一项。
        // 直接 new 一个 MediaQueryData 会把 size 变成 Size.zero，
        // 底部面板算最大高度时得到负数（BoxConstraints non-normalized）直接崩。
        home: Builder(
          builder: (BuildContext context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
            child: const Scaffold(body: CalendarPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    // 视图切换有 200ms 过渡；多给一点，别在动画中途做断言。
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> switchTo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 某条事件的时间块。
  ///
  /// 必须按标题在 [TimeBlock] 里找：页面下方的事件列表也有同名文字，
  /// `find.text(...)` 会命中两个。
  Finder blockOf(String title) => find
      .ancestor(
        of: find.descendant(
          of: find.byType(TimeBlock),
          matching: find.text(title),
        ),
        matching: find.byType(TimeBlock),
      )
      .first;

  /// 长按成立后继续按住移动，再松手。
  ///
  /// 不用 `tester.drag`：它把「按下 → 移动 → 抬起」压在一瞬间，
  /// 长按（500ms）根本没机会成立，测出来永远是「没反应」。
  Future<TestGesture> longPress(WidgetTester tester, Finder target) async {
    final TestGesture gesture =
        await tester.startGesture(tester.getCenter(target));
    // 默认长按判定 500ms，多给 150ms 余量，别卡在边界上抖。
    await tester.pump(const Duration(milliseconds: 650));
    return gesture;
  }

  Future<void> longPressDragBy(
    WidgetTester tester,
    Finder target,
    Offset by,
  ) async {
    final TestGesture gesture = await longPress(tester, target);
    await gesture.moveBy(by);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 造一条**正式**安排，用来当冲突目标。
  ///
  /// 不用种子里的那条 AI 建议当目标：建议不参与冲突检查（它还没被认下），
  /// 拿它当靶子，用例会「通过」但通过的理由是错的。
  Future<Arrangement> conflictTarget({int hour = 20}) async {
    return arrangements.createArrangement(
      id: 'conflict-target',
      type: ArrangementType.personal,
      title: '冲突目标',
      dueAt: DateTime(2026, 11, 16, hour),
      durationMinutes: 60,
    );
  }

  group('点击与普通滑动不改时间', () {
    testWidgets('点击时间块进入统一安排详情，时间不变', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(find.byType(TimeBlock), findsWidgets);
      await tester.tap(blockOf('高等数学第 3 章随堂测验'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // B6：不再弹一个「事件详情」面板，而是三类共用同一个详情页。
      expect(find.text('安排详情'), findsOneWidget);
      expect(find.text('时间'), findsOneWidget,
          reason: '考试用「时间」，不是「截止时间」');
      expect(find.text('启动专注'), findsNothing,
          reason: '考试不该有专注计时入口');
      expect(store.eventById('exam-001')!.timeRange, '08:00 - 09:50',
          reason: '点一下不该改任何时间');
    });

    testWidgets('不长按直接拖动：时间块不动，也不弹「已移到」',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 56dp 恰好是一小时。如果还是旧版的手势，这一下就会把 08:00 拖到 09:00。
      await tester.drag(
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 56),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '没长按就不能移动——这正是「滚页面把课挪走」的元凶');
      expect(find.textContaining('已移到'), findsNothing,
          reason: '没移动就不该有提交提示');
    });

    testWidgets('纵向滑动仍归页面滚动，不触发改期',
        (WidgetTester tester) async {
      // 矮视口：页面内容比屏幕高，竖向拖动才真的会滚动。
      await openCalendar(tester, reduceMotion: true, height: 900);
      await switchTo(tester, '周视图');

      ScrollableState page() => tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
      expect(page().position.pixels, 0);

      await tester.drag(
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, -160),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(page().position.pixels, greaterThan(0),
          reason: '手指落在时间块上竖向滑，页面应当照常滚动');
      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '滚动不能顺手把时间改掉');
    });
  });

  group('长按之后才进入拖动', () {
    testWidgets('长按 — 移动 — 松手：时间按目标位置更新，时长不变',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 08:00 往下 168dp = 三小时 → 11:00。原时长 110 分钟要原样保留。
      //
      // 为什么不拖一小时：09:00 这一格其实不空——10:00 有条已完成的
      // task-005，按「最短 30 分钟」参与重叠计算，会弹冲突框。
      // 这条用例要验的是「能拖、时长不变」，不是冲突。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 168),
      );

      final CalendarEvent moved = store.eventById('exam-001')!;
      expect(moved.startLabel, '11:00');
      expect(moved.endLabel, '12:50',
          reason: '拖动只改开始时刻，时长（09:50 - 08:00 = 110 分钟）必须不变');
    });

    testWidgets('长按后原地松手：不提交、时间不变', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final TestGesture gesture =
          await longPress(tester, blockOf('高等数学第 3 章随堂测验'));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '「拿起来又放下」不是改期');
      expect(find.textContaining('已移到'), findsNothing);
    });

    testWidgets('位移不到一个吸附刻度：仍按原时间，不产生 1 分钟的鬼影',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 15 分钟 = 14dp。拖 6dp 在吸附后仍落在 08:00。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 6),
      );

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '吸附精度 15 分钟，拖 6dp 应该回到原点');
    });

    testWidgets('长按后横向拖动：改不了时间，也不会翻到前一天',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final DateTime before = tester
          .widget<TimelineBoard>(find.byType(TimelineBoard))
          .days
          .single;

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(-220, 0),
      );

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '时间只跟竖直位移走，横向拖多远都不该改时刻');
      expect(
        tester.widget<TimelineBoard>(find.byType(TimelineBoard)).days.single,
        before,
        reason: '长按已被识别器拿下，横向位移不该同时触发「上一天」',
      );
    });
  });

  group('已完成与 AI 建议', () {
    testWidgets('已完成的安排可以拖，完成态不变', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // task-005「C 语言课程设计选题上报」10:00 已完成、没有耗时。
      expect(arrangements.byId('task-005')!.isCompleted, isTrue);
      expect(store.eventById('task-005')!.startLabel, '10:00');

      // 块只有 28dp 高：拿起来之后标题会让位给目标时间，此时按标题反查
      // 找不到块，所以这里只读数据源，不在拖动中再取 widget。
      final TestGesture gesture =
          await longPress(tester, blockOf('C 语言课程设计选题上报'));
      await gesture.moveBy(const Offset(0, 56));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final Arrangement after = arrangements.byId('task-005')!;
      expect(after.dueAt, DateTime(2026, 11, 16, 11),
          reason: '改时间与完成没完成是两条轴，挪一下要真的挪过去');
      expect(after.isCompleted, isTrue,
          reason: '拖一下不能把「已完成」抹掉——那是撤销用户做完的事');
    });

    testWidgets('未确认的 AI 建议拖不动（只能查看）', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // task-010「高数第 4 章复习」20:00-21:30，isAiSuggested。
      expect(arrangements.byId('task-010')!.isAiSuggested, isTrue);
      expect(store.eventById('task-010')!.startLabel, '20:00');

      final TestGesture gesture =
          await longPress(tester, blockOf('高数第 4 章复习'));
      await gesture.moveBy(const Offset(0, 56));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('task-010')!.startLabel, '20:00',
          reason: '建议还没被认下，挪它就等于替用户拍板');
      expect(arrangements.byId('task-010')!.isAiSuggested, isTrue,
          reason: '拖动不能顺手把建议变成正式安排');
    });

    testWidgets('点 AI 建议：只读面板 + 确认加入，确认后才进正式区',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await tester.tap(blockOf('高数第 4 章复习'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(AppBottomSheet), findsOneWidget);
      expect(find.text('AI 建议 · 待确认'), findsOneWidget);
      // 标签仍然是三类之一，不是第四个类型。
      expect(find.text('任务'), findsWidgets);
      expect(store.confirmedEvents.any((CalendarEvent e) => e.id == 'task-010'),
          isFalse);

      await tester.tap(find.text('确认加入'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(store.confirmedEvents.any((CalendarEvent e) => e.id == 'task-010'),
          isTrue);
      expect(store.aiSuggestionEvents.any((CalendarEvent e) => e.id == 'task-010'),
          isFalse);
      expect(arrangements.confirmedArrangements.any((Arrangement a) => a.id == 'task-010'),
          isTrue,
          reason: '确认之后清单与概览也要立刻能看到它');
    });
  });

  group('冲突：先问再写', () {
    testWidgets('有冲突时弹确认框；取消则一个字都不写',
        (WidgetTester tester) async {
      await conflictTarget();
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 08:00 → 20:00（12 小时 = 672dp），与「冲突目标」20:00-21:00 重叠。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 672),
      );
      await tester.pump();

      expect(find.text('时间冲突'), findsOneWidget);
      expect(find.textContaining('冲突目标'), findsWidgets,
          reason: '提示里要点名撞上了哪一条');
      expect(find.text('仍然保存'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '用户点了取消，数据就必须停在原处');
      expect(arrangements.byId('conflict-target')!.dueAt,
          DateTime(2026, 11, 16, 20),
          reason: '不能为了让路把另一条悄悄挪走');
    });

    testWidgets('有冲突但选「仍然保存」：两条都留着，并说明重叠',
        (WidgetTester tester) async {
      await conflictTarget();
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 672),
      );
      await tester.pump();

      await tester.tap(find.text('仍然保存'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('exam-001')!.startLabel, '20:00');
      expect(find.textContaining('时间重叠'), findsOneWidget);
      expect(arrangements.byId('conflict-target')!.dueAt,
          DateTime(2026, 11, 16, 20),
          reason: '不静默覆盖：被撞的那条不能被挪走或删掉');
    });

    testWidgets('没有冲突时直接保存，不弹框', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 08:00 → 11:00，这一段是空的（10:00 那条已完成的点事件到 10:30 就结束了）。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 168),
      );
      await tester.pump();

      expect(find.text('时间冲突'), findsNothing);
      expect(store.eventById('exam-001')!.startLabel, '11:00');
    });
  });

  group('中断恢复', () {
    testWidgets('指针被系统取消：回原位，不写数据', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      final Offset origin = tester.getTopLeft(block);

      final TestGesture gesture = await longPress(tester, block);
      await gesture.moveBy(const Offset(0, 112));
      await tester.pump();
      expect(tester.getTopLeft(block), isNot(origin),
          reason: '拖动中块要跟手走，否则这条用例没测到东西');

      await gesture.cancel();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.getTopLeft(block), origin, reason: '中断后必须回原位');
      expect(store.eventById('exam-001')!.startLabel, '08:00');
    });

    testWidgets('拖到一半切到后台：取消拖动并回原位', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      final Offset origin = tester.getTopLeft(block);

      final TestGesture gesture = await longPress(tester, block);
      await gesture.moveBy(const Offset(0, 112));
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.getTopLeft(block), origin,
          reason: '应用挂起时 Flutter 不一定补发 PointerCancel，页面必须自己取消');
      expect(store.eventById('exam-001')!.startLabel, '08:00');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '抬起手指也不能补一次提交');
    });

    testWidgets('拖到一半切视图 / 翻页：同样回原位，不写数据',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      final Offset origin = tester.getTopLeft(block);

      final TestGesture gesture = await longPress(tester, block);
      await gesture.moveBy(const Offset(0, 168));
      await tester.pump();

      // 第二根手指去点视图切换：拖动那一下还没松手。
      await tester.tap(find.text('周视图'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '切视图不能顺手把手里的块提交掉');

      // 切回日视图：块必须还在原位，而不是歪在 11:00。
      await switchTo(tester, '日视图');
      expect(tester.getTopLeft(block), origin,
          reason: '切视图 / 翻页会下发取消令牌，块要回到原位置');

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(store.eventById('exam-001')!.startLabel, '08:00',
          reason: '松手也不能补一次提交');
    });

    testWidgets('跨日期拖动暂不支持，页面上有明确提示',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(find.textContaining('跨日期'), findsWidgets,
          reason: '不支持的能力必须说清楚去哪改，而不是让用户瞎试');
    });
  });

  group('减少动画与边界', () {
    testWidgets('开启「减少动画」后仍然能长按拖动', (WidgetTester tester) async {
      await openCalendar(tester, reduceMotion: true);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 168),
      );

      expect(store.eventById('exam-001')!.startLabel, '11:00',
          reason: '关掉动画不等于关掉拖动能力');
    });

    testWidgets('拖出时间轴底部：夹在 23:59 前，不回绕到凌晨',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 往下拖 2000dp，远超时间轴底部。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 2000),
      );

      final CalendarEvent moved = store.eventById('exam-001')!;
      expect(moved.startMinutes, lessThan(1440));
      expect(moved.endMinutes, greaterThan(moved.startMinutes!),
          reason: '24:00 会回绕成 00:00，结束时刻必须严格在开始之后');
      expect(moved.durationMinutes, 110,
          reason: '越界夹住位置，但不能顺手改了时长');
    });

    testWidgets('拖到时间轴顶部以上：夹在 06:00', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, -2000),
      );

      expect(store.eventById('exam-001')!.startLabel, '06:00',
          reason: '时间轴从 06:00 起，块不能跑到刻度之外');
    });
  });

  group('抖动与可拖动提示', () {
    /// 块最外层那个 `Transform.translate` 的横向偏移（抖动就是它在动）。
    double shakeOf(WidgetTester tester, Finder block) => tester
        .widget<Transform>(
          find.descendant(of: block, matching: find.byType(Transform)).first,
        )
        .transform
        .getTranslation()
        .x;

    testWidgets('长按成立后轻微抖一下，随后自动停住', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      expect(shakeOf(tester, block), 0, reason: '没长按之前块是静止的');

      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(block));
      // 长按判定 500ms；510ms 后抖动刚开始，再推 40ms 处在摆动中段。
      await tester.pump(const Duration(milliseconds: 510));
      await tester.pump(const Duration(milliseconds: 40));

      final double dx = shakeOf(tester, block);
      expect(dx, isNot(0), reason: '长按成功要有「现在可以拖了」的反馈');
      expect(dx.abs(), lessThanOrEqualTo(3),
          reason: '轻轻晃一下就够了，块只有 26dp 高，晃大了像掉帧');

      // 抖完自己必须停：一直晃会让人以为界面卡了。
      await tester.pump(const Duration(milliseconds: 300));
      expect(shakeOf(tester, block), 0,
          reason: '抖动是短暂提示，不是持续动画');

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('减少动画：不抖，但块放大表示「已经拿起来了」',
        (WidgetTester tester) async {
      await openCalendar(tester, reduceMotion: true);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      double scaleOf() => tester
          .widget<AnimatedScale>(
            find
                .descendant(of: block, matching: find.byType(AnimatedScale))
                .first,
          )
          .scale;

      expect(scaleOf(), 1.0);

      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(block));
      await tester.pump(const Duration(milliseconds: 510));
      await tester.pump(const Duration(milliseconds: 120));

      expect(shakeOf(tester, block), 0, reason: '减少动画时不该再有抖动');
      expect(scaleOf(), 1.03,
          reason: '抖动关掉了，但「可拖动」这个状态必须还有看得见的提示');

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(scaleOf(), 1.0, reason: '松手后立刻回到常态，不留残留动画');
    });
  });
}
