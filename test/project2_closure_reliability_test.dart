import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/constants/app_strings.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/arrangement_detail_page.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/navigation/navigation_config.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';

import 'support/fake_arrangement_repository.dart';

/// 项目二「必要修复与内部测试收口」的针对性回归。
///
/// 覆盖用户点名的四类场景：**成功 / 数据库写入失败 / 重复点击 / 页面生命周期变化**，
/// 对象是所有「撤销」入口（新建撤销、任务编辑撤销、安排编辑撤销共用
/// `_UndoRunner`）与所有「打开单条安排」的入口（含 AI 助手）。
///
/// 另外补 R1 的风险优先核对：全自动一次转 6 条消息，不再只看总数，
/// 而是用 `messageId` 这个稳定身份逐条核对类型 / 标题 / 时间 / 唯一性。
/// 这些是 [员] 执行的自动化测试，不是验收方独立复现，也不替代物理真机。
class GatedArrangementRepository extends FailingArrangementRepository {
  /// 非 null 时，所有事务先停在这个闸门上，用来确定性地观察
  /// 「写入还没完成」这一瞬间的界面状态（避免靠 sleep 猜时序）。
  Completer<void>? gate;

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    final Completer<void>? pending = gate;
    if (pending != null) {
      await pending.future;
    }
    return super.runInTransaction<T>(action);
  }
}

ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 24, 10, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    store.detachRepositoryForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    AttachmentService.detachRuntimeForTest();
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

  /// 固定几帧推进：不用 `pumpAndSettle`，因为在途写入会让卡片一直转圈。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump(const Duration(milliseconds: 250));
  }

  /// 提示条替换（旧条退出 + 新条入场）期间会短暂 IgnorePointer，
  /// 再推进几帧等到新条可点，避免 tap 打在背后的页面上。
  Future<void> settleSnackBar(WidgetTester tester) async {
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> pumpApp(
    WidgetTester tester,
    GatedArrangementRepository repository,
  ) async {
    await store.loadFromRepository(
      repository,
      seedIfEmpty: ArrangementStore.buildInitialSeed(),
    );
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  /// 走真实 FAB → 面板 → 主按钮，提交一条任务，只泵一帧（写入可能仍在途）。
  Future<void> submitQuickAdd(WidgetTester tester, String title) async {
    // 清单页的快速输入栏也用 `add_rounded`，按 key 点全局 FAB；
    // 面板背后的清单页还有输入框，输入必须限定在面板内。
    await tester.tap(find.byKey(const Key('quick-add-fab')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first,
      title,
    );
    await tester.pump();
    final Finder button = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.text('加入任务列表'),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
  }

  Finder undoAction() => find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('撤销'),
      );

  /// 按 action 控件本身定位（而不是它内部的 Text），点击才落在可命中区域。
  Finder retryAction() => find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(SnackBarAction),
      );

  bool hasTitle(String title) => store.all
      .any((Arrangement a) => a.isActive && a.displayTitle == title);

  // ---------------------------------------------------------------------------
  // 一、撤销入口：成功 / 写库失败 / 重复点击 / 页面生命周期
  // ---------------------------------------------------------------------------

  group('撤销入口四类场景', () {
    testWidgets('新建：写入完成前不给成功反馈，完成后才提示并可撤销',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      final int before = DemoTaskStore.instance.total;

      repository.gate = Completer<void>();
      await submitQuickAdd(tester, '等落库再提示');
      expect(find.textContaining('已保存到本机'), findsNothing,
          reason: '落库还没完成，不能说「已保存到本机」');
      expect(undoAction(), findsNothing, reason: '没写入成功就不该给撤销入口');
      expect(DemoTaskStore.instance.total, before);

      repository.gate!.complete();
      await settle(tester);
      expect(DemoTaskStore.instance.total, before + 1);
      expect(find.textContaining('已保存到本机'), findsOneWidget);
      expect(undoAction(), findsOneWidget);
      expect(store.hasPendingWrites, isFalse);
    });

    testWidgets('新建写库失败：不弹成功、明确提示、数据不变、在途清干净',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      repository.failWrites = true;
      final int before = DemoTaskStore.instance.total;

      await submitQuickAdd(tester, '写不进去的任务');
      await settle(tester);

      expect(find.textContaining('已保存到本机'), findsNothing);
      expect(undoAction(), findsNothing);
      expect(find.text(AppStrings.writeFailed), findsOneWidget);
      expect(DemoTaskStore.instance.total, before);
      expect(hasTitle('写不进去的任务'), isFalse);
      expect(store.hasPendingWrites, isFalse,
          reason: '失败也必须摘掉在途标记，否则用户连重试都点不了');
    });

    testWidgets('撤销成功：等删除落库完成后才提示，记录确实消失',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      final int before = DemoTaskStore.instance.total;

      await submitQuickAdd(tester, '临时任务');
      await settle(tester);
      expect(DemoTaskStore.instance.total, before + 1);

      await tester.tap(undoAction());
      await settle(tester);

      expect(DemoTaskStore.instance.total, before);
      expect(hasTitle('临时任务'), isFalse);
      expect(find.textContaining('已撤销'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('撤销写库失败：明确说明没生效、留重试入口，重试后成功',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      final int before = DemoTaskStore.instance.total;

      await submitQuickAdd(tester, '撤销也可能失败');
      await settle(tester);
      expect(DemoTaskStore.instance.total, before + 1);

      repository.failWrites = true;
      await tester.tap(undoAction());
      await settle(tester);

      expect(find.textContaining('撤销没有生效'), findsOneWidget,
          reason: '撤销失败不能静默');
      expect(find.text('重试撤销'), findsOneWidget);
      expect(DemoTaskStore.instance.total, before + 1,
          reason: '删除没落库，记录必须还在');
      expect(store.hasPendingWrites, isFalse);

      repository.failWrites = false;
      await settleSnackBar(tester);
      expect(retryAction(), findsOneWidget);
      await tester.tap(retryAction());
      await settle(tester);
      expect(DemoTaskStore.instance.total, before);
      expect(hasTitle('撤销也可能失败'), isFalse);
    });

    testWidgets('重复点击撤销：只执行一次，不误删其它记录',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      final int before = store.all.length;

      await submitQuickAdd(tester, '只删一次');
      await settle(tester);
      expect(store.all.length, before + 1);

      // 两次 tap 之间不推进帧：第二次仍然打在同一条 SnackBar 的 action 上。
      await tester.tap(undoAction());
      await tester.tap(undoAction());
      await settle(tester);

      expect(store.all.length, before,
          reason: '只该删掉刚建的那一条，不能连带删掉别的记录');
      expect(hasTitle('只删一次'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('页面/界面已卸载：写入仍完成，提示跳过且无异常',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);
      final int before = DemoTaskStore.instance.total;

      repository.gate = Completer<void>();
      await submitQuickAdd(tester, '页面关了也要落库');
      // 直接把整棵 UI 换掉：页面被关闭 / 应用切走的极端情形。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      repository.gate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull,
          reason: '没有可用 messenger 时不能抛异常');
      expect(DemoTaskStore.instance.total, before + 1,
          reason: '界面不在了，数据操作也必须做完');
      expect(
        repository.rows.values.any(
          (Arrangement a) => a.displayTitle == '页面关了也要落库',
        ),
        isTrue,
        reason: '记录要真的落进库，不只是内存里',
      );
    });

    testWidgets('保存成功后重建界面（模拟退出再打开）：同一个库读得到',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);

      await submitQuickAdd(tester, '重启后还在的任务');
      await settle(tester);
      expect(hasTitle('重启后还在的任务'), isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      store.detachRepositoryForTest();
      await store.loadFromRepository(repository);

      expect(hasTitle('重启后还在的任务'), isTrue,
          reason: '从同一个持久化仓储重新开库，数据必须还在');
      expect(store.all.map((Arrangement a) => a.id).toSet().length,
          store.all.length, reason: '重启不能出现重复记录');
    });

    testWidgets('编辑保存后撤销：按整条快照恢复，类型 / 时间 / 来源不丢',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);

      // 用带消息来源的安排，才能验到「来源」字段不被撤销弄丢。
      final Arrangement? converted = await store.convert(
        'msg-001',
        type: ArrangementType.exam,
        title: '原本的考试',
        dueAt: DateTime(2026, 11, 26, 9),
      );
      expect(converted, isNotNull);
      final Arrangement before = store.byId(converted!.id)!;

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => openEditArrangement(context, before),
              child: const Text('open-edit'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-edit'));
      await tester.pumpAndSettle();
      expect(find.byType(QuickAddSheet), findsOneWidget);

      final Finder nameField = find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(nameField, '被改过的标题');
      await tester.pump();
      final Finder saveButton = find.text('保存修改');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await settle(tester);

      expect(find.textContaining('已保存'), findsOneWidget);
      expect(undoAction(), findsOneWidget);
      expect(store.byId(before.id)!.displayTitle, '被改过的标题');

      await tester.tap(undoAction());
      await settle(tester);

      final Arrangement after = store.byId(before.id)!;
      expect(find.textContaining('已撤销'), findsOneWidget);
      expect(after.displayTitle, before.displayTitle);
      expect(after.arrangementType, before.arrangementType);
      expect(after.dueAt, before.dueAt);
      expect(after.messageId, before.messageId);
      expect(after.isCompleted, before.isCompleted);
      expect(store.all.where((Arrangement a) => a.id == before.id).length, 1,
          reason: '撤销不能复活或另建第二条');
    });

    testWidgets('编辑后又标记完成再撤销：提示无法安全撤销，完成态与内容都不变',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);

      final Arrangement created = await store.createArrangement(
        type: ArrangementType.task,
        title: '冲突前标题',
        dueAt: DateTime(2026, 11, 26, 9),
      );
      final Arrangement before = store.byId(created.id)!;

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => openEditArrangement(context, before),
              child: const Text('open-edit'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-edit'));
      await tester.pumpAndSettle();

      final Finder nameField = find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(nameField, '编辑后标题');
      await tester.pump();
      final Finder saveButton = find.text('保存修改');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await settle(tester);
      expect(store.byId(before.id)!.displayTitle, '编辑后标题');

      // 提示条还在时，另一个业务操作改了完成态。
      expect(await store.toggle(before.id), isTrue);
      final Arrangement afterToggle = store.byId(before.id)!;

      await tester.tap(undoAction());
      await settle(tester);

      expect(find.text('内容已发生变化，本次编辑无法安全撤销'), findsOneWidget);
      expect(find.textContaining('已撤销'), findsNothing,
          reason: '冲突绝不能提示撤销成功');
      final Arrangement current = store.byId(before.id)!;
      expect(current.isCompleted, isTrue, reason: '完成态不能被覆盖');
      expect(current.displayTitle, afterToggle.displayTitle);
      expect(current.dueAt, afterToggle.dueAt);
    });

    testWidgets('编辑撤销写库失败：明确提示并留重试，改动保持可恢复',
        (WidgetTester tester) async {
      final GatedArrangementRepository repository =
          GatedArrangementRepository();
      await pumpApp(tester, repository);

      final Arrangement created = await store.createArrangement(
        type: ArrangementType.personal,
        title: '原来的个人安排',
        dueAt: DateTime(2026, 11, 25, 18),
      );
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => openEditArrangement(context, created),
              child: const Text('open-edit'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-edit'));
      await tester.pumpAndSettle();
      final Finder nameField = find
          .descendant(
            of: find.byType(QuickAddSheet),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(nameField, '被改过的个人安排');
      await tester.pump();
      final Finder saveButton = find.text('保存修改');
      await tester.ensureVisible(saveButton);
      await tester.pumpAndSettle();
      await tester.tap(saveButton);
      await settle(tester);
      expect(undoAction(), findsOneWidget);
      expect(store.byId(created.id)!.displayTitle, '被改过的个人安排');

      repository.failWrites = true;
      await tester.tap(undoAction());
      await settle(tester);
      expect(find.textContaining('撤销没有生效'), findsOneWidget);
      expect(find.text('重试撤销'), findsOneWidget);
      expect(store.byId(created.id)!.displayTitle, '被改过的个人安排',
          reason: '撤销没落库，改动应保持原样');
      expect(store.hasPendingWrites, isFalse);

      repository.failWrites = false;
      await settleSnackBar(tester);
      expect(retryAction(), findsOneWidget);
      await tester.tap(retryAction());
      await settle(tester);
      expect(store.byId(created.id)!.displayTitle, '原来的个人安排',
          reason: '重试成功后必须按整条快照恢复原标题');
    });
  });

  // ---------------------------------------------------------------------------
  // 二、详情入口：三类安排 / 已删除状态 / 旧路由 / AI 助手
  // ---------------------------------------------------------------------------

  group('详情入口统一', () {
    Future<void> pushLegacy(
      WidgetTester tester,
      TaskItem task,
    ) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        onGenerateRoute: AppNavigation.onGenerateRoute,
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => Navigator.of(context).pushNamed(
                AppRoutes.taskDetail,
                arguments: TaskDetailArgs(task: task),
              ),
              child: const Text('legacy-open'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('legacy-open'));
      await tester.pumpAndSettle();
    }

    testWidgets('旧 taskDetail 路由：三类都进统一安排详情且有「图片附件」',
        (WidgetTester tester) async {
      final List<Arrangement> items = <Arrangement>[
        await store.createArrangement(
          type: ArrangementType.exam,
          title: '旧入口·考试',
          dueAt: DateTime(2026, 11, 26, 9),
        ),
        await store.createArrangement(
          type: ArrangementType.task,
          title: '旧入口·任务',
          dueAt: DateTime(2026, 11, 26, 10),
        ),
        await store.createArrangement(
          type: ArrangementType.personal,
          title: '旧入口·个人安排',
          dueAt: DateTime(2026, 11, 26, 11),
        ),
      ];

      for (final Arrangement item in items) {
        final TaskItem? projection = item.toTask();
        // TaskDetailArgs 历史上吃 TaskItem；考试 / 个人安排也能投影，
        // 关键是转发后按 ID 回 Store 取到正确的类型，而不是只认任务。
        expect(projection, isNotNull);
        await pushLegacy(tester, projection!);

        expect(find.byType(ArrangementDetailPage), findsOneWidget,
            reason: '${item.arrangementType!.label} 的旧入口不能再进旧详情页');
        expect(find.text('任务详情'), findsNothing);
        expect(find.text(item.displayTitle), findsWidgets);
        expect(find.text(item.arrangementType!.label), findsWidgets);
        expect(find.text('图片附件'), findsWidgets,
            reason: '${item.arrangementType!.label} 的详情必须有附件区');

        Navigator.of(tester.element(find.byType(ArrangementDetailPage))).pop();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('旧路由打开已删除安排：显示「已被删除」状态，不拿旧快照硬画',
        (WidgetTester tester) async {
      final Arrangement item = await store.createArrangement(
        type: ArrangementType.task,
        title: '待删除的安排',
      );
      final TaskItem projection = item.toTask()!;
      await store.removeArrangement(item.id);

      await pushLegacy(tester, projection);

      expect(find.byType(ArrangementDetailPage), findsOneWidget);
      expect(find.textContaining('已被删除'), findsOneWidget);
      expect(find.text('待删除的安排'), findsNothing);
    });

    testWidgets('AI 助手列表卡的行：也进统一安排详情并带附件区',
        (WidgetTester tester) async {
      // 卡片是回复的一部分，正常手机高度下在消息末尾；这里放大视口让它
      // 直接可见，避免为了断言去滚动（滚动本身另有测试覆盖）。
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpApp(tester, GatedArrangementRepository());
      await tester.tap(find.byIcon(Icons.auto_awesome_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 四张卡片现在走程序查询：这里点「整理未完成任务」，得到只读列表。
      await tester.tap(find.text('整理未完成任务').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      for (int i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      final Finder row = find.byIcon(Icons.chevron_right_rounded).first;
      expect(row, findsOneWidget, reason: '列表卡没有渲染出可点的行');
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.byType(ArrangementDetailPage), findsOneWidget);
      expect(find.text('任务详情'), findsNothing);
      expect(find.text('图片附件'), findsWidgets,
          reason: 'AI 助手入口必须和另外四个入口看到同一份附件');
    });
  });

  // ---------------------------------------------------------------------------
  // 三、R1 风险优先核对：全自动 6 条消息按稳定身份逐条核验
  // ---------------------------------------------------------------------------

  group('R1 剩余关键路径', () {
    const List<String> highIds = <String>[
      'msg-002',
      'msg-007',
      'msg-008',
      'msg-010',
    ];
    const List<String> lowIds = <String>['msg-001', 'msg-004', 'msg-006', 'msg-009'];

    test('全自动转换符合条件的 4 条：按 messageId 逐条核对一对一，不靠总数相等',
        () async {
      // 先在「先确认」模式留下逐条草稿，作为每条消息的独立身份依据。
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.confirm);
      final Map<String, AiDraft> drafts = <String, AiDraft>{
        for (final String id in highIds)
          id: AiTakeoverStore.instance.draftOf(id)!,
      };

      final ({int drafted, int converted}) result =
          await AiTakeoverStore.instance.enable(
        mode: AiTakeoverMode.automatic,
      );
      expect(result.converted, 4);

      for (final String id in highIds) {
        final Arrangement? found = store.byMessageId(id);
        expect(found, isNotNull, reason: '$id 没有对应的安排');
        final Arrangement a = found!;
        expect(a.id, id, reason: '$id 必须复用消息 ID 这个稳定身份');
        expect(a.isActive, isTrue, reason: '$id 应当已转成正式安排');
        expect(a.arrangementType, drafts[id]!.type,
            reason: '$id 的类型与该条草稿不一致');
        expect(a.displayTitle, drafts[id]!.title,
            reason: '$id 的标题与该条草稿不一致');
        expect(a.dueAt, drafts[id]!.dueAt,
            reason: '$id 的时间与该条草稿不一致');
        expect(store.all.where((Arrangement x) => x.messageId == id).length, 1,
            reason: '$id 被生成了不止一条安排');
      }

      // 全库 ID 唯一：一对一不只是「每条消息至少一条」，也不能多出一条。
      expect(
        store.all.map((Arrangement a) => a.id).toSet().length,
        store.all.length,
      );
      for (final String id in lowIds) {
        expect(store.byMessageId(id)!.isActive, isFalse,
            reason: '$id 判不了类型，不该被自动转走');
      }
      expect(store.hasPendingWrites, isFalse);
    });

    test('撤销编辑按快照整条恢复：类型 / 时间 / 来源 / 完成态 / 备注',
        () async {
      final Arrangement? converted = await store.convert(
        'msg-001',
        type: ArrangementType.exam,
        title: '快照原样',
        dueAt: DateTime(2026, 11, 26, 9),
        durationMinutes: 120,
        note: '带计算器',
      );
      expect(converted, isNotNull);
      final Arrangement before = store.byId(converted!.id)!;

      await store.updateArrangement(
        before.id,
        type: ArrangementType.personal,
        title: '被改坏',
        dueAt: null,
        note: '改过的备注',
      );
      expect(store.byId(before.id)!.arrangementType, ArrangementType.personal);
      final Arrangement saved = store.byId(before.id)!;

      expect(
        await store.undoEdit(before: before, saved: saved),
        UndoResult.done,
      );
      final Arrangement after = store.byId(before.id)!;
      expect(after.arrangementType, before.arrangementType);
      expect(after.displayTitle, before.displayTitle);
      expect(after.dueAt, before.dueAt);
      expect(after.dueHasTime, before.dueHasTime);
      expect(after.durationMinutes, before.durationMinutes);
      expect(after.note, before.note);
      expect(after.messageId, before.messageId);
      expect(after.isCompleted, before.isCompleted);
      expect(store.all.where((Arrangement a) => a.id == before.id).length, 1);
    });

    test('撤销编辑遇到记录已被删除：返回 false，不复活不新建', () async {
      final Arrangement item = await store.createArrangement(
        type: ArrangementType.task,
        title: '随后被删掉',
      );
      await store.removeArrangement(item.id);
      final int count = store.all.length;

      expect(await store.undoEdit(before: item, saved: item), UndoResult.missing);
      expect(store.all.length, count);
      expect(store.byId(item.id), isNull);
    });
  });
}
