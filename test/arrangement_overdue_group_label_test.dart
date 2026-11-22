import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/arrangement_presentation.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// B4 验收第 2 条拍板：组头**按这一组里实际有什么**说人话。
///
/// - 全是任务 → 「已逾期」（该交没交）；
/// - 全是考试 / 个人安排 → 「已过期」（时间过去了，没有「逾期」这回事）；
/// - 三类混在一起 → 「已逾期／已过期」，两边都不糊弄。
///
/// 卡片上永远显示自己的准确状态（考试「已过期」、任务「已逾期」），
/// 组头只是概览，不替卡片改词。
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

  /// 把种子里本来就逾期的那几条勾成完成，让「已逾期」组只装本用例造的数据。
  ///
  /// 不这么做，组头里的数字会被种子数据带偏，断言写成固定值就脆了。
  Future<void> clearOverdueSeeds() async {
    for (final Arrangement a in store.confirmedArrangements.toList()) {
      if (arrangementStatusOf(a, fixedNow) == ArrangementStatus.overdue) {
        await store.toggle(a.id);
      }
    }
  }

  /// 造一条「昨天就过期了」的安排。
  Future<Arrangement> overdueOfType(ArrangementType type, String title) async {
    return await store.createArrangement(
      type: type,
      title: title,
      dueAt: DateTime(2026, 11, 15, 9),
      durationMinutes: 30,
    );
  }

  Future<void> openTasks(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2200);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder cardOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(ArrangementCard));

  testWidgets('逾期组里全是任务：组头说「已逾期」', (WidgetTester tester) async {
    await clearOverdueSeeds();
    await overdueOfType(ArrangementType.task, '逾期任务一');
    await overdueOfType(ArrangementType.task, '逾期任务二');

    await openTasks(tester);

    expect(find.text('已逾期 · 2'), findsOneWidget);
    expect(find.textContaining('已过期'), findsNothing,
        reason: '一条考试都没有，不该出现「过期」字样');
    // 卡片上也是「已逾期」。
    expect(
      find.descendant(of: cardOf('逾期任务一'), matching: find.text('已逾期')),
      findsOneWidget,
    );
  });

  testWidgets('逾期组里全是考试与个人安排：组头说「已过期」',
      (WidgetTester tester) async {
    await clearOverdueSeeds();
    await overdueOfType(ArrangementType.exam, '过去的考试');
    await overdueOfType(ArrangementType.personal, '过去的班会');

    await openTasks(tester);

    expect(find.text('已过期 · 2'), findsOneWidget);
    expect(find.text('已逾期 · 2'), findsNothing);
    // 卡片各说各的：考试「已过期」。
    expect(
      find.descendant(of: cardOf('过去的考试'), matching: find.text('已过期')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cardOf('过去的班会'), matching: find.text('已过期')),
      findsOneWidget,
    );
  });

  testWidgets('逾期组三类混在一起：组头说「已逾期／已过期」，卡片各说各的',
      (WidgetTester tester) async {
    await clearOverdueSeeds();
    await overdueOfType(ArrangementType.task, '混排的任务');
    await overdueOfType(ArrangementType.exam, '混排的考试');

    await openTasks(tester);

    expect(find.text('已逾期／已过期 · 2'), findsOneWidget);
    // 位置说明：组头不改卡片措辞。
    expect(
      find.descendant(of: cardOf('混排的任务'), matching: find.text('已逾期')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cardOf('混排的考试'), matching: find.text('已过期')),
      findsOneWidget,
    );
  });
}
