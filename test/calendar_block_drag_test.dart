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
import 'package:taskflow/shared/models/calendar_event.dart';

/// V2.6：日历时间块**长按之后才拖**。
///
/// 换掉旧行为的原因：旧版 `onPanUpdate` 直接拖，手指一碰块就被拿走，
/// 滚动页面时经常「滚着滚着把一节课挪走了」。现在的分工是
///
/// | 用户动作 | 结果 |
/// |---|---|
/// | 点一下 | 打开详情，时间不变 |
/// | 直接上下/左右滑 | 交给外层（纵向滚动 / 横向换日），时间不变 |
/// | 长按约 500ms | 块抖一下 + 触觉，进入「拿起来」 |
/// | 继续按住并移动 | 块跟手，块内实时显示目标时间 |
/// | 松手 | 提交；原地不动就不提交 |
///
/// 断言为什么多半读 `DemoCalendarStore` / `DemoTaskStore` 而不找文字：
/// 拖动后块的位置、详情里的时间、任务页的时间是三处显示，读数据源才是
/// 「真的改了」；文字断言只证明「画出来了」。
/// 数据源别名。不能写在 `main()` 里当局部 getter——Dart 不允许函数体内声明 getter。
DemoCalendarStore get store => DemoCalendarStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 16, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  /// 打开日历页。
  ///
  /// 视口拉到 2400：日视图的时间轴高 1008dp，加上月份栏 / 筛选 / 下方列表，
  /// 600dp 的默认视口里时间块根本不在可点区域，`tap` 会打空并给出警告。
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
        // 单独 pump 日历页时补一层 Material/Scaffold：
        // InkResponse 找不到 Material 会报红，SnackBar 也需要 ScaffoldMessenger。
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
    await tester.pump(const Duration(milliseconds: 300));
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

  group('点击与普通滑动不改时间', () {
    testWidgets('点击时间块打开详情，时间不变', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(find.byType(TimeBlock), findsWidgets);
      await tester.tap(blockOf('高等数学第 3 章随堂测验'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(AppBottomSheet), findsOneWidget,
          reason: '点时间块的原有职责是看详情，不能被拖动逻辑吃掉');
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
      // 时间轴自身是定高 1008dp 的 `SizedBox`（内容与视口等高，不可滚），
      // 真正承担纵向滚动的是页面这层 `ListView`。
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

      // 08:00 往下 56dp = 一小时 → 09:00。原时长 110 分钟要原样保留。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 56),
      );

      final CalendarEvent moved = store.eventById('exam-001')!;
      expect(moved.startLabel, '09:00');
      expect(moved.endLabel, '10:50',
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

  group('写回与冲突', () {
    testWidgets('拖动结果在数据源、详情面板、任务里是同一个时间',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 56),
      );

      // 1) 数据源
      expect(store.eventById('exam-001')!.timeRange, '09:00 - 10:50');

      // 2) 详情面板（点开这块看到的就是刚刚的新时间）
      await tester.tap(blockOf('高等数学第 3 章随堂测验'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('09:00 - 10:50'), findsWidgets,
          reason: '详情读的必须是同一份数据，不能还是 08:00');
    });

    testWidgets('任务派生的事件：改的是任务本身（任务页看得到）',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 找一条今天有具体时刻、**未完成**、且离 24:00 还有余量的任务事件。
      // 已完成的任务块不可拖（拖了也没意义），23:59 的那条一拖就顶到轴底。
      final CalendarEvent taskEvent = store.events.firstWhere(
        (CalendarEvent e) =>
            e.type == EventType.task &&
            !e.isAllDay &&
            !e.isCompleted &&
            e.sourceTaskId != null &&
            e.date.day == fixedNow.day &&
            (e.startMinutes ?? 0) < 23 * 60,
      );
      final String taskId = taskEvent.sourceTaskId!;
      final int beforeStart = taskEvent.startMinutes!;
      final DateTime dueBefore = DemoTaskStore.instance.byId(taskId)!.dueAt!;

      await longPressDragBy(
        tester,
        blockOf(taskEvent.title),
        const Offset(0, 56),
      );

      final DateTime dueAfter = DemoTaskStore.instance.byId(taskId)!.dueAt!;
      expect(dueAfter.isAfter(dueBefore), isTrue,
          reason: '日历里拖动的是任务的投影，源不动的话任务页永远显示旧时间');
      expect(dueAfter.difference(dueBefore).inMinutes, 60,
          reason: '拖一小时，任务的截止时间也要一小时');
      expect(
        store.eventById(taskEvent.id)!.startMinutes,
        beforeStart + 60,
        reason: '移动后日历上的块也要落在新位置',
      );
    });

    testWidgets('拖到与另一条重叠：提交照旧，但明确提示重叠',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      // 08:00 → 20:00（12 小时 = 672dp），与「高数第 4 章复习」(20:00-21:30) 重叠。
      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 672),
      );

      expect(store.eventById('exam-001')!.startLabel, '20:00');
      expect(find.textContaining('时间重叠'), findsOneWidget,
          reason: '重叠不能静默发生，必须说清和谁撞了');
      expect(find.textContaining('高数第 4 章复习'), findsWidgets,
          reason: '提示里要点名撞上了哪一条');
      expect(store.eventById('study-001')!.timeRange, '20:00 - 21:30',
          reason: '不能为了让路把另一条悄悄挪走或删掉');
    });
  });

  group('减少动画与边界', () {
    testWidgets('开启「减少动画」后仍然能长按拖动', (WidgetTester tester) async {
      await openCalendar(tester, reduceMotion: true);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 56),
      );

      expect(store.eventById('exam-001')!.startLabel, '09:00',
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
