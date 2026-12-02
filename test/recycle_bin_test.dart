import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/profile/presentation/profile_page.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/recycle/presentation/recycle_bin_page.dart';
import 'package:taskflow/features/recycle/presentation/widgets/recycle_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/navigation/navigation_config.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';

/// V2.7 B2：回收站。
///
/// 这一组同时看数据和界面，因为回收站的契约有一半在界面（紧凑卡片、
/// 二次确认、恢复表单）一半在数据（7 天、倒序、不连坐）。
///
/// 时间全部注入 [AppClock]：`remainingDays` 与实际时钟无关，
/// 否则「还剩 4 天」这种断言第二天就红了。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 19, 10);

  setUp(() {
    AppClock.use(() => fixedNow);
    store.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    store.resetForTest();
  });

  /// 打开回收站页面。默认给一个普通手机尺寸。
  Future<void> openRecycle(
    WidgetTester tester, {
    bool dark = false,
    double textScale = 1.0,
    Size size = const Size(412, 915),
  }) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = size * 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(dark ? Brightness.dark : Brightness.light),
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const RecycleBinPage(),
        ),
      ),
    );
    // 首帧之后才跑过期清理，需要再 pump 两次。
    await tester.pump();
    await tester.pumpAndSettle();
  }

  /// 打开第一条回收站记录的详情面板。
  ///
  /// 按类型点而不是按标题：从未转过安排的消息**没有标题**
  /// （卡片上写「（无名称）」），按文字点会找不到。
  Future<void> openFirstDetail(WidgetTester tester) async {
    await tester.tap(find.byType(RecycleCard).first);
    await tester.pumpAndSettle();
  }

  /// 按标题点开某一条（标题确定的场景用）。
  Future<void> openDetailOf(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  // ---------------------------------------------------------------------------
  // ① 排序与剩余天数
  // ---------------------------------------------------------------------------

  test('回收站按删除时间从晚到早排列', () async {
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 6)));
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(hours: 1)));
    await store.moveToRecycle('msg-004', now: fixedNow.subtract(const Duration(days: 2)));

    final List<String?> order =
        store.recycled.map((Arrangement a) => a.messageId).toList();
    expect(order, <String>['msg-002', 'msg-004', 'msg-001'],
        reason: '最新删除的在最上面');
  });

  testWidgets('卡片显示正确的剩余天数', (WidgetTester tester) async {
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 3)));
    await openRecycle(tester);

    // 7 天保留期 - 已过 3 天 = 还剩 4 天
    expect(find.text('还剩 4 天'), findsOneWidget);
    expect(find.byType(RecycleCard), findsOneWidget);
  });

  testWidgets('卡片只显示一行辅助信息，不铺原消息长正文',
      (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    final Arrangement item = store.recycled.single;
    // 原文一定不在卡片上（它只在详情里出现）。
    expect(find.text(item.originalText), findsNothing,
        reason: '卡片不显示长正文，点击后才进详情');
    // 类型、删除时间、来源都要在。
    expect(find.textContaining('删除'), findsWidgets);
    expect(find.textContaining('还剩 6 天'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // ② 7 天清理
  // ---------------------------------------------------------------------------

  test('超过 7 天的清掉，未满 7 天的不动', () async {
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 7)));
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 6, hours: 23)));

    final int removed = await store.purgeExpired(now: fixedNow);

    expect(removed, 1);
    expect(store.byMessageId('msg-001'), isNull, reason: '整 7 天就该清');
    expect(store.byMessageId('msg-002'), isNotNull, reason: '差 1 小时不满 7 天，不能清');
  });

  testWidgets('进入回收站时自动清理过期记录，并如实提示',
      (WidgetTester tester) async {
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 8)));
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));

    await openRecycle(tester);

    expect(store.byMessageId('msg-001'), isNull);
    expect(find.byType(RecycleCard), findsOneWidget, reason: '只剩未过期的那条');
    expect(find.textContaining('已自动清理 1 条'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // ③ 永久删除
  // ---------------------------------------------------------------------------

  testWidgets('永久删除必须先二次确认；取消后数据一点没变',
      (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    await openFirstDetail(tester);
    await tester.tap(find.widgetWithText(SecondaryButton, '永久删除'));
    await tester.pumpAndSettle();

    // 二次确认：标题写明后果
    expect(find.text('永久删除这条消息？'), findsOneWidget);
    expect(find.textContaining('无法恢复'), findsWidgets);

    // 取消 → 什么都没发生
    await tester.tap(find.widgetWithText(SecondaryButton, '取消'));
    await tester.pumpAndSettle();

    expect(store.byMessageId('msg-002'), isNotNull, reason: '取消不能删');
    expect(store.byMessageId('msg-002')!.messageState, MessageState.recycle);
    expect(find.byType(RecycleCard), findsOneWidget, reason: '卡片还在');
  });

  testWidgets('确认永久删除后记录消失', (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    await openFirstDetail(tester);
    await tester.tap(find.widgetWithText(SecondaryButton, '永久删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PrimaryButton, '永久删除'));
    await tester.pumpAndSettle();

    expect(store.byMessageId('msg-002'), isNull);
    expect(find.byType(RecycleCard), findsNothing);
    expect(find.text('回收站是空的'), findsOneWidget);
  });

  test('永久删除挂着有效安排的消息：安排保留，转成没有来源的普通安排', () async {
    // 先转成安排，再删消息（安排保持 active）
    await store.convert('msg-002',
        type: ArrangementType.task, title: '会被保留的安排');
    await store.moveToRecycle('msg-002', now: fixedNow);

    expect(store.byMessageId('msg-002')!.arrangementState, ArrangementState.active);

    await store.purgeMessage('msg-002');

    final Arrangement? kept =
        store.arrangements.where((Arrangement a) => a.arrangementTitle == '会被保留的安排').firstOrNull;
    expect(kept, isNotNull, reason: '删消息不得连带删安排');
    expect(kept!.messageId, isNull, reason: '变成没有来源的普通安排');
    expect(kept.originalText, isEmpty, reason: '原文跟着消息一起走');
    expect(store.byMessageId('msg-002'), isNull);
    // 清单里还能看到它
    expect(DemoTaskStore.instance.items.any((TaskItem t) => t.id == kept.id), isTrue);
  });

  // ---------------------------------------------------------------------------
  // ④ 恢复到清单
  // ---------------------------------------------------------------------------

  testWidgets('从未生成过安排的消息：恢复时打开安排设置，可以改类型和名称',
      (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    await openFirstDetail(tester);
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复到清单'));
    await tester.pumpAndSettle();

    expect(find.byType(QuickAddSheet), findsOneWidget, reason: '要打开安排设置界面');
    // 三类标签都在
    expect(find.text('考试'), findsWidgets);
    expect(find.text('任务'), findsWidgets);
    expect(find.text('个人安排'), findsWidgets);

    // 改名称 + 选「考试」
    await tester.enterText(find.byType(TextField).first, '恢复出来的考试');
    await tester.tap(find.text('考试').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复'));
    await tester.pumpAndSettle();

    final Arrangement after = store.byMessageId('msg-002')!;
    expect(after.messageState, MessageState.processed, reason: '离开回收站');
    expect(after.arrangementState, ArrangementState.active);
    expect(after.arrangementType, ArrangementType.exam);
    expect(after.arrangementTitle, '恢复出来的考试');
    expect(after.deletedAt, isNull);
  });

  test('安排已删除的消息：恢复后仍只有一条 active 安排，且复用原记录', () async {
    // 种子里的 msg-003 就是 processed + deleted（标了已转化、任务已不存在）
    final Arrangement before = store.byMessageId('msg-003')!;
    expect(before.arrangementState, ArrangementState.deleted);
    final int total = store.all.length;

    await store.moveToRecycle('msg-003', now: fixedNow);
    final Arrangement? restored = await store.restoreFromRecycle(
      'msg-003',
      type: ArrangementType.task,
      title: '恢复的安排',
    );

    expect(restored, isNotNull);
    expect(store.all.length, total, reason: '恢复不是新建记录');
    expect(
      store.arrangements.where((Arrangement a) => a.messageId == 'msg-003'),
      hasLength(1),
      reason: '不能出现第二条',
    );
  });

  testWidgets('已经挂着有效安排的消息：恢复不打开表单，也不建第二条',
      (WidgetTester tester) async {
    await store.convert('msg-002',
        type: ArrangementType.task, title: '原本就有的安排');
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    await openDetailOf(tester, '原本就有的安排');
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复到清单'));
    await tester.pumpAndSettle();

    expect(find.byType(QuickAddSheet), findsNothing,
        reason: '已有安排时不该再让人填一遍改不了的表单');
    expect(find.textContaining('沿用原来的安排'), findsOneWidget);

    final List<Arrangement> actives = store.arrangements
        .where((Arrangement a) => a.messageId == 'msg-002')
        .toList();
    expect(actives, hasLength(1), reason: '同一条消息只能有一条 active 安排');
    expect(actives.single.arrangementTitle, '原本就有的安排');
    expect(store.byMessageId('msg-002')!.messageState, MessageState.processed);
  });

  testWidgets('恢复之后：清单里立刻能看到这条安排', (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    await openFirstDetail(tester);
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复到清单'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '恢复后进清单');
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复'));
    await tester.pumpAndSettle();

    expect(
      DemoTaskStore.instance.items.any((TaskItem t) => t.title == '恢复后进清单'),
      isTrue,
      reason: '清单读的就是中央 Store，恢复后立刻出现',
    );
  });

  // ---------------------------------------------------------------------------
  // ⑤ 域隔离与入口
  // ---------------------------------------------------------------------------

  test('回收站消息不出现在待处理或已处理列表', () async {
    await store.moveToRecycle('msg-001', now: fixedNow); // 原待处理
    await store.moveToRecycle('msg-005', now: fixedNow); // 原已处理

    final Set<String> visible =
        DemoInboxStore.instance.items.map((InboxMessage m) => m.id).toSet();
    expect(visible.contains('msg-001'), isFalse);
    expect(visible.contains('msg-005'), isFalse);
    expect(store.pendingMessages.any((Arrangement a) => a.messageId == 'msg-001'),
        isFalse);
    expect(store.processedMessages.any((Arrangement a) => a.messageId == 'msg-005'),
        isFalse);
  });

  test('消息页删除入口只收消息；手动安排走清单删除入口进回收站', () async {
    final TaskItem created = (await DemoTaskStore.instance.add(
      const TaskItem(id: 'task-b2-manual', title: '手动安排'),
    ))!;

    // 消息页的「删除消息」与「从清单删安排」是两件事，不能混用。
    expect(await store.moveToRecycle(created.id), isFalse,
        reason: '手动安排没有消息来源，不能从消息页删');
    expect(store.recycled, isEmpty);
    expect(store.byId(created.id), isNotNull);

    // V2.11：从清单删除时三类安排一视同仁。
    expect(await store.recycleArrangementSnapshot(created.id), isNotNull);
    expect(store.recycled, hasLength(1));
    expect(store.recycled.single.recycleSource, RecycleSource.checklist);
  });

  test('「我的」页显示回收站真实条数', () async {
    expect(store.recycledCount, 0);
    await store.moveToRecycle('msg-001', now: fixedNow);
    await store.moveToRecycle('msg-002', now: fixedNow);
    expect(store.recycledCount, 2);
  });

  testWidgets('从「我的」点回收站能进到回收站页面', (WidgetTester tester) async {
    await store.moveToRecycle('msg-001', now: fixedNow);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const ProfilePage(),
        // 「我的」页里的回收站入口走 Navigator.pushNamed('/profile/recycle')，
        // 这里补上同一条路由，好断言点进去的是**真回收站页面**。
        routes: <String, WidgetBuilder>{
          AppRoutes.recycleBin: (BuildContext context) => const RecycleBinPage(),
        },
      ),
    );
    await tester.pumpAndSettle();

    // 2026-12-02：回收站入口从「数据管理」宫格挪到「基础」分组的独立项。
    // 宫格撤了，所以「回收站 1 条」这个数字不再显示在「我的」页——
    // 这是**契约变化**（入口位置与展示），回收站页面本身一个字没动。
    await tester.scrollUntilVisible(
      find.text('回收站'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('回收站'));
    await tester.pumpAndSettle();

    // 进的是回收站页面本身，不是占位页。
    expect(find.byType(RecycleBinPage), findsOneWidget);
    expect(
      find.textContaining('该功能将在后续版本开放'),
      findsNothing,
      reason: '回收站是已实现的功能，点进去必须是真页面',
    );
  });

  // ---------------------------------------------------------------------------
  // ⑥ 密度：小屏 / 深色 / 1.35 倍字体
  // ---------------------------------------------------------------------------

  testWidgets('小屏 + 深色 + 1.35 倍字体：卡片不溢出、不裁字',
      (WidgetTester tester) async {
    // 三条不同长度的标题，最长的那条会占满两行
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(hours: 2)));
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 1)));
    await store.moveToRecycle('msg-009', now: fixedNow.subtract(const Duration(days: 5)));

    await openRecycle(
      tester,
      dark: true,
      textScale: 1.35,
      size: const Size(360, 640),
    );

    expect(tester.takeException(), isNull, reason: '不允许 RenderFlex overflow');
    expect(find.byType(RecycleCard), findsNWidgets(3));

    // 1.35 倍下卡片必然比 64dp 高，但不能高到「一屏只剩一巴掌」
    final double height =
        tester.getSize(find.byType(RecycleCard).first).height;
    expect(height, greaterThanOrEqualTo(64));
    expect(height, lessThanOrEqualTo(110),
        reason: '放大字体允许变高，但不能失控');
  });

  testWidgets('普通字号下卡片高度在 64–72dp，单屏能放 6 条以上',
      (WidgetTester tester) async {
    // 制造 8 条，验证密度
    const List<String> ids = <String>[
      'msg-001', 'msg-002', 'msg-004', 'msg-005',
      'msg-006', 'msg-008', 'msg-009', 'msg-010',
    ];
    for (final String id in ids) {
      await store.moveToRecycle(id, now: fixedNow);
    }

    await openRecycle(tester);
    final Size card = tester.getSize(find.byType(RecycleCard).first);
    expect(card.height, greaterThanOrEqualTo(64));
    expect(card.height, lessThanOrEqualTo(72),
        reason: '单行标题时卡片要落在 64–72dp 区间');

    final int visible = find.byType(RecycleCard).evaluate().length;
    expect(visible, greaterThanOrEqualTo(6),
        reason: '单屏至少 6 条，这是密度的验收线');
  });

  // ---------------------------------------------------------------------------
  // ⑦ 标题与类型：不猜、不虚构（B2 验收补丁）
  // ---------------------------------------------------------------------------

  testWidgets('未生成安排的回收站消息：卡片显示消息摘要，不显示「（无名称）」',
      (WidgetTester tester) async {
    await store.moveToRecycle('msg-002', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    final Arrangement item = store.recycled.single;
    expect(item.arrangementTitle, isNull, reason: '它确实没有安排，所以也没有安排名');
    expect(item.messageSummary, isNotEmpty);

    expect(find.text(item.messageSummary), findsOneWidget,
        reason: '没有安排名时用消息摘要顶上，用户才看得出这是哪条消息');
    expect(find.text('（无名称）'), findsNothing);
  });

  testWidgets('未设置类型的回收站消息：卡片不虚构「个人安排」',
      (WidgetTester tester) async {
    // msg-001 是 pending + none：从未生成过安排，arrangementType 一定是空
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);

    expect(store.recycled.single.arrangementType, isNull);
    expect(find.textContaining('个人安排'), findsNothing,
        reason: '没有类型就不显示类型，不能替用户默认成个人安排');
    expect(find.text('考试'), findsNothing);
    expect(find.text('任务'), findsNothing);

    // 但辅助行不能因此塌掉：剩下两段（删除时间、来源）照旧。
    expect(find.textContaining('删除'), findsWidgets);
    expect(find.textContaining('还剩'), findsOneWidget);
  });

  testWidgets('已设置类型的回收站消息：只显示考试 / 任务 / 个人安排三者之一',
      (WidgetTester tester) async {
    await store.convert('msg-002', type: ArrangementType.exam, title: '高数期末');
    await store.convert('msg-007', type: ArrangementType.task, title: '策划稿');
    await store.convert('msg-004', type: ArrangementType.personal, title: '体检');
    for (final String id in <String>['msg-002', 'msg-007', 'msg-004']) {
      await store.moveToRecycle(id, now: fixedNow.subtract(const Duration(days: 1)));
    }
    await openRecycle(tester);

    expect(find.byType(RecycleCard), findsNWidgets(3));
    // 标题里刻意不带类型字样（高数期末 / 策划稿 / 体检），
    // 这样命中「考试」的只可能是辅助行里的类型标签。
    expect(find.textContaining('考试'), findsOneWidget);
    expect(find.textContaining('任务'), findsOneWidget);
    expect(find.textContaining('个人安排'), findsOneWidget);
  });

  test('标题取值链：安排名 → 摘要 → 原文首行 → （无名称）', () async {
    // ① 有安排名：用安排名，摘要不抢
    final Arrangement withTitle = (await store.convert('msg-002',
        type: ArrangementType.task, title: '安排名优先'))!;
    expect(withTitle.suggestedTitle, '安排名优先');
    expect(withTitle.displayTitle, '安排名优先');

    // ② 没有安排名：用摘要
    final Arrangement pending = store.byMessageId('msg-007')!;
    expect(pending.arrangementTitle, isNull);
    expect(pending.suggestedTitle, pending.messageSummary);

    // ③ 摘要也空：退到原文首个非空行，超 20 字截断
    final Arrangement noSummary = Arrangement(
      id: 'x-1',
      originalText: '\n\n第一行有字\n第二行不该被用到',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
    );
    expect(noSummary.suggestedTitle, '第一行有字');

    final Arrangement longLine = Arrangement(
      id: 'x-2',
      originalText: '一二三四五六七八九十一二三四五六七八九十一二三四五',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
    );
    expect(longLine.suggestedTitle, '一二三四五六七八九十一二三四五六七八九十…',
        reason: '前 20 个字符 + 省略号');

    // ④ 全都空：这时才写「（无名称）」
    const Arrangement empty = Arrangement(
      id: 'x-3',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
    );
    expect(empty.suggestedTitle, isEmpty, reason: '数据层不产出占位文案');
    expect(empty.displayTitle, '（无名称）');
  });

  // ---------------------------------------------------------------------------
  // ⑧ 撤销删除：守住「同一消息不能出现两条记录」
  // ---------------------------------------------------------------------------

  test('撤销删除：记录数不增、复用原 id、deletedAt 清空、状态完整回滚', () async {
    const String id = 'msg-002';
    final Arrangement before = store.byMessageId(id)!;
    final int total = store.all.length;
    expect(before.messageState, MessageState.pending);

    expect(await store.moveToRecycle(id, now: fixedNow), isTrue);
    final Arrangement recycled = store.byMessageId(id)!;
    expect(recycled.messageState, MessageState.recycle);
    expect(recycled.deletedAt, isNotNull);
    expect(store.all.length, total, reason: '删除只是改状态，不新增也不删除记录');

    expect(await store.undoRecycle(id), isTrue);
    final Arrangement after = store.byMessageId(id)!;

    expect(store.all.length, total, reason: '撤销不能新增记录');
    expect(after.id, before.id, reason: '撤销用的是原来那条记录');
    expect(
      // 用 all（不是 arrangements）：arrangements 只返回 active，
      // 而我们守的是「库里这一条 messageId 只有一行」，与状态无关。
      store.all.where((Arrangement a) => a.messageId == id),
      hasLength(1),
      reason: '一个 messageId 永远只能有一条记录',
    );
    expect(after.deletedAt, isNull, reason: 'deletedAt 必须被清空');
    expect(after.messageState, before.messageState);
    expect(after.arrangementState, before.arrangementState);
  });

  test('撤销删除：挂着有效安排的消息回到「已处理 + 有效安排」', () async {
    const String id = 'msg-002';
    await store.convert(id, type: ArrangementType.task, title: '撤销前就有的安排');
    final int total = store.all.length;

    await store.moveToRecycle(id, now: fixedNow);
    expect(store.byMessageId(id)!.arrangementState, ArrangementState.active,
        reason: '删除消息不动安排');

    expect(await store.undoRecycle(id), isTrue);
    final Arrangement after = store.byMessageId(id)!;
    expect(store.all.length, total);
    expect(after.messageState, MessageState.processed);
    expect(after.arrangementState, ArrangementState.active);
    expect(after.arrangementTitle, '撤销前就有的安排');
    expect(after.deletedAt, isNull);
  });

  testWidgets('回收站里点「恢复到清单」不会因为类型为空而写出「个人安排」',
      (WidgetTester tester) async {
    // 这条守的是「恢复路径也不许猜类型」：表单默认值可以改，
    // 但用户什么都没动就点确认时，落库的必须是他看到的那一个。
    await store.moveToRecycle('msg-001', now: fixedNow.subtract(const Duration(days: 1)));
    await openRecycle(tester);
    await openFirstDetail(tester);
    await tester.tap(find.widgetWithText(PrimaryButton, '恢复到清单'));
    await tester.pumpAndSettle();

    // 表单里不预选「个人安排」：从未生成过安排的消息默认落到「任务」。
    final QuickAddSheet sheet = tester.widget<QuickAddSheet>(
      find.byType(QuickAddSheet),
    );
    expect(sheet.initialKind, isNot(QuickAddKind.personal));
  });
}
