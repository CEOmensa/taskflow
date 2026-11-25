import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/segmented_control.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_fab.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// V2.7 B9 验收：`quick_add` 的识别结果真正落库 + 工作台改名不伤结构。
///
/// 两组断言对应指令第八节：
/// - **保存同步**：三类各自写对 `ArrangementType`，同一条在清单 / 日历里
///   是同一条，没有第二条；手动安排不冒充消息（`messageId == null`、
///   原文为空），日期时间按识别结果落库。
/// - **工作台命名**：V2.10 起顶部只有「清单 / 消息」（概览已并入清单）、
///   无障碍标签同步、点击与滑动切换正常，而**类型层面的「任务」仍在**。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 15, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  Future<void> openApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 3000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  /// 从 FAB 打开面板 → 输入一句话 → 点「识别」。
  ///
  /// V2.10 起工作台默认页是清单，页内快速输入栏也用 `add_rounded` 作前缀，
  /// 所以必须限定在全局 FAB 内，不能直接 `find.byIcon`。
  Future<void> recognize(WidgetTester tester, String text) async {
    await tester.tap(
      find.descendant(
        of: find.byType(QuickAddFab),
        matching: find.byIcon(Icons.add_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QuickAddSheet), findsOneWidget);
    // 面板背后的清单页也有输入框（快速添加栏），必须限定在面板内，
    // 否则字会打进背景页，识别拿到的是空串。
    final Finder input = find
        .descendant(
          of: find.byType(QuickAddSheet),
          matching: find.byType(TextField),
        )
        .first;
    await tester.enterText(input, text);
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(QuickAddSheet),
        matching: find.text('识别'),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 点面板主按钮。小屏时按钮压在滚动区外，先滚进视口。
  Future<void> submit(WidgetTester tester, String label) async {
    final Finder button = find.descendant(
      of: find.byType(QuickAddSheet),
      matching: find.widgetWithText(PrimaryButton, label),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Finder inTasks(String title) => find.descendant(
        of: find.byType(TasksPage),
        matching: find.text(title),
      );

  group('保存同步：识别结果落进中央 Store', () {
    testWidgets('个人安排 → ArrangementType.personal，不写成任务',
        (WidgetTester tester) async {
      await openApp(tester);
      await recognize(tester, '明天晚上和同学吃饭');
      await submit(tester, '加入日历');

      final List<Arrangement> created = store.confirmedArrangements
          .where((Arrangement a) => a.arrangementTitle == '明天晚上和同学吃饭')
          .toList();
      expect(created, hasLength(1), reason: '只生成一条，不能重复落库');
      expect(created.single.arrangementType, ArrangementType.personal);
      // 手动安排不是消息：不伪造来源与原文。
      expect(created.single.messageId, isNull);
      expect(created.single.origin, isNull);
      expect(created.single.originalText, isEmpty);
    });

    testWidgets('任务 → ArrangementType.task', (WidgetTester tester) async {
      await openApp(tester);
      await recognize(tester, '明天下午三点交高数作业');
      await submit(tester, '加入任务列表');

      final List<Arrangement> created = store.confirmedArrangements
          .where((Arrangement a) => a.arrangementTitle == '明天下午三点交高数作业')
          .toList();
      expect(created, hasLength(1));
      expect(created.single.arrangementType, ArrangementType.task);
    });

    testWidgets('考试 → ArrangementType.exam', (WidgetTester tester) async {
      await openApp(tester);
      await recognize(tester, '明天参加体测');
      await submit(tester, '加入日历');

      final List<Arrangement> created = store.confirmedArrangements
          .where((Arrangement a) => a.arrangementTitle == '明天参加体测')
          .toList();
      expect(created, hasLength(1));
      expect(created.single.arrangementType, ArrangementType.exam);
    });

    testWidgets('三类各一条：清单 / 日历读到同一条，日期时间一致',
        (WidgetTester tester) async {
      // 真机用真实时钟，每条的 id（quick-${microsecondsSinceEpoch}）都不同。
      // 测试里 AppClock 固定成同一时刻会让三条撞 id、互相覆盖——这里让
      // 时钟逐次微进，模拟真实的时间流逝。
      DateTime tickingNow = fixedNow;
      AppClock.use(() => tickingNow);
      await openApp(tester);

      await recognize(tester, '明天晚上和同学吃饭');
      tickingNow = tickingNow.add(const Duration(microseconds: 1));
      await submit(tester, '加入日历');
      await recognize(tester, '明天下午三点交高数作业');
      tickingNow = tickingNow.add(const Duration(microseconds: 1));
      await submit(tester, '加入任务列表');
      await recognize(tester, '明天下午两点参加体测');
      tickingNow = tickingNow.add(const Duration(microseconds: 1));
      await submit(tester, '加入日历');

      const Map<String, ArrangementType> expected = <String, ArrangementType>{
        '明天晚上和同学吃饭': ArrangementType.personal,
        '明天下午三点交高数作业': ArrangementType.task,
        '明天下午两点参加体测': ArrangementType.exam,
      };
      for (final MapEntry<String, ArrangementType> entry in expected.entries) {
        final List<Arrangement> rows = store.confirmedArrangements
            .where((Arrangement a) => a.arrangementTitle == entry.key)
            .toList();
        expect(rows, hasLength(1), reason: '「${entry.key}」只能有一条');
        expect(rows.single.arrangementType, entry.value);
        expect(
          rows.single.dueAt!.year == 2026 &&
              rows.single.dueAt!.month == 11 &&
              rows.single.dueAt!.day == 16,
          isTrue,
          reason: '三类都要把「明天」落到同一天',
        );
      }
      // 带钟点的两条，时间必须跟识别一致（不是默认 9:00 / 60 分钟）。
      expect(
        store.confirmedArrangements
            .firstWhere((Arrangement a) =>
                a.arrangementTitle == '明天下午三点交高数作业')
            .dueAt,
        DateTime(2026, 11, 16, 15),
      );
      expect(
        store.confirmedArrangements
            .firstWhere((Arrangement a) => a.arrangementTitle == '明天下午两点参加体测')
            .dueAt,
        DateTime(2026, 11, 16, 14),
      );

      // 日历数据源：三条都在正式区，id 与中央安排一致。
      for (final Arrangement a in store.confirmedArrangements
          .where((Arrangement a) => expected.containsKey(a.arrangementTitle))) {
        expect(
          DemoCalendarStore.instance.confirmedEvents
              .any((event) => event.id == a.id),
          isTrue,
          reason: '「${a.arrangementTitle}」没有投影进日历',
        );
      }

      // 清单：三条都可见，且总数仍是一条一条对得上。
      await openWorkbenchTab(tester, '清单');
      for (final String title in expected.keys) {
        expect(inTasks(title), findsOneWidget, reason: '清单里少了「$title」');
      }
    });

    testWidgets('用户手选的类型不会被识别结果静默覆盖',
        (WidgetTester tester) async {
      await openApp(tester);
      await recognize(tester, '明天晚上和同学吃饭');
      // 识别判成个人安排后，用户亲手改成「任务」。
      await tester.tap(
        find.descendant(
          of: find.byType(QuickAddSheet),
          matching: find.text('任务'),
        ).first,
      );
      await tester.pumpAndSettle();
      await submit(tester, '加入任务列表');

      final Arrangement created = store.confirmedArrangements.firstWhere(
        (Arrangement a) => a.arrangementTitle == '明天晚上和同学吃饭',
      );
      expect(created.arrangementType, ArrangementType.task,
          reason: '用户主动点选优先于识别结果');
    });
  });

  group('工作台命名：只改入口，不改类型', () {
    testWidgets('顶部是「清单 / 消息」，没有「任务」也没有「概览」入口',
        (WidgetTester tester) async {
      await openApp(tester);
      final Finder segments = find.byType(AppSegmentedControl);
      expect(segments, findsOneWidget);

      for (final String label in <String>['清单', '消息']) {
        expect(
          find.descendant(
            of: segments,
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: '顶部缺少「$label」',
        );
      }
      expect(
        find.descendant(of: segments, matching: find.text('任务')),
        findsNothing,
        reason: '工作台入口不该再叫「任务」',
      );
      expect(
        find.descendant(of: segments, matching: find.text('概览')),
        findsNothing,
        reason: 'V2.10 起概览子页取消，不该再留一个看不见的旧入口',
      );
    });

    testWidgets('无障碍标签同步为「清单」', (WidgetTester tester) async {
      await openApp(tester);
      // 语义树默认没开，显式启用并在测试结束时释放 handle。
      final SemanticsHandle handle = await tester.ensureSemantics();
      // 直接遍历语义节点收集 label：控件里三个 Semantics(label:) 可能被
      // 框架合并，bySemanticsLabel 在合并节点上查不到，语义节点才是真相。
      final List<String> labels = <String>[];
      // ignore: deprecated_member_use
      final SemanticsNode? root = tester.binding.pipelineOwner.semanticsOwner?.rootSemanticsNode;
      bool walk(SemanticsNode node) {
        if (node.label.isNotEmpty) labels.add(node.label);
        node.visitChildren(walk);
        return true;
      }
      if (root != null) walk(root);
      // 两个入口的语义标签必须齐全（「任务」的缺席由上一个测试的
      // widget 树断言保证——语义树里其它区域仍有「添加任务」等正常文案）。
      final String allLabels = labels.join('|');
      for (final String tab in <String>['清单', '消息']) {
        expect(allLabels, contains(tab), reason: '读屏要念「$tab」，实际语义标签：$labels');
      }
      expect(allLabels, isNot(contains('概览')),
          reason: '已取消的概览不该再出现在读屏顺序里');
      handle.dispose();
    });

    testWidgets('点击「清单」进原页面，三类「任务」类型标签仍在',
        (WidgetTester tester) async {
      await openApp(tester);
      await openWorkbenchTab(tester, '清单');
      expect(find.byType(TasksPage), findsOneWidget);

      // 种子里就有 task 类型的安排，卡片上的类型标签必须还在。
      final List<ArrangementCard> taskCards = find
          .byType(ArrangementCard)
          .evaluate()
          .map((Element e) => e.widget as ArrangementCard)
          .where((ArrangementCard c) =>
              c.arrangement.arrangementType == ArrangementType.task)
          .toList();
      expect(taskCards, isNotEmpty, reason: '清单里应当有任务类型的安排');
      expect(find.descendant(
        of: find.byType(TasksPage),
        matching: find.text('任务'),
      ), findsWidgets, reason: '安排卡片上的「任务」标签不能丢');
    });
  });
}
