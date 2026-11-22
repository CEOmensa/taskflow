import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/progress_ring.dart';
import 'package:taskflow/features/dashboard/presentation/dashboard_page.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/quick_actions_panel.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/recent_arrangements_section.dart';
import 'package:taskflow/features/dashboard/presentation/widgets/today_progress_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/quick_add/presentation/quick_add_sheet.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// 工作台 · 概览页（V2.7 B5 重做）。
///
/// 页面结构与数据源在这一层验：
/// - 只有四个区块：问候 → 今日进度 → 近期安排 → 快捷操作；
/// - 概览读的是 [ArrangementStore.confirmedArrangements]，三类平权；
/// - 旧的「今日概览」统计条与「待处理消息」统计卡不再出现；
/// - 三类都能在概览里勾完成，撤销能还原。
///
/// 分组规则本身（哪条进哪组、组头措辞、组内排序）是纯函数，
/// 在 `dashboard_recent_test.dart` 里单独验，避免两处重复断言。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppConfig.themeMode.value = ThemeMode.light;
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppConfig.themeMode.value = ThemeMode.light;
  });

  /// 概览页视口拉高，保证四个区块都在同一屏内可比较位置。
  ///
  /// B5 起「近期安排」是完整卡片（不是 V2.5 那种紧凑行），一屏能放下的
  /// 内容变少；视口不够高时 ListView 会把下方的「快捷操作」回收掉，
  /// 断言就只剩「找不到」。所以这里按整页高度给足。
  Future<void> openDashboard(
    WidgetTester tester, {
    Size size = const Size(1000, 4200),
    double textScale = 1.0,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  /// 「近期安排」里的某个标题。
  Finder recent(String title) => find.descendant(
        of: find.byType(RecentArrangementsSection),
        matching: find.text(title),
      );

  /// 某张安排卡片上的完成圆圈。
  Finder toggleOf(String title) => find
      .descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byType(ArrangementCard),
        ),
        matching: find.byType(InkResponse),
      )
      .first;

  /// 点一条安排的完成圆圈，并把三段动效推完。
  Future<void> complete(WidgetTester tester, String title) async {
    final Finder circle = toggleOf(title);
    await tester.ensureVisible(circle);
    await tester.pump();
    await tester.tap(circle);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
  }

  group('页面结构', () {
    testWidgets('只有四个区块，顺序正确，旧统计卡不再出现', (WidgetTester tester) async {
      await openDashboard(tester);

      // ① 问候区（固定 09:30，落在「早上好」这一档）
      expect(find.textContaining('早上好'), findsWidgets);
      expect(find.text('2026年 11月15日 周日'), findsOneWidget);

      // ② 今日进度（三类一起算）
      expect(find.byType(TodayProgressCard), findsOneWidget);
      expect(find.byType(ProgressRing), findsWidgets);
      expect(find.text('今日安排'), findsOneWidget);

      // ③ 近期安排：唯一一个安排列表
      expect(find.text('近期安排'), findsOneWidget);
      expect(find.byType(RecentArrangementsSection), findsOneWidget);

      // ④ 快捷操作
      expect(find.text('快捷操作'), findsOneWidget);
      expect(find.byType(QuickActionsPanel), findsOneWidget);

      // 顺序：进度 → 近期安排 → 快捷操作
      final double progressY =
          tester.getTopLeft(find.byType(TodayProgressCard)).dy;
      final double recentY =
          tester.getTopLeft(find.byType(RecentArrangementsSection)).dy;
      final double quickY =
          tester.getTopLeft(find.byType(QuickActionsPanel)).dy;
      expect(progressY, lessThan(recentY), reason: '进度卡应在近期安排之上');
      expect(recentY, lessThan(quickY), reason: '近期安排应在快捷操作之上');

      // 旧板块与旧统计卡一律不再出现（用户指令二.1 / 二.2）。
      // 注意别把「待完成」这类**卡片状态标签**也算进去：它是每条安排自己的
      // 状态，本来就该出现；这里要验的是「旧的统计卡整块没了」。
      for (final String gone in <String>[
        '今日概览',
        '重点与今日安排',
        '重要事项',
        '今日学习安排',
        '今日待办',
        '今日日程',
        '今日截止',
        '未处理',
        '最近考试',
      ]) {
        expect(find.text(gone), findsNothing, reason: '「$gone」不该再作为板块或统计卡出现');
      }
    });

    testWidgets('近期安排：考试 / 任务 / 个人安排三类同屏', (WidgetTester tester) async {
      await openDashboard(tester);

      // 考试（今天 08:00 已过 → 已过期组）
      expect(recent('高等数学第 3 章随堂测验'), findsOneWidget);
      // 任务（今天 23:59）
      expect(recent('高等数学第 3 章习题'), findsOneWidget);
      // 个人安排（前天 → 已过期）
      expect(recent('班会'), findsOneWidget);

      // 三类标签都在
      expect(
        find.descendant(
          of: find.byType(RecentArrangementsSection),
          matching: find.text('考试'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(RecentArrangementsSection),
          matching: find.text('任务'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(RecentArrangementsSection),
          matching: find.text('个人安排'),
        ),
        findsWidgets,
      );
    });

    testWidgets('组头：逾期组里三类混排时说「已逾期／已过期」',
        (WidgetTester tester) async {
      await openDashboard(tester);

      // task-006 昨天截止（任务）+ exam-001 今天 08:00（考试）
      // + personal-001 前天（个人安排）→ 混合措辞。
      expect(find.textContaining('已逾期／已过期'), findsOneWidget);
      // 不再出现第四类标签（精确匹配「标签文本」，
      // 别用 textContaining ——「体育理论作业」这种标题里也含「作业」）。
      expect(find.text('学习计划'), findsNothing);
      expect(find.text('作业'), findsNothing);
      expect(find.text('考试复习'), findsNothing);
      expect(find.textContaining('优先级'), findsNothing);
    });
  });

  group('数据源', () {
    testWidgets('未确认的 AI 建议不进近期安排', (WidgetTester tester) async {
      await openDashboard(tester);

      // 种子里 task-010「高数第 4 章复习」（今天 20:00）与
      // task-012「电路分析错题复盘」都是 isAiSuggested 的虚线建议。
      expect(recent('高数第 4 章复习'), findsNothing,
          reason: '未确认的 AI 建议不能出现在正式安排列表里');
      expect(recent('电路分析错题复盘'), findsNothing);

      // 但它在 store 里仍然存在（日历建议区还要用）
      expect(
        ArrangementStore.instance.aiSuggestions
            .any((Arrangement a) => a.id == 'task-010'),
        isTrue,
      );
    });

    testWidgets('消息进了回收站，它挂着的安排仍然显示', (WidgetTester tester) async {
      // B2 规则：删消息**不连带删安排**。`messageState` 与 `arrangementState`
      // 是两条独立的轴，所以「消息在回收站 + 安排还 active」这个组合是合法的，
      // 安排必须继续留在清单、概览、日历里。
      //
      // B5 一度在这里按 `messageState != recycle` 过滤，把安排从概览摘掉了，
      // 而同一条安排在清单和日历上还在——三个页面两种答案。这条用例守的就是
      // 「不许再按消息状态过滤安排」。
      await ArrangementStore.instance.add(
        Arrangement(
          id: 'msg-recycled',
          messageId: 'msg-recycled',
          messageState: MessageState.recycle,
          arrangementType: ArrangementType.task,
          arrangementTitle: '回收站里挂着的安排',
          dueAt: DateTime(2026, 11, 15, 18),
          arrangementState: ArrangementState.active,
        ),
      );
      await openDashboard(tester);

      expect(recent('回收站里挂着的安排'), findsOneWidget);
    });

    testWidgets('已删除的安排立即从概览移除', (WidgetTester tester) async {
      await openDashboard(tester);
      expect(recent('高等数学第 3 章习题'), findsOneWidget);

      await ArrangementStore.instance.removeArrangement('task-001');
      await tester.pump();

      expect(recent('高等数学第 3 章习题'), findsNothing);
    });

    testWidgets('同一条安排只出现一次', (WidgetTester tester) async {
      await openDashboard(tester);
      expect(recent('高等数学第 3 章习题'), findsOneWidget,
          reason: '一条安排只能在近期安排里出现一次');
      expect(recent('高等数学第 3 章随堂测验'), findsOneWidget);
    });

    testWidgets('手动新建的三类安排都会立刻出现（不依赖消息来源）',
        (WidgetTester tester) async {
      await openDashboard(tester);

      await ArrangementStore.instance.createArrangement(
        type: ArrangementType.exam,
        title: '新增的模拟考',
        dueAt: DateTime(2026, 11, 16, 9),
        durationMinutes: 120,
      );
      await ArrangementStore.instance.createArrangement(
        type: ArrangementType.personal,
        title: '新增的个人安排',
        dueAt: DateTime(2026, 11, 16, 19),
      );
      await ArrangementStore.instance.createArrangement(
        type: ArrangementType.task,
        title: '新增的任务',
        dueAt: DateTime(2026, 11, 15, 22),
      );
      await tester.pump();

      expect(recent('新增的模拟考'), findsOneWidget);
      expect(recent('新增的个人安排'), findsOneWidget);
      expect(recent('新增的任务'), findsOneWidget);
      // 手动安排没有来源：卡片上不该凭空出现来源行。
      expect(find.textContaining('来源未知'), findsNothing);
    });
  });

  group('完成交互', () {
    testWidgets('三类都能在概览里勾完成，并写回中央 Store',
        (WidgetTester tester) async {
      await openDashboard(tester);
      final ArrangementStore store = ArrangementStore.instance;

      // 任务
      await complete(tester, '高等数学第 3 章习题');
      expect(store.byId('task-001')!.isCompleted, isTrue);

      // 考试（明天 09:00）
      await complete(tester, '英语四级模拟考');
      expect(store.byId('exam-002')!.isCompleted, isTrue);

      // 个人安排（明天 19:00）
      await complete(tester, '社团例会');
      expect(store.byId('personal-002')!.isCompleted, isTrue);
    });

    testWidgets('完成后不消失：落到「已完成」组，仍可查看',
        (WidgetTester tester) async {
      await openDashboard(tester);

      await complete(tester, '高等数学第 3 章习题');

      // 卡片还在（用户指令四.4：不能用删除表达完成）
      expect(recent('高等数学第 3 章习题'), findsOneWidget);
      // 已经进了「已完成」组
      expect(find.textContaining('已完成 ·'), findsOneWidget);
      // 状态标签变成「已完成」
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('高等数学第 3 章习题'),
            matching: find.byType(ArrangementCard),
          ),
          matching: find.text('已完成'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('撤销：恢复完成状态，且不改类型、来源、时间',
        (WidgetTester tester) async {
      await openDashboard(tester);
      final ArrangementStore store = ArrangementStore.instance;
      final Arrangement before = store.byId('task-001')!;

      await complete(tester, '高等数学第 3 章习题');
      expect(store.byId('task-001')!.isCompleted, isTrue);

      // 提示条上有「撤销」
      expect(find.text('已标记完成'), findsOneWidget);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();

      final Arrangement after = store.byId('task-001')!;
      expect(after.isCompleted, isFalse);
      expect(after.id, before.id, reason: '撤销不新建记录');
      expect(after.arrangementType, before.arrangementType);
      expect(after.origin?.groupName, before.origin?.groupName);
      expect(after.dueAt, before.dueAt);
      expect(after.durationMinutes, before.durationMinutes);
    });

    testWidgets('完成后进度环比例上升', (WidgetTester tester) async {
      await openDashboard(tester);

      double ringValue() => tester
          .widgetList<ProgressRing>(find.byType(ProgressRing))
          .first
          .value;

      final double before = ringValue();
      await complete(tester, '高等数学第 3 章习题');
      final double after = ringValue();

      expect(after, greaterThan(before),
          reason: '今天的安排勾掉一条，今日进度必须上升');
    });
  });

  group('混排', () {
    testWidgets('同一时刻三条不同类型 + 一条已完成：各自只出现一次，只占一个「今天」组头',
        (WidgetTester tester) async {
      final DateTime sameTime = DateTime(2026, 11, 15, 20);
      final ArrangementStore store = ArrangementStore.instance;
      await store.createArrangement(
        type: ArrangementType.exam,
        title: '概率论第三章小测',
        dueAt: sameTime,
        durationMinutes: 45,
      );
      await store.createArrangement(
        type: ArrangementType.task,
        title: '交实验报告',
        dueAt: sameTime,
        durationMinutes: 30,
      );
      await store.createArrangement(
        type: ArrangementType.personal,
        title: '取快递',
        dueAt: sameTime,
      );
      // 让「已完成」与「今天」同屏：已完成的走后面那组，不是删掉。
      await store.toggle('task-001');

      await openDashboard(tester);

      // 同一时刻三条互不吞并：三条标题各一次，没有重复渲染。
      for (final String title in <String>['概率论第三章小测', '交实验报告', '取快递']) {
        expect(recent(title), findsOneWidget, reason: '「$title」应当恰好出现一次');
      }
      // 三条同属今天，只该有一个「今天」组头（不是每条一个组）。
      expect(find.textContaining('今天 ·'), findsOneWidget);
      // 已完成的仍在树上，可以点开看。
      expect(recent('高等数学第 3 章习题'), findsOneWidget);
    });
  });

  group('快捷操作', () {
    testWidgets('四项齐全：任务 / 考试 / 个人安排 / 导入消息',
        (WidgetTester tester) async {
      await openDashboard(tester);

      await tester.scrollUntilVisible(
        find.byType(QuickActionsPanel),
        300,
        scrollable: pageScrollableOf(DashboardPage),
      );
      await tester.pumpAndSettle();

      for (final String label in <String>['添加任务', '添加考试', '个人安排', '导入消息']) {
        expect(
          find.descendant(
            of: find.byType(QuickActionsPanel),
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: '快捷操作缺少「$label」',
        );
      }
    });

    testWidgets('「添加考试」带着考试类型打开同一个面板',
        (WidgetTester tester) async {
      await openDashboard(tester);

      await tester.scrollUntilVisible(
        find.byType(QuickActionsPanel),
        300,
        scrollable: pageScrollableOf(DashboardPage),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加考试'));
      await tester.pumpAndSettle();

      expect(find.byType(QuickAddSheet), findsOneWidget);
      expect(
        tester.widget<QuickAddSheet>(find.byType(QuickAddSheet)).initialKind,
        QuickAddKind.exam,
      );
    });
  });

  group('适配', () {
    testWidgets('360dp + 1.35 倍字体：无溢出、不裁剪完成圆圈',
        (WidgetTester tester) async {
      await openDashboard(
        tester,
        size: const Size(360, 780),
        textScale: 1.35,
      );

      expect(tester.takeException(), isNull, reason: '小屏 + 大字体下不应有布局异常');
      expect(find.byType(ArrangementCard), findsWidgets);

      // 完成圆圈还在（48dp 触控区没被挤掉）
      expect(toggleOf('高等数学第 3 章习题'), findsOneWidget);
    });

    testWidgets('深色主题：无溢出，颜色走色板', (WidgetTester tester) async {
      AppConfig.themeMode.value = ThemeMode.dark;
      await openDashboard(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(RecentArrangementsSection), findsOneWidget);
      expect(find.text('近期安排'), findsOneWidget);
    });

    testWidgets('长标题 + 没有日期也没有耗时：360dp 下不溢出，也不编造来源',
        (WidgetTester tester) async {
      const String longTitle =
          '把大学物理实验第三小组的示波器使用报告从头到尾重新写一遍并附上原始波形截图';
      await ArrangementStore.instance.createArrangement(
        type: ArrangementType.personal,
        title: longTitle,
      );
      await openDashboard(
        tester,
        size: const Size(360, 780),
        textScale: 1.35,
      );

      expect(tester.takeException(), isNull, reason: '长标题在 360dp 下不应溢出');

      await tester.scrollUntilVisible(
        recent(longTitle),
        300,
        scrollable: pageScrollableOf(DashboardPage),
      );
      await tester.pumpAndSettle();
      expect(recent(longTitle), findsOneWidget, reason: '长标题整条留在树上，不做硬截断');

      // 手动建的安排没有来源：不画来源行，更不许补一个「来源未知」占位。
      expect(find.textContaining('来源未知'), findsNothing);
      // 没有时间就说没有时间，不补一个假时刻。
      expect(find.text('未设置时间'), findsWidgets);
    });

    testWidgets('空状态：一条安排都没有时只给一个统一说明',
        (WidgetTester tester) async {
      // 先把所有 active 安排都删掉（含 AI 建议），保留一条消息记录。
      final ArrangementStore store = ArrangementStore.instance;
      for (final Arrangement a in store.all.toList()) {
        if (a.isActive) {
          await store.removeArrangement(a.id);
        }
      }
      await openDashboard(tester);

      expect(find.text('近期没有安排'), findsOneWidget);
      expect(find.byType(ArrangementCard), findsNothing);
    });
  });
}
