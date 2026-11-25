import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_progress.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// 第三轮验收整改的回归测试（V2.10 概览合并后收窄）：
/// - 清单里的增删勾选立即生效，卡片与数据同步；
/// - 快速添加不编造截止时间，也不进今日进度的分母；
/// - 消息页不再显示任何 AI 过程态（V2.7 B3 起「待识别 / 待确认 / 疑似重复」下线）。
///
/// 跨分钟 / 跨天 / 回前台刷新今日进度的用例已迁到
/// `checklist_today_progress_test.dart`——那块是概览并进清单后唯一还活着的
/// 时间敏感统计，集中在一处验更容易看清口径。
void main() {
  setUp(() {
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  /// 兼容旧用例的导航入口：把图标映射到重构后的位置。
  ///
  /// 任务 / 消息已经不在底部导航里，它们现在是工作台的子 Tab；
  /// 其余图标（日历、我的）仍然直接点底部栏目。
  Future<void> openTab(WidgetTester tester, IconData icon) async {
    if (icon == Icons.assignment_outlined) {
      await openWorkbenchTab(tester, '清单');
      return;
    }
    if (icon == Icons.inbox_outlined) {
      await openWorkbenchTab(tester, '消息');
      return;
    }
    await tester.tap(find.byIcon(icon));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> flushSnackBar(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
  }

  void useTallViewport(WidgetTester tester) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 3000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  /// 今日进度那行字（按当前 Store 与时间算，避免硬编码种子数字）。
  String progressLabelAt(DateTime now) {
    final ({int completed, int pending, int overdue}) p =
        todayProgress(ArrangementStore.instance.confirmedArrangements, now);
    return '已完成 ${p.completed} / ${p.completed + p.pending} 项';
  }

  testWidgets('在清单里勾选，卡片立刻变成已完成状态', (WidgetTester tester) async {
    final DateTime now = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => now);
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final ArrangementStore store = ArrangementStore.instance;
    expect(store.byId('task-003')!.isCompleted, isFalse);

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
    await tester.pump(const Duration(milliseconds: 300));
    await flushSnackBar(tester);

    expect(store.byId('task-003')!.isCompleted, isTrue);
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('英语四级词汇 List 5'),
          matching: find.byType(ArrangementCard),
        ),
        matching: find.text('已完成'),
      ),
      findsOneWidget,
      reason: '勾完必须立刻显示已完成，不能等重进页面',
    );
  });

  testWidgets('在清单里删除后，这条安排不再出现', (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final Finder card = find.ancestor(
      of: find.text('英语四级词汇 List 5'),
      matching: find.byType(ArrangementCard),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.drag(card, const Offset(-500, 0));
    await tester.pumpAndSettle();
    // 第七轮起左滑先弹确认，确认后才真的移除
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await tester.pumpAndSettle();
    await flushSnackBar(tester);

    expect(find.text('英语四级词汇 List 5'), findsNothing);
  });

  testWidgets('快速添加的任务没有截止时间，也不计入今日进度',
      (WidgetTester tester) async {
    final DateTime now = DateTime(2026, 11, 15, 9, 30);
    AppClock.use(() => now);
    useTallViewport(tester);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();

    final ArrangementStore store = ArrangementStore.instance;
    final String before = progressLabelAt(now);
    expect(find.text(before), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, '写一份实验报告提纲');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('写一份实验报告提纲'), findsOneWidget);
    // 没有替用户编一个「一小时后」的截止时间
    expect(find.textContaining('未设置截止时间'), findsWidgets);
    await flushSnackBar(tester);

    // 没有截止时间 → 不属于「今天」，今日进度总数不该变
    expect(progressLabelAt(now), before,
        reason: '没定时间的安排不该被算进今天的分母');
    final Arrangement created = store.confirmedArrangements.firstWhere(
      (Arrangement a) => a.arrangementTitle == '写一份实验报告提纲',
    );
    expect(created.dueAt, isNull);
  });

  testWidgets('消息页不再显示任何 AI 过程态，不会让人以为真在跑',
      (WidgetTester tester) async {
    AppClock.use(() => DateTime(2026, 11, 15, 9, 30));
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openTab(tester, Icons.inbox_outlined);
    await tester.pump(const Duration(milliseconds: 300));

    // V2.7 B3：待识别 / 待确认 / 疑似重复 / 已生成任务 全部下线，
    // 界面上不该再出现任何「AI 在跑」的说法。
    //
    // B7 起消息页多了一行「AI 接管」入口——那是**功能开关**，不是过程态，
    // 所以这里改成逐条点名旧过程态，而不是粗暴地禁掉所有含「AI」的文字。
    for (final String legacy in <String>[
      'AI 提取中',
      '识别失败',
      '待确认',
      '待识别',
      '疑似重复',
      '已生成任务',
      '已归档',
    ]) {
      expect(
        find.descendant(
          of: find.byType(InboxPage),
          matching: find.textContaining(legacy),
        ),
        findsNothing,
        reason: '消息页不该再出现旧过程态：$legacy',
      );
    }
  });

  testWidgets('1.35 倍字体 + 小屏，清单页不溢出', (WidgetTester tester) async {
    // 早上 8 点：当天几条事件全都还没结束，列表会撑出多张卡。
    AppClock.use(() => DateTime(2026, 11, 15, 8, 0));
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    addTearDown(() => tester.view.resetDevicePixelRatio());

    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(
        size: Size(360, 640),
        devicePixelRatio: 3.0,
        textScaler: TextScaler.linear(1.35),
      ),
      child: TaskFlowApp(),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(TasksPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
