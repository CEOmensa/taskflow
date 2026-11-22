import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/message_detail_sheet.dart';
import 'package:taskflow/features/profile/presentation/profile_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';
import 'support/workbench_nav.dart';

/// V2.7 B7 第十二节「设置同步」四条 + 「适配和说明」七条。
///
/// 这一组关心的是**两个入口是不是同一份状态**，以及那些「不诚实就会被
/// 一眼看穿」的文案与布局。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 21, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openApp(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
  }

  Future<void> openProfile(WidgetTester tester) async {
    final Finder entry = find.byIcon(Icons.person_outline_rounded);
    if (entry.evaluate().isNotEmpty) {
      await tester.tap(entry);
      await settle(tester);
    }
  }

  Future<void> openInbox(WidgetTester tester) async {
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  Finder inProfile(String text) => find.descendant(
        of: find.byType(ProfilePage),
        matching: find.text(text),
      );

  Finder inInbox(String text) => find.descendant(
        of: find.byType(InboxPage),
        matching: find.text(text),
      );

  Finder inSheet(String text) => find.descendant(
        of: find.byType(AppBottomSheet),
        matching: find.text(text),
      );

  group('设置同步', () {
    testWidgets('我的页面开启 AI 接管后，消息页面立即显示开启',
        (WidgetTester tester) async {
      await openApp(tester);
      await openProfile(tester);
      expect(inProfile('已关闭'), findsOneWidget);

      await tester.tap(find.byKey(const Key('profile-ai-takeover')));
      await settle(tester);
      expect(find.byType(AppBottomSheet), findsOneWidget);

      await tester.tap(find.byKey(const Key('ai-takeover-switch')));
      await settle(tester);
      // 面板内的状态行同步变了。
      expect(inSheet('已开启 · 先确认'), findsOneWidget);
      await closeSheet(tester);

      await openInbox(tester);
      expect(inInbox('已开启'), findsOneWidget);
      expect(inInbox('先确认 · 点这里调整或关闭'), findsOneWidget);
      expect(AiTakeoverStore.instance.enabled, isTrue);
    });

    testWidgets('消息页面关闭 AI 接管后，我的页面立即显示关闭',
        (WidgetTester tester) async {
      await openApp(tester);
      await openInbox(tester);

      // 消息页开启
      await tester.tap(find.byKey(const Key('inbox-ai-takeover')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai-takeover-switch')));
      await settle(tester);
      await closeSheet(tester);

      await openProfile(tester);
      expect(inProfile('已开启'), findsOneWidget);

      // 回消息页关闭
      await openInbox(tester);
      await tester.tap(find.byKey(const Key('inbox-ai-takeover')));
      await settle(tester);
      expect(inSheet('已开启 · 先确认'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ai-takeover-switch')));
      await settle(tester);
      await closeSheet(tester);

      await openProfile(tester);
      expect(inProfile('已关闭'), findsOneWidget);
      expect(AiTakeoverStore.instance.enabled, isFalse);
    });

    testWidgets('两处模式选择保持同步', (WidgetTester tester) async {
      await openApp(tester);
      await openProfile(tester);

      await tester.tap(find.byKey(const Key('profile-ai-takeover')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai-takeover-switch')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai-takeover-mode-automatic')));
      await settle(tester);
      expect(inSheet('已开启 · 全自动'), findsOneWidget);
      await closeSheet(tester);

      // 消息页看到的模式与「我的」一致
      await openInbox(tester);
      expect(inInbox('全自动 · 点这里调整或关闭'), findsOneWidget);

      // 在消息页改回「先确认」，我的页面跟着变
      await tester.tap(find.byKey(const Key('inbox-ai-takeover')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai-takeover-mode-confirm')));
      await settle(tester);
      expect(inSheet('已开启 · 先确认'), findsOneWidget);
      await closeSheet(tester);

      await openProfile(tester);
      expect(inProfile('先确认'), findsOneWidget);
      expect(AiTakeoverStore.instance.mode, AiTakeoverMode.confirm);
    });

    testWidgets('重启后默认关闭 + 先确认（内存演示，不声称已持久化）',
        (WidgetTester tester) async {
      // 先把状态改成「开 + 全自动」，再模拟一次进程重启（Store 归零）。
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);
      expect(AiTakeoverStore.instance.enabled, isTrue);

      AiTakeoverStore.instance.reset();
      expect(AiTakeoverStore.instance.enabled, isFalse);
      expect(AiTakeoverStore.instance.mode, AiTakeoverMode.confirm);

      await openApp(tester);
      await openProfile(tester);
      expect(inProfile('已关闭'), findsOneWidget);
      expect(inProfile('先确认（关闭时生效的是这个模式）'), findsOneWidget);
    });
  });

  group('说明的诚实边界', () {
    testWidgets('面板逐条写明能做什么，并说清是本地演示规则', (WidgetTester tester) async {
      await openApp(tester);
      await openProfile(tester);
      await tester.tap(find.byKey(const Key('profile-ai-takeover')));
      await settle(tester);

      // 七条能力说明里最关键的几条
      expect(
        find.textContaining('从「待处理」消息里提取安排'),
        findsOneWidget,
      );
      expect(
        find.textContaining('AI 建议不是第四类'),
        findsOneWidget,
      );
      expect(
        find.textContaining('拿不准分类时保留在待处理'),
        findsOneWidget,
      );
      expect(
        find.textContaining('不会自动删除消息'),
        findsOneWidget,
      );
      // 两句诚实声明
      expect(inSheet(AiTakeoverStore.demoBoundary), findsOneWidget);
      expect(inSheet(AiTakeoverStore.sessionNotice), findsOneWidget);

      // 不许出现「已接入真实通知 / 已加载模型」这类说法
      for (final String forbidden in <String>[
        '已接入通知监听',
        '正在监听通知',
        '已加载本地模型',
        '模型推理中',
      ]) {
        expect(find.textContaining(forbidden), findsNothing,
            reason: '不能声称做了没做的事：$forbidden');
      }
    });

    testWidgets('消息页入口不伪装成筛选 Chip，也不改消息状态',
        (WidgetTester tester) async {
      await openApp(tester);
      await openInbox(tester);

      final int pendingBefore = ArrangementStore.instance.pendingMessageCount;
      await tester.tap(find.byKey(const Key('inbox-ai-takeover')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('ai-takeover-switch')));
      await settle(tester);
      await closeSheet(tester);

      expect(ArrangementStore.instance.pendingMessageCount, pendingBefore,
          reason: '开关只管 AI，不许顺手动消息状态');
      expect(find.byType(AppBottomSheet), findsNothing);
    });
  });

  group('适配', () {
    /// 在指定宽度 / 主题 / 字号下打开「我的」并展开说明面板。
    Future<void> openProfileAt(
      WidgetTester tester, {
      required Size screen,
      bool dark = false,
      double textScale = 1.0,
      bool openSheet = true,
    }) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = screen;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: Builder(
            builder: (BuildContext context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: screen,
                textScaler: TextScaler.linear(textScale),
              ),
              child: const ProfilePage(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '「我的」页面布局溢出');

      if (openSheet) {
        await tester.tap(find.byKey(const Key('profile-ai-takeover')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '说明面板布局溢出');
      }
    }

    testWidgets('深色主题：卡片与面板都正常', (WidgetTester tester) async {
      await openProfileAt(
        tester,
        screen: const Size(400, 900),
        dark: true,
      );
      expect(find.byType(AppBottomSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('360dp 小屏：卡片与面板都不溢出', (WidgetTester tester) async {
      await openProfileAt(tester, screen: const Size(360, 640));
      expect(tester.takeException(), isNull);
    });

    testWidgets('1.35 倍字体：不裁字、不溢出', (WidgetTester tester) async {
      await openProfileAt(
        tester,
        screen: const Size(360, 640),
        textScale: 1.35,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('说明面板可以滚动', (WidgetTester tester) async {
      await openProfileAt(tester, screen: const Size(360, 640));

      final Finder scroll = find
          .descendant(
            of: find.byType(AppBottomSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      final ScrollableState state = tester.state<ScrollableState>(scroll);
      final double before = state.position.pixels;

      await tester.drag(scroll, const Offset(0, -200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(state.position.pixels, greaterThan(before));
      expect(tester.takeException(), isNull);
    });

    testWidgets('长原文 + 长来源：消息详情面板不溢出', (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final Arrangement longMessage = Arrangement(
        id: 'msg-long',
        messageId: 'msg-long',
        originalText: '辅导员：${'关于奖学金材料提交的补充说明，' * 20}',
        messageSummary: '辅导员：奖学金材料下周一前交到办公室',
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '2024级电子信息工程一班奖学金评审通知群（临时）',
          sender: '辅导员王老师',
        ),
        receivedAt: fixedNow,
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => MessageDetailSheet.show(
                    context,
                    message: longMessage,
                  ),
                  child: const Text('打开详情'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开详情'));
      await tester.pumpAndSettle();

      expect(find.byType(AppBottomSheet), findsOneWidget);
      expect(find.textContaining('奖学金材料提交的补充说明'), findsOneWidget);
      expect(find.textContaining('奖学金评审通知群'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '长原文 / 长来源溢出');
    });
  });
}
