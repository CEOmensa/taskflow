import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';

import 'support/fake_arrangement_repository.dart';

/// V2.9.9 验收边界：编辑面板**打开期间**发生的其它写入。
///
/// V2.9.8 只保护了「保存之后」的改动：撤销拿保存后的快照做乐观锁。
/// 但「编辑前快照」是在打开面板时取到的，面板还开着时，别的入口可能
/// 已经完成 / 回收消息 / 改时间 / 改名称。此时：
/// - 保存若用面板打开时的整条记录去写，会覆盖刚发生的完成态等字段；
/// - 即使保存没覆盖，撤销把旧快照整条写回，也会把这些字段倒回去。
///
/// 这里用可卡住事务的 [GatedArrangementRepository] 固定写入顺序，分别断言
/// **保存时**和**撤销时**是否覆盖了较新的业务状态。测试先于修复提交，
/// 修复前应失败，修复后应全绿。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 25, 10, 0);
  late GatedArrangementRepository repo;

  setUp(() async {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    repo = GatedArrangementRepository();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    AttachmentService.detachRuntimeForTest();
    await store.loadFromRepository(
      repo,
      seedIfEmpty: ArrangementStore.buildInitialSeed(),
    );
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    store.detachRepositoryForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    AttachmentService.detachRuntimeForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 500));
  }

  Finder undoAction() => find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('撤销'),
      );

  /// 把页面放到一个只有「open-edit」按钮的壳里，点开编辑面板。
  Future<void> openEdit(
    WidgetTester tester,
    Future<void> Function(BuildContext context) open,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open-edit'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open-edit'));
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
  }

  Future<void> fillAndSave(
    WidgetTester tester,
    String title, {
    bool pumpAfter = true,
  }) async {
    final Finder nameField = find
        .descendant(
          of: find.byType(QuickAddSheet),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(nameField, title);
    await tester.pump();
    final Finder saveButton = find.text('保存修改');
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    if (pumpAfter) {
      await settle(tester);
    }
  }

  // ---------------------------------------------------------------------------
  // 1. 核心场景：面板打开期间标记完成，保存再撤销
  // ---------------------------------------------------------------------------
  testWidgets('面板打开期间完成态被另一入口改动：保存与撤销都不能把它改回去',
      (WidgetTester tester) async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '面板打开前的标题',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    final TaskItem openSnapshot = DemoTaskStore.instance.byId(created.id)!;
    expect(openSnapshot.isCompleted, isFalse);

    await openEdit(tester, (BuildContext context) => openEditTask(context, openSnapshot));

    // 可控顺序：把「另一入口标记完成」卡在事务闸门上；此时面板还开着。
    final Completer<void> gate = Completer<void>();
    repo.gate = gate;
    final Future<bool> toggling = store.toggle(created.id);
    await tester.pump();
    expect(store.byId(created.id)!.isCompleted, isFalse,
        reason: '闸门放行前完成态还没提交');

    // 面板里只改名称，然后保存；保存排在标记完成之后进同一条写队列。
    await fillAndSave(tester, '面板里改的标题', pumpAfter: false);
    repo.gate = null;
    gate.complete();
    await toggling;
    await settle(tester);

    // 第一道断言：保存本身不能覆盖刚发生的完成态。
    expect(store.byId(created.id)!.isCompleted, isTrue,
        reason: '编辑期间发生的完成态不能在保存时被旧快照覆盖');
    expect(find.textContaining('本次保存没有生效'), findsOneWidget,
        reason: '保存期间发现冲突要明确提示，不能静默写入旧值');

    // 第二道断言：即使保存成功，撤销也不能再倒回面板打开时的状态。
    if (undoAction().evaluate().toList().isNotEmpty) {
      await tester.tap(undoAction());
      await settle(tester);
    }
    expect(store.byId(created.id)!.isCompleted, isTrue,
        reason: '撤销不能把编辑期间发生的完成态改回去');
    expect(store.byId(created.id)!.displayTitle, '面板打开前的标题',
        reason: '保存被拒绝时表单内容不落库，原内容保持最新');
    expect(undoAction(), findsNothing,
        reason: '没保存成功就不能给撤销入口');
  });

  // ---------------------------------------------------------------------------
  // 2. 关联消息状态：面板打开期间进回收站
  // ---------------------------------------------------------------------------
  testWidgets('面板打开期间关联消息进回收站：保存与撤销都不能恢复旧消息状态',
      (WidgetTester tester) async {
    final Arrangement? converted = await store.convert(
      'msg-002',
      type: ArrangementType.task,
      title: '消息转来的原任务',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    expect(converted, isNotNull);
    final Arrangement before = store.byId(converted!.id)!;
    final String messageId = converted.messageId!;

    await openEdit(
      tester,
      (BuildContext context) => openEditArrangement(context, before),
    );
    expect(await store.moveToRecycle(messageId), isTrue);
    expect(store.byId(before.id)!.messageState, MessageState.recycle);

    await fillAndSave(tester, '面板里改的标题');

    expect(store.byId(before.id)!.messageState, MessageState.recycle,
        reason: '保存不能把编辑期间进回收站的消息恢复');
    expect(find.textContaining('本次保存没有生效'), findsOneWidget,
        reason: '编辑期间发现冲突要明确提示');

    if (undoAction().evaluate().toList().isNotEmpty) {
      await tester.tap(undoAction());
      await settle(tester);
    }
    expect(store.byId(before.id)!.messageState, MessageState.recycle,
        reason: '撤销不能把已进回收站的消息重新挂回');
  });

  // ---------------------------------------------------------------------------
  // 3. 编辑期间时间被别的入口改掉
  // ---------------------------------------------------------------------------
  testWidgets('面板打开期间时间被另一入口改动：保存不能把时间改回旧值',
      (WidgetTester tester) async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.personal,
      title: '时间边界原始标题',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    final Arrangement before = store.byId(created.id)!;

    await openEdit(
      tester,
      (BuildContext context) => openEditArrangement(context, before),
    );
    expect(await store.move(before.id, 18 * 60), isTrue);
    final DateTime newerDue = store.byId(before.id)!.dueAt!;
    expect(newerDue, isNot(before.dueAt));

    await fillAndSave(tester, '面板里改的标题');

    expect(store.byId(before.id)!.dueAt, newerDue,
        reason: '面板打开期间改过的时间不能被旧表单覆盖');
    expect(find.textContaining('本次保存没有生效'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // 4. 编辑期间名称被别的入口改掉
  // ---------------------------------------------------------------------------
  testWidgets('面板打开期间名称被另一入口改动：保存不能把名称改回旧值',
      (WidgetTester tester) async {
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.personal,
      title: '名称边界原始标题',
      dueAt: DateTime(2026, 11, 26, 9),
    );
    final Arrangement before = store.byId(created.id)!;

    await openEdit(
      tester,
      (BuildContext context) => openEditArrangement(context, before),
    );
    expect(
      await store.updateArrangement(
        before.id,
        type: ArrangementType.personal,
        title: '另一入口改的标题',
        dueAt: before.dueAt,
        note: before.note,
      ),
      isTrue,
    );

    await fillAndSave(tester, '面板里改的标题');

    expect(store.byId(before.id)!.displayTitle, '另一入口改的标题',
        reason: '面板打开期间改过的名称不能被旧表单覆盖');
    expect(find.textContaining('本次保存没有生效'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // 5. 保存期基线 / 撤销期基线是两层不同的判断
  // ---------------------------------------------------------------------------
  group('两层基线区分', () {
    Future<Arrangement> newTask(String title) => store.createArrangement(
          type: ArrangementType.task,
          title: title,
          dueAt: DateTime(2026, 11, 26, 9),
        );

    test('保存期冲突：旧基线被拒绝，内存与库都不变', () async {
      final Arrangement created = await newTask('保存基线用');
      final Arrangement baseline = store.byId(created.id)!;
      // 面板打开期间，另一入口完成了它。
      expect(await store.toggle(created.id), isTrue);
      final Arrangement newer = store.byId(created.id)!;
      final int commits = repo.commits;

      final EditSaveResult result = await store.saveArrangementEdit(
        created.id,
        expected: baseline,
        type: ArrangementType.task,
        title: '旧面板的标题',
        dueAt: baseline.dueAt,
        note: '旧面板的备注',
      );

      expect(result, EditSaveResult.conflict);
      expect(store.byId(created.id)!.arrangementTitle, newer.arrangementTitle);
      expect(store.byId(created.id)!.isCompleted, isTrue);
      expect(repo.rows[created.id]!.isCompleted, isTrue);
      expect(repo.commits, commits, reason: '冲突不能产生任何写入');
    });

    test('保存无冲突、保存后又改动：撤销才冲突，较新值不被覆盖', () async {
      final Arrangement created = await newTask('两层基线用');
      final Arrangement baseline = store.byId(created.id)!;
      expect(
        await store.saveArrangementEdit(
          created.id,
          expected: baseline,
          type: ArrangementType.task,
          title: '这次编辑的标题',
          dueAt: baseline.dueAt,
          note: '这次编辑的备注',
        ),
        EditSaveResult.saved,
      );
      final Arrangement saved = store.byId(created.id)!;
      expect(saved.arrangementTitle, '这次编辑的标题');

      // 保存之后又发生改动：这次由撤销期的基线来挡。
      expect(await store.toggle(created.id), isTrue);
      expect(await store.undoEdit(before: baseline, saved: saved),
          UndoResult.conflict);
      final Arrangement current = store.byId(created.id)!;
      expect(current.isCompleted, isTrue);
      expect(current.arrangementTitle, '这次编辑的标题');
    });

    test('保存成功且期间无改动：撤销仍按整条快照恢复', () async {
      final Arrangement created = await newTask('可撤销用');
      final Arrangement baseline = store.byId(created.id)!;
      expect(
        await store.saveArrangementEdit(
          created.id,
          expected: baseline,
          type: ArrangementType.task,
          title: '可撤销的新标题',
          dueAt: baseline.dueAt,
          note: '可撤销的备注',
        ),
        EditSaveResult.saved,
      );
      final Arrangement saved = store.byId(created.id)!;

      expect(await store.undoEdit(before: baseline, saved: saved),
          UndoResult.done);
      expect(store.byId(created.id)!.arrangementTitle, baseline.arrangementTitle);
      expect(store.byId(created.id)!.note, baseline.note);
      expect(store.all.where((Arrangement a) => a.id == created.id).length, 1);
    });

    test('保存写库失败：抛异常且内存与库都不出现半成功', () async {
      final Arrangement created = await newTask('写失败用');
      final Arrangement baseline = store.byId(created.id)!;
      final Map<String, Arrangement> rows =
          Map<String, Arrangement>.of(repo.rows);

      repo.failWrites = true;
      expect(
        () => store.saveArrangementEdit(
          created.id,
          expected: baseline,
          type: ArrangementType.task,
          title: '不该落库的标题',
          dueAt: baseline.dueAt,
        ),
        throwsA(isA<LocalWriteException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(store.byId(created.id)!.arrangementTitle, baseline.arrangementTitle);
      expect(repo.rows, equals(rows));
    });
  });
}
