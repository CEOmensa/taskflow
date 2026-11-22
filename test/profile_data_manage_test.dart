import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/ai_assistant/data/ai_chat_stats.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/profile/presentation/widgets/ai_model_status_card.dart';
import 'package:taskflow/features/profile/presentation/widgets/data_manage_grid.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 「我的」页面（策划案 2.4）。
///
/// 重点不在「有没有这些控件」，而在**诚实**：
/// - AI 模型状态必须写「未接入」，不许出现伪造的加载态或占用数字；
/// - 数据管理显示的是当前演示数据的真实条数；
/// - 「清理演示数据」是真正会生效的操作，且必须走确认弹窗。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiChatStats.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    AiChatStats.instance.resetForTest();
  });

  Future<void> openProfile(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();
  }

  testWidgets('AI 模型状态面板：写明未接入，不伪造加载态',
      (WidgetTester tester) async {
    await openProfile(tester);

    expect(find.byType(AiModelStatusCard), findsOneWidget);
    expect(find.text('未加载本地模型'), findsOneWidget);
    expect(find.text('预设规则 · 演示'), findsOneWidget);
    // 反面断言：任何「正在加载 / 已就绪 / 占用 xx MB」都不许出现。
    expect(find.textContaining('正在加载'), findsNothing);
    expect(find.textContaining('已就绪'), findsNothing);
    expect(find.textContaining('MB'), findsNothing);
  });

  testWidgets('数据管理宫格：数字是当前演示数据的真实条数',
      (WidgetTester tester) async {
    await openProfile(tester);

    expect(find.byType(DataManageGrid), findsOneWidget);

    final int tasks = DemoTaskStore.instance.total;
    final int pending = DemoInboxStore.instance.pendingCount;
    final int exams = DemoCalendarStore.instance.countOf(ArrangementType.exam);
    expect(find.textContaining('$tasks 条'), findsWidgets);
    expect(find.textContaining('$pending 条待处理'), findsOneWidget);
    expect(find.text('$exams 场'), findsOneWidget, reason: '考试格显示的是日历里真实的考试数');

    // 清单 7.2 要求八项指标，且**不可获取的不许编造**。
    for (final String label in <String>[
      '任务',
      '考试',
      '消息',
      '聊天记录',
      '偏好记忆',
      '附件空间',
      '回收站',
      'App 数据',
    ]) {
      expect(
        find.descendant(of: find.byType(DataManageGrid), matching: find.text(label)),
        findsOneWidget,
        reason: '数据管理宫格缺少「$label」格',
      );
    }
    // 三项在项目一拿不到真实数据（偏好记忆 / 附件空间 / App 数据），
    // 必须写「暂不可用」而不是给个假数字。回收站是「0 条」——这个数是真的，
    // 项目一的删除走「撤销 SnackBar」，确实没有回收站可回收。
    expect(find.text('暂不可用'), findsNWidgets(3));
    expect(find.text('0 条'), findsOneWidget);
  });

  testWidgets('清理演示数据：先确认，确认后恢复初始状态并提示',
      (WidgetTester tester) async {
    await openProfile(tester);

    // 先造一条任务，确保清理真的会改动数据。
    await DemoTaskStore.instance.add(
      DemoTaskStore.instance.items.first.copyWith(id: 'temp-1', title: '临时任务'),
    );
    await tester.pumpAndSettle();
    final int before = DemoTaskStore.instance.total;

    await tester.tap(find.textContaining('清理演示数据'));
    await tester.pumpAndSettle();

    expect(find.text('清理演示数据？'), findsOneWidget);

    await tester.tap(find.text('清理'));
    await tester.pumpAndSettle();

    // 回到播种状态：条数与「刚加过一条」时不同。
    expect(DemoTaskStore.instance.total, isNot(before));
    expect(find.textContaining('演示数据已恢复初始状态'), findsOneWidget);
  });

  testWidgets('清理演示数据：取消则数据不变', (WidgetTester tester) async {
    await openProfile(tester);

    await DemoTaskStore.instance.add(
      DemoTaskStore.instance.items.first.copyWith(id: 'temp-2', title: '临时任务'),
    );
    await tester.pumpAndSettle();
    final int before = DemoTaskStore.instance.total;

    await tester.tap(find.textContaining('清理演示数据'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(DemoTaskStore.instance.total, before);
  });

  testWidgets('完整设置列表：智能 / 基础 / 关于三组都在',
      (WidgetTester tester) async {
    await openProfile(tester);

    for (final String group in <String>['智能', '基础', '关于']) {
      expect(find.text(group), findsOneWidget, reason: '缺少「$group」分组');
    }
    for (final String item in <String>[
      'AI 模型管理',
      '学习偏好',
      '主题设置',
      '提醒与通知',
      '数据管理中心',
      '隐私说明',
      '关于我们',
    ]) {
      expect(find.text(item), findsOneWidget, reason: '缺少设置项「$item」');
    }
  });

  testWidgets('点「任务」格：跳到工作台的清单 Tab', (WidgetTester tester) async {
    await openProfile(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(DataManageGrid),
        matching: find.text('任务'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('共'), findsWidgets);
    expect(find.textContaining('项 · 演示数据'), findsWidgets);
  });

  testWidgets('点「消息」格：跳到消息 Tab 的待处理列表', (WidgetTester tester) async {
    await openProfile(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(DataManageGrid),
        matching: find.text('消息'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('待处理'), findsOneWidget);
  });

  testWidgets('小屏 + 1.35 倍字体：宫格与面板都不溢出', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(320, 640),
          textScaler: TextScaler.linear(1.35),
        ),
        child: const TaskFlowApp(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
