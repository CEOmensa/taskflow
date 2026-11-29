import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/calendar/presentation/calendar_page.dart';
import 'package:taskflow/features/calendar/presentation/widgets/time_grid.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/tasks/presentation/widgets/attachment_section.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_attachment_cipher.dart';
import 'support/fake_attachment_repository.dart';

/// 项目四：日历与时间管理的**缺口补验**。
///
/// 这一组只为「现有测试没覆盖、或现有实现与已确认规则不一致」的地方而写，
/// 不重复 `calendar_block_drag_test` / `calendar_view_switch_test` /
/// `calendar_swipe_*` / `calendar_category_test` / `calendar_adaptation_test`
/// 已经守住的点击、滚动、翻页、跨月跨年闰年、冲突、中断、适配。
///
/// 覆盖的缺口：
/// 1. 任务「计划开始 + 截止」两条时间：拖动必须整体平移（否则截止会跑到
///    开始之前，或悄悄改掉块的长度）；
/// 2. 用户点名的两条日视图安排可以被调整时间，且完成态不变、种子不改；
/// 3. 类型筛选真的过滤看板与列表，且不允许把三类全部关掉；
/// 4. 拖动后清单卡片 / 详情页读到同一个新时间；
/// 5. 项目三批量完成 / 删除 / 恢复在日历上的表现；
/// 6. 写库失败：回原位 + 明确失败提示，没有假成功；
/// 7. 拖动中切走底部栏目：松手不能补一次提交；
/// 8. 消息派生安排从日历进详情：附件按同一个 id 取，原文与来源不变。
DemoCalendarStore get calendar => DemoCalendarStore.instance;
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
    AttachmentService.detachRuntimeForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    // 写库失败那条用例会把 Store 挂到会失败的仓储上；不摘掉，
    // 后面的用例（比如转化消息）会连带写失败。
    ArrangementStore.instance.detachRepositoryForTest();
    AttachmentService.detachRuntimeForTest();
  });

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  /// 单独打开日历页（不经过 AppShell）。
  Future<void> openCalendar(
    WidgetTester tester, {
    double height = 2400,
    double width = 1000,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = Size(width, height);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        onGenerateRoute: AppNavigation.onGenerateRoute,
        home: const Scaffold(body: CalendarPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  Future<void> switchTo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 时间块（按标题在 [TimeBlock] 里找——下方列表也有同名文字）。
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
  /// 500ms 的长按根本来不及成立。
  Future<void> longPressDragBy(
    WidgetTester tester,
    Finder target,
    Offset by,
  ) async {
    final TestGesture gesture =
        await tester.startGesture(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(by);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  // ---------------------------------------------------------------------------
  // 1. 任务拖动的时间语义（数据层）
  // ---------------------------------------------------------------------------

  group('任务拖动的时间语义', () {
    test('有计划开始的任务：startAt 与 dueAt 一起平移，时长不变', () async {
      await arrangements.add(Arrangement(
        id: 'p4-start-due',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '英语听力训练',
        startAt: DateTime(2026, 11, 16, 7, 30),
        dueAt: DateTime(2026, 11, 16, 8, 0),
        durationMinutes: 30,
        arrangementState: ArrangementState.active,
      ));

      expect(await arrangements.move('p4-start-due', 8 * 60 + 30), isTrue);

      final Arrangement moved = arrangements.byId('p4-start-due')!;
      expect(moved.startAt, DateTime(2026, 11, 16, 8, 30));
      expect(
        moved.dueAt,
        DateTime(2026, 11, 16, 9, 0),
        reason: '截止必须跟着计划开始一起平移：否则「截止 8:00」会早于「8:30 开始」，'
            '清单与日历对同一条安排给出互相矛盾的时间',
      );
      expect(moved.durationMinutes, 30, reason: '拖动只改时间，不改用户设的预计耗时');

      final CalendarEvent event = calendar.eventById('p4-start-due')!;
      expect(event.timeRange, '08:30 - 09:00');
      expect(event.durationMinutes, 30);
    });

    test('只有截止 + 耗时的任务：块的起点前移，时长仍按用户设定', () async {
      await arrangements.add(Arrangement(
        id: 'p4-due-only',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '交实验预习报告',
        dueAt: DateTime(2026, 11, 16, 17, 0),
        durationMinutes: 60,
        arrangementState: ArrangementState.active,
      ));

      // 块原本画在 16:00-17:00，拖到 18:00 开始。
      expect(calendar.eventById('p4-due-only')!.timeRange, '16:00 - 17:00');
      expect(await arrangements.move('p4-due-only', 18 * 60), isTrue);

      final Arrangement moved = arrangements.byId('p4-due-only')!;
      expect(moved.dueAt, DateTime(2026, 11, 16, 19, 0));
      expect(calendar.eventById('p4-due-only')!.timeRange, '18:00 - 19:00');
      expect(moved.durationMinutes, 60);
    });

    test('没有耗时的单点任务：只移动那个时刻，不凭空补时长', () async {
      await arrangements.add(Arrangement(
        id: 'p4-point',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '23:59 前交作业',
        dueAt: DateTime(2026, 11, 16, 23, 30),
        arrangementState: ArrangementState.active,
      ));

      expect(await arrangements.move('p4-point', 21 * 60), isTrue);

      final Arrangement moved = arrangements.byId('p4-point')!;
      expect(moved.dueAt, DateTime(2026, 11, 16, 21, 0));
      expect(moved.durationMinutes, isNull, reason: '单点事件拖完还是单点');
      expect(calendar.eventById('p4-point')!.endLabel, isEmpty);
    });

    test('已完成的安排拖动后仍是已完成，时间真的变了', () async {
      await arrangements.add(Arrangement(
        id: 'p4-done',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '已做完的事',
        dueAt: DateTime(2026, 11, 16, 14, 0),
        durationMinutes: 45,
        isCompleted: true,
        arrangementState: ArrangementState.active,
      ));

      expect(await arrangements.move('p4-done', 16 * 60), isTrue);

      final Arrangement moved = arrangements.byId('p4-done')!;
      expect(moved.dueAt, DateTime(2026, 11, 16, 16, 45));
      expect(moved.isCompleted, isTrue, reason: '改时间与完成没完成是两条轴');
      expect(calendar.eventById('p4-done')!.isCompleted, isTrue);
    });
  });

  // ---------------------------------------------------------------------------
  // 2. 用户点名的两条日视图安排（种子原样，不改数据）
  // ---------------------------------------------------------------------------

  group('日视图可以调整时间（用户点名）', () {
    testWidgets('拖动「整理高数错题本」：时间变了，完成态与时长不变',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Arrangement before = arrangements.byId('task-009')!;
      expect(before.arrangementTitle, '整理高数错题本');
      expect(before.isCompleted, isTrue);

      // 08:30 → 11:30（3 小时 = 168dp）。11:30 这一段是空的。
      await longPressDragBy(
        tester,
        blockOf('整理高数错题本'),
        const Offset(0, 168),
      );

      final Arrangement after = arrangements.byId('task-009')!;
      expect(after.dueAt, DateTime(2026, 11, 16, 11, 30));
      expect(after.isCompleted, isTrue, reason: '挪一下不能把「已完成」抹掉');
      expect(after.durationMinutes, before.durationMinutes,
          reason: '这条本来就没有耗时，拖完仍然没有');
      expect(after.arrangementType, ArrangementType.task);
      expect(calendar.eventById('task-009')!.startLabel, '11:30');
    });

    testWidgets('拖动「C 语言课程设计选题上报」：时间变了，完成态不变',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(arrangements.byId('task-005')!.isCompleted, isTrue);

      // 10:00 → 12:00（2 小时 = 112dp）。
      await longPressDragBy(
        tester,
        blockOf('C 语言课程设计选题上报'),
        const Offset(0, 112),
      );

      final Arrangement after = arrangements.byId('task-005')!;
      expect(after.dueAt, DateTime(2026, 11, 16, 12, 0));
      expect(after.isCompleted, isTrue);
      expect(calendar.eventById('task-005')!.startLabel, '12:00');
    });
  });

  // ---------------------------------------------------------------------------
  // 3. 周视图拖动（与日视图共用同一套规则）
  // ---------------------------------------------------------------------------

  group('周视图拖动', () {
    testWidgets('周视图同样能拖：一次只挪所指的那一天', (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '周视图');

      // 11/17（周二）09:00-11:20 的英语四级模拟考，往下 56dp = 一小时。
      await longPressDragBy(
        tester,
        blockOf('英语四级模拟考'),
        const Offset(0, 56),
      );

      final Arrangement after = arrangements.byId('exam-002')!;
      expect(after.dueAt, DateTime(2026, 11, 17, 10, 0),
          reason: '周视图的块窄，但拖动规则与日视图完全一样');
      expect(calendar.eventById('exam-002')!.timeRange, '10:00 - 12:20',
          reason: '时长 140 分钟要保持');
      expect(after.dueAt!.day, 17, reason: '拖动只改时刻，不改日期');
    });
  });

  // ---------------------------------------------------------------------------
  // 4. 类型筛选
  // ---------------------------------------------------------------------------

  group('类型筛选', () {
    testWidgets('关掉「考试」：时间轴与列表都不再有考试；再点回来恢复',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      expect(blockOf('高等数学第 3 章随堂测验'), findsOneWidget);

      await tester.tap(find.byWidgetPredicate(
        (Widget w) => w is AppFilterChip && w.label == '考试',
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        tester
            .widgetList<TimeBlock>(find.byType(TimeBlock))
            .any((TimeBlock b) => b.event.type == ArrangementType.exam),
        isFalse,
        reason: '关掉考试之后，时间轴上不该还有考试块',
      );
      expect(
        tester
            .widgetList<ArrangementCard>(find.byType(ArrangementCard))
            .any((ArrangementCard c) =>
                c.arrangement.arrangementType == ArrangementType.exam),
        isFalse,
        reason: '下方列表也要跟着过滤，否则「筛选」只筛了一半',
      );

      await tester.tap(find.byWidgetPredicate(
        (Widget w) => w is AppFilterChip && w.label == '考试',
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(blockOf('高等数学第 3 章随堂测验'), findsOneWidget);
    });

    testWidgets('三类不能全部关掉：点到最后至少留一类', (WidgetTester tester) async {
      await openCalendar(tester);

      for (final String label in <String>['考试', '任务', '个人安排']) {
        await tester.tap(find.byWidgetPredicate(
          (Widget w) => w is AppFilterChip && w.label == label,
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      final int selected = tester
          .widgetList<AppFilterChip>(find.byType(AppFilterChip))
          .where((AppFilterChip c) => c.selected)
          .length;
      expect(selected, 1,
          reason: '全关会得到一片空白，用户会以为数据丢了——现有实现保留最后一类');
      expect(tester.takeException(), isNull);
    });
  });

  // ---------------------------------------------------------------------------
  // 4. 清单 / 日历 / 详情同一份数据
  // ---------------------------------------------------------------------------

  group('三处读同一份数据', () {
    testWidgets('日历拖动后，清单卡片与详情页都显示新时间',
        (WidgetTester tester) async {
      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await longPressDragBy(
        tester,
        blockOf('高等数学第 3 章随堂测验'),
        const Offset(0, 168),
      );

      // 日历下方的卡片读的是同一个 Store。
      final ArrangementCard card = tester
          .widgetList<ArrangementCard>(find.byType(ArrangementCard))
          .firstWhere((ArrangementCard c) => c.arrangement.id == 'exam-001');
      expect(card.arrangement.dueAt, DateTime(2026, 11, 16, 11, 0));

      // 清单投影同样是新时间。
      expect(arrangements.confirmedArrangements
          .firstWhere((Arrangement a) => a.id == 'exam-001')
          .dueAt, DateTime(2026, 11, 16, 11, 0));

      // 详情页按 id 现读，不拿旧快照。
      final Finder detailCard = find.ancestor(
        of: find.text('高等数学第 3 章随堂测验'),
        matching: find.byType(ArrangementCard),
      );
      await tester.ensureVisible(detailCard);
      await tester.pumpAndSettle();
      await tester.tap(detailCard);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('安排详情'), findsOneWidget);
      expect(find.textContaining('11:00'), findsWidgets,
          reason: '详情页显示的还是 08:00 就说明它读的是旧快照');
    });

    test('在清单 / 详情里改时间：日历立刻读到新值（不另存一份）', () async {
      expect(calendar.eventById('exam-003')!.timeRange, '14:00 - 16:00');

      // 详情页保存走的就是这个统一入口。
      expect(
        await arrangements.updateArrangement(
          'exam-003',
          type: ArrangementType.exam,
          title: '线性代数期中考试',
          dueAt: DateTime(2026, 11, 19, 16, 0),
          durationMinutes: 120,
        ),
        isTrue,
      );

      expect(calendar.eventById('exam-003')!.timeRange, '16:00 - 18:00',
          reason: '日历若还停在 14:00，就是自己存了一份列表');
    });
  });

  // ---------------------------------------------------------------------------
  // 5. 项目三批量操作在日历上的表现
  // ---------------------------------------------------------------------------

  group('项目三批量操作与日历', () {
    test('批量完成后：日历显示已完成，时间 / 类型 / 来源都不变', () async {
      // 消息派生安排：先按真实转化流程生成（msg-007 是待处理）。
      final Arrangement? converted = await arrangements.convert(
        'msg-007',
        type: ArrangementType.task,
        title: '交活动策划',
        dueAt: DateTime(2026, 11, 16, 15, 0),
        durationMinutes: 60,
      );
      expect(converted, isNotNull);
      final MessageOrigin? originBefore = arrangements.byId('msg-007')!.origin;
      final String textBefore = arrangements.byId('msg-007')!.originalText;

      final CalendarEvent before = calendar.eventById('msg-007')!;
      expect(before.isCompleted, isFalse);

      await arrangements.completeAll(<String>['msg-007', 'exam-001']);

      final CalendarEvent after = calendar.eventById('msg-007')!;
      expect(after.isCompleted, isTrue);
      expect(after.timeRange, before.timeRange, reason: '批量完成不改时间');
      expect(after.type, before.type, reason: '批量完成不改类型');
      expect(arrangements.byId('msg-007')!.origin?.groupName,
          originBefore?.groupName);
      expect(arrangements.byId('msg-007')!.originalText, textBefore,
          reason: '原消息正文不被批量操作改写');
      expect(calendar.eventById('exam-001')!.isCompleted, isTrue);
    });

    test('批量删除后日历不再显示；从回收站恢复后回到原位', () async {
      final CalendarEvent before = calendar.eventById('exam-003')!;
      expect(before.startLabel, '14:00');

      await arrangements.recycleAll(<String>['exam-003']);

      expect(calendar.eventById('exam-003'), isNull,
          reason: '已删除的安排不能还画在日历上');
      expect(
        arrangements.recycled.any((Arrangement a) => a.id == 'exam-003'),
        isTrue,
      );

      expect(await arrangements.restoreRecycledArrangement('exam-003'), isTrue);

      final CalendarEvent restored = calendar.eventById('exam-003')!;
      expect(restored.timeRange, before.timeRange, reason: '恢复要原样回到原位');
      expect(restored.type, before.type);
    });
  });

  // ---------------------------------------------------------------------------
  // 6. 写库失败
  // ---------------------------------------------------------------------------

  group('写库失败', () {
    testWidgets('拖动后写库失败：提示保存失败、块回原位、没有假成功',
        (WidgetTester tester) async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await repo.save(Arrangement(
        id: 'p4-fail',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.exam,
        arrangementTitle: '会写失败的考试',
        dueAt: DateTime(2026, 11, 16, 8, 0),
        durationMinutes: 110,
        arrangementState: ArrangementState.active,
      ));
      await arrangements.loadFromRepository(repo);
      repo.failWrites = true;

      await openCalendar(tester);
      await switchTo(tester, '日视图');

      final Finder block = blockOf('会写失败的考试');
      final Offset origin = tester.getTopLeft(block);

      await longPressDragBy(tester, block, const Offset(0, 168));

      expect(find.textContaining('本地保存失败'), findsOneWidget,
          reason: '写库失败必须明确告诉用户');
      expect(find.textContaining('已移到'), findsNothing,
          reason: '不能提示已调整成功，而数据库里没有');
      expect(arrangements.byId('p4-fail')!.dueAt, DateTime(2026, 11, 16, 8, 0));
      expect(tester.getTopLeft(block), origin, reason: '数据没变，块就得回到原位');
    });
  });

  // ---------------------------------------------------------------------------
  // 7. 拖动中切走页面
  // ---------------------------------------------------------------------------

  group('拖动中切走页面', () {
    testWidgets('拖到一半切到「我的」再松手：不提交，时间不变',
        (WidgetTester tester) async {
      await openApp(tester);

      await tester.tap(find.byIcon(Icons.event_note_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await switchTo(tester, '日视图');

      final Finder block = blockOf('高等数学第 3 章随堂测验');
      final Offset origin = tester.getTopLeft(block);
      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(block));
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveBy(const Offset(0, 168));
      await tester.pump();
      expect(tester.getTopLeft(block), isNot(origin),
          reason: '块必须真的被拿起来在动，否则这条用例是空转');

      // 第二根手指点底部「我的」：页面切走，但拖动那根手指还按着。
      await tester.tap(find.byIcon(Icons.person_outline_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(arrangements.byId('exam-001')!.dueAt, DateTime(2026, 11, 16, 8, 0),
          reason: '已经离开日历页，松手不能补一次提交');
      expect(find.textContaining('已移到'), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // 8. 消息派生安排 + 附件
  // ---------------------------------------------------------------------------

  group('消息派生安排从日历进详情', () {
    testWidgets('进的是统一详情，附件按同一个安排 id 取，原文与来源不变',
        (WidgetTester tester) async {
      final Arrangement? converted = await arrangements.convert(
        'msg-007',
        type: ArrangementType.task,
        title: '交活动策划',
        dueAt: DateTime(2026, 11, 16, 15, 0),
        durationMinutes: 60,
      );
      expect(converted, isNotNull);

      final FakeAttachmentRepository attachments = FakeAttachmentRepository();
      await attachments.save(AttachmentRecord(
        id: 'p4-att-1',
        arrangementId: 'msg-007',
        fileName: '预算表.png',
        mimeType: 'image/png',
        byteSize: 1234,
        sha256: 'p4-fake',
        storagePath: 'p4-att-1.enc',
        createdAt: DateTime(2026, 11, 16, 9, 0),
      ));
      AttachmentService.attachRuntime(AttachmentService(
        repository: attachments,
        cipher: FakeAttachmentCipher()
          ..keyStatusValue = AttachmentKeyStatus.available,
        // 本组只验「按哪个 id 取附件」，不读文件：详情页的缩略图读取
        // 由 attachment_ui_test 与设备测试覆盖。
        overrideAttachmentsDirectory: Directory('p4-not-used'),
      ));

      final String textBefore = arrangements.byId('msg-007')!.originalText;
      final DateTime receivedBefore = arrangements.byId('msg-007')!.receivedAt!;

      await openCalendar(tester);
      await switchTo(tester, '日视图');

      await tester.tap(blockOf('交活动策划'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('安排详情'), findsOneWidget,
          reason: '日历点开的是三类共用的统一详情页');
      final AttachmentSection section =
          tester.widget<AttachmentSection>(find.byType(AttachmentSection));
      expect(section.arrangementId, 'msg-007',
          reason: '附件区必须拿到这条安排自己的 id，否则看不到从消息带来的图');

      expect(find.textContaining('记得带上预算表'), findsOneWidget,
          reason: '原消息正文要能读到');
      expect(arrangements.byId('msg-007')!.originalText, textBefore);
      expect(arrangements.byId('msg-007')!.receivedAt, receivedBefore);
      expect(arrangements.byId('msg-007')!.origin?.groupName, '社团部长群');
      expect(attachments.rows.single.arrangementId, 'msg-007');
    });
  });
}
