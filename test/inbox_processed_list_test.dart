import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/processed_messages_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/processed_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/workbench_nav.dart';

/// V2.7 B3：已处理二级列表。
///
/// 三种形态必须能一眼分开：
/// - `processed · active`：有关联安排，可以点进去看；
/// - `processed · none`：转化为已处理，没有安排；
/// - `processed · deleted`：关联安排已删除，只能重新走回收站。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openProcessed(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('inbox-processed-summary')),
      300,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(find.byKey(const Key('inbox-processed-summary')));
    await settle(tester);
    expect(find.byType(ProcessedMessagesPage), findsOneWidget);
  }

  const String convertedSeed = '实验小组：周六早上九点实验室集合'; // processed · deleted
  const String plainSeed = '记一笔：买电路实验用的面包板'; // processed · none
  const String pendingSeed = '学习委员：高数作业明天上课前交，别忘啦';

  testWidgets('二级列表：三种形态各自的标签一清二楚', (WidgetTester tester) async {
    // 造一条 processed · active：把高数作业转成清单
    await ArrangementStore.instance.convert(
      'msg-002',
      type: ArrangementType.task,
      title: '高数作业要交',
      dueAt: DateTime(2026, 11, 16, 8),
    );

    await openProcessed(tester);

    expect(find.byType(ProcessedMessageCard), findsNWidgets(3));
    // 三种关系三句话：有安排 / 没安排 / 安排被删了。
    expect(find.text('已转为清单'), findsOneWidget);
    expect(find.text('已转化为已处理'), findsOneWidget);
    expect(find.text('关联安排已删除'), findsOneWidget);

    // 已处理消息不再出现在一级页，也不会因为进了二级页就回到待处理。
    expect(ArrangementStore.instance.pendingMessageCount, 7);
    expect(find.text(pendingSeed), findsNothing);
  });

  testWidgets('有关联安排：点进详情能打开对应的清单详情',
      (WidgetTester tester) async {
    await ArrangementStore.instance.convert(
      'msg-002',
      type: ArrangementType.task,
      title: '高数作业要交',
      dueAt: DateTime(2026, 11, 16, 8),
    );
    await openProcessed(tester);

    await tester.tap(find.text('高数作业要交'));
    await settle(tester);
    expect(find.text('消息详情'), findsOneWidget);
    expect(find.textContaining('已转为清单「高数作业要交」'), findsOneWidget);

    await tester.tap(find.widgetWithText(PrimaryButton, '查看关联安排'));
    await tester.pumpAndSettle();

    expect(find.text('安排详情'), findsOneWidget);
    expect(find.text('高数作业要交'), findsWidgets);
  });

  testWidgets('已处理里删除：进回收站，二级列表随之减少',
      (WidgetTester tester) async {
    await openProcessed(tester);
    expect(find.text(plainSeed), findsOneWidget);

    await tester.tap(find.text(plainSeed));
    await settle(tester);
    await tester.tap(find.widgetWithText(SecondaryButton, '删除'));
    await settle(tester);
    await tester.tap(find.widgetWithText(PrimaryButton, '删除'));
    await settle(tester);

    final Arrangement record = ArrangementStore.instance.byMessageId('msg-005')!;
    expect(record.messageState, MessageState.recycle);
    expect(ArrangementStore.instance.recycledCount, 1);
    expect(find.text(plainSeed), findsNothing, reason: '删除后二级列表不再显示');
    expect(find.text('共 1 条'), findsOneWidget);
  });

  testWidgets('已删除安排的消息：详情说明只能经回收站重新创建',
      (WidgetTester tester) async {
    await openProcessed(tester);

    await tester.tap(find.text(convertedSeed));
    await settle(tester);

    expect(find.text('关联安排已删除'), findsWidgets);
    expect(find.text('查看关联安排'), findsNothing,
        reason: '安排已经删了，不该给一个点了没反应的入口');
    expect(find.text('转为清单'), findsNothing);
  });

  testWidgets('360dp + 1.35 倍字体 + 深色：一级页与二级页都不溢出',
      (WidgetTester tester) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    AppConfig.themeMode.value = ThemeMode.dark;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await openProcessed(tester);
    expect(tester.takeException(), isNull);
    expect(find.byType(ProcessedMessageCard), findsWidgets);

    // 返回一级页：卡片上的三个动作在窄屏大字体下不挤爆布局。
    await tester.pageBack();
    await settle(tester);
    expect(tester.takeException(), isNull);
    // 回到一级页并拉回顶部，确认窄屏下三个动作按钮排在卡片底部也没溢出。
    await tester.drag(
      pageScrollableOf(InboxPage),
      const Offset(0, 3000),
      warnIfMissed: false,
    );
    await settle(tester);
    expect(find.text('待处理'), findsOneWidget);
  });
}
