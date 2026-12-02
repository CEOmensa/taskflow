import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/notifications/presentation/notification_settings_page.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_notification_gateway.dart';
import 'support/workbench_nav.dart';

/// 项目五：界面这一侧的**诚实度**。
///
/// 三组断言各守一件事：
///
/// 1. 设置页在四种真实状态下说的事实，不是"已开启"这种安慰话；
/// 2. 消息页的提示条只在用户**确实需要做点什么**时出现，其余时候页面干净；
/// 3. 消息详情只在"这条是从系统通知收来的"时多出「接收方式」那一块。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 0);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    NotificationIngest.detachForTest();
  });

  /// 消息卡片上的过程动画是无限循环的，`pumpAndSettle` 等不到静止。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    tester.binding.platformDispatcher.localeTestValue =
        const Locale('zh', 'CN');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Future<void> openDetail(WidgetTester tester, String summary) async {
    final Finder card = find.text(summary).first;
    await tester.ensureVisible(card);
    await settle(tester);
    await tester.tap(card);
    await settle(tester);
    expect(find.byType(AppBottomSheet), findsOneWidget);
  }

  /// 设置页整页渲染。
  ///
  /// 外面必须套一层 [Scaffold]：`AppScaffold` 刻意**不创建** Scaffold
  /// （整个 App 只有一个，由 AppShell 提供），而 `AppFeedback` 要靠
  /// ScaffoldMessenger 弹 SnackBar。单独 pump 这一页时不补这一层，
  /// 凡是会弹提示的用例都会在 `showSnackBar` 处断言失败。
  ///
  /// 默认给一块**够高**的画布：这一页是 ListView，来源开关在页尾，
  /// 780 高会让一多半断言都得先滚动。滚动本身另有专门用例（小屏那条）。
  Future<void> pumpSettings(
    WidgetTester tester,
    FakeNotificationListenerGateway gateway, {
    Brightness brightness = Brightness.light,
    Size size = const Size(400, 1800),
    double textScale = 1.0,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(brightness),
        home: Scaffold(
          body: MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: NotificationSettingsPage(gateway: gateway),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  FakeNotificationListenerGateway gatewayWith({
    bool supported = true,
    bool granted = false,
    bool connected = false,
    List<String> sources = const <String>[],
    Set<String> installed = const <String>{},
    Map<String, String?> labels = const <String, String?>{},
    int acceptedTotal = 0,
    int droppedTotal = 0,
    int droppedInSession = 0,
    String? lastError,
    int legacyHeldBack = 0,
    bool legacyHalted = false,
  }) {
    final FakeNotificationListenerGateway gateway =
        FakeNotificationListenerGateway();
    gateway.auth = NotificationAuthorization(
      supported: supported,
      granted: granted,
      connected: connected,
      acceptedTotal: acceptedTotal,
      droppedTotal: droppedTotal,
      droppedInSession: droppedInSession,
      lastError: lastError,
      legacyHeldBack: legacyHeldBack,
      legacyHalted: legacyHalted,
    );
    gateway.sources = List<String>.of(sources);
    gateway.installed = installed;
    gateway.labels = labels;
    return gateway;
  }

  bool switchValue(WidgetTester tester, String packageName) {
    return tester
        .widget<Switch>(
          find.byKey(Key('notification-source-switch-$packageName')),
        )
        .value;
  }

  group('设置页：四种真实状态', () {
    testWidgets('未授权：写「未授权」、标「未收集」，按钮是「去系统设置开启」',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith();

      await pumpSettings(tester, gateway);

      expect(find.text(NotificationAuthState.revoked.label), findsOneWidget);
      expect(find.text('未收集'), findsOneWidget);
      expect(find.text('收集中'), findsNothing);
      expect(find.text('去系统设置开启'), findsOneWidget);
      // 没权限就别给「同步当前通知」这个假入口。
      final OutlinedButton sync = tester.widget<OutlinedButton>(
        find.byKey(const Key('notification-sync-active')),
      );
      expect(sync.onPressed, isNull);
    });

    testWidgets('旧队列有条目被挡：说清"已搬进新队列、暂不收取"',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'legacy_progress_unreadable',
        legacyHeldBack: 2,
        legacyHalted: true,
      );

      await pumpSettings(tester, gateway);

      // 只有"最近一次异常：legacy_progress_unreadable"是不够的：
      // 用户看不出那几条内容在哪、为什么迟迟不出现。
      expect(find.textContaining('另有 2 条旧版本内容已搬入新队列'), findsOneWidget);
      expect(find.textContaining('暂不收取'), findsOneWidget);
      expect(find.textContaining('内容未丢失'), findsOneWidget);
      expect(find.textContaining('最近一次异常'), findsOneWidget);
      // 停住的那几种不会自己恢复，不能写"等补记之后就会收取"。
      expect(find.textContaining('等迁移把进度补记上'), findsNothing);
    });

    testWidgets('进度本身可信、只是没记上：措辞是"等补记之后才会收取"',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'legacy_progress_unwritable',
        legacyHeldBack: 1,
      );

      await pumpSettings(tester, gateway);

      expect(find.textContaining('等迁移把进度补记上之后才会收取'), findsOneWidget);
      expect(
        find.textContaining('因迁移进度无法验证完整性'),
        findsNothing,
        reason: '这一档进度是完整的，说"无法验证"与事实不符',
      );
    });

    testWidgets('副本核对不上：界面翻成人话，不直接甩错误码',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'legacy_rebuild_unproven',
        legacyHeldBack: 2,
        legacyHalted: true,
      );

      await pumpSettings(tester, gateway);

      expect(
        find.textContaining('暂存里的副本无法确认完整'),
        findsOneWidget,
        reason: '用户看不懂 legacy_rebuild_unproven，但必须知道为什么停住',
      );
      expect(
        find.textContaining('legacy_rebuild_unproven'),
        findsNothing,
        reason: '错误码是给日志看的，不该当成给用户的话',
      );
      expect(find.textContaining('旧内容原样保留'), findsOneWidget);
      // 也不能顺手承诺"下次会好"。
      expect(find.textContaining('下次会再试'), findsNothing);
    });

    testWidgets('格式处理不了：说"至少一条、格式不支持"，不说成进度损坏',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'legacy_content_unsupported',
        legacyHeldBack: 1,
        legacyHalted: true,
      );

      await pumpSettings(tester, gateway);

      expect(find.textContaining('至少一条旧内容的格式当前版本处理不了'), findsOneWidget);
      // 与迁移进度是两回事：说成"进度无法验证"会把人引去核对进度。
      expect(
        find.textContaining('迁移进度无法验证'),
        findsNothing,
        reason: '格式不支持不是进度损坏',
      );
      // 也不许说成"本轮一条都没搬"——暂停之前搬好的行照常收取。
      expect(find.textContaining('此前已搬好的条目照常收取'), findsOneWidget);
    });

    testWidgets('首次迁移分不清：界面说"无法判断"，不甩错误码也不猜是哪一种',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'legacy_first_run_ambiguous',
        legacyHeldBack: 2,
        legacyHalted: true,
      );

      await pumpSettings(tester, gateway);

      expect(find.textContaining('无法判断是新升级还是进度丢失'), findsOneWidget);
      expect(
        find.textContaining('legacy_first_run_ambiguous'),
        findsNothing,
        reason: '错误码是给日志看的',
      );
      expect(find.textContaining('旧内容原样保留'), findsOneWidget);
      // 两种历史分不开，就不能替用户选一种说法。
      expect(find.textContaining('下次会再试'), findsNothing);
    });

    testWidgets('没有被挡的条目：不多写一句', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        lastError: 'write_failed',
      );

      await pumpSettings(tester, gateway);

      expect(find.textContaining('已搬入新队列'), findsNothing);
    });

    testWidgets('已授权但服务没连上：这是正常档，不能说成已开收集',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: false);

      await pumpSettings(tester, gateway);

      expect(
        find.text(NotificationAuthState.grantedNotConnected.label),
        findsOneWidget,
      );
      expect(find.text('已授权 · 服务已连接'), findsNothing);
      expect(find.text('未收集'), findsOneWidget, reason: '服务没连上就收不到');
      expect(find.textContaining('系统还没把服务连上'), findsOneWidget);
      // 已经授权了，按钮文案换成「查看系统设置」。
      expect(find.text('查看系统设置'), findsOneWidget);
    });

    testWidgets('已连接：标「收集中」', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        sources: <String>['com.tencent.mm'],
      );

      await pumpSettings(tester, gateway);

      expect(find.text(NotificationAuthState.connected.label), findsOneWidget);
      expect(find.text('收集中'), findsOneWidget);
    });

    testWidgets('环境不支持：说清楚不支持，且不给来源开关', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(supported: false);

      await pumpSettings(tester, gateway);

      expect(
        find.text(NotificationAuthState.unsupported.label),
        findsOneWidget,
      );
      final FilledButton button = tester.widget<FilledButton>(
        find.byKey(const Key('notification-open-settings')),
      );
      expect(button.onPressed, isNull, reason: '没有通道，点开系统设置也白搭');
      // 来源区块整段不出现：这一档功能根本不存在。
      expect(find.text('收集哪些应用'), findsNothing);
      expect(
        find.byKey(const Key('notification-source-switch-com.tencent.mm')),
        findsNothing,
      );
    });

    testWidgets('点「去系统设置开启」真的调了原生', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith();
      await pumpSettings(tester, gateway);

      await tester.tap(find.byKey(const Key('notification-open-settings')));
      await tester.pump();

      expect(gateway.settingsOpened, isTrue);
    });

    testWidgets('累计已收 / 丢弃计数如实显示', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        acceptedTotal: 37,
        droppedTotal: 4,
        droppedInSession: 2,
      );

      await pumpSettings(tester, gateway);

      expect(find.textContaining('累计已收 37 条'), findsOneWidget);
      expect(find.textContaining('累计丢弃 4 条'), findsOneWidget);
      expect(find.textContaining('本次 2 条'), findsOneWidget);
    });
  });

  group('设置页：边界说明', () {
    testWidgets('页首必须写「不能读取内部完整聊天记录」', (WidgetTester tester) async {
      await pumpSettings(tester, gatewayWith());

      expect(
        find.textContaining('不能读取微信、QQ 等应用内部的完整聊天记录'),
        findsOneWidget,
        reason: '这句话是用户判断"我到底给了什么权限"的唯一依据',
      );
      expect(find.textContaining('只读取 Android 系统通知栏里'), findsOneWidget);
      expect(find.textContaining('拿不到的字段显示「未提供」'), findsOneWidget);
      expect(find.textContaining('应用没有联网权限'), findsOneWidget);
    });

    testWidgets('页尾说明关闭来源的后果：已保存的不删', (WidgetTester tester) async {
      await pumpSettings(tester, gatewayWith(granted: true, connected: true));

      expect(
        find.textContaining('已经保存的消息不会自动删除'),
        findsOneWidget,
      );
    });
  });

  group('设置页：来源开关', () {
    testWidgets('默认一个来源都不勾', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: true);

      await pumpSettings(tester, gateway);

      for (final String pkg in <String>[
        'com.tencent.mm',
        'com.tencent.mobileqq',
        'com.chaoxing.mobile',
      ]) {
        expect(switchValue(tester, pkg), isFalse, reason: '$pkg 不该默认开');
      }
      expect(find.text('当前不收集任何来源'), findsOneWidget);
      expect(gateway.sources, isEmpty);
    });

    testWidgets('打开一个来源：写进原生白名单', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: true);
      await pumpSettings(tester, gateway);

      await tester.tap(
        find.byKey(const Key('notification-source-switch-com.tencent.mm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(gateway.sources, <String>['com.tencent.mm']);
      expect(switchValue(tester, 'com.tencent.mm'), isTrue);
      expect(find.text('已选 1 个来源'), findsOneWidget);
    });

    testWidgets('关掉一个来源：立即变灰，并说明已保存的消息不删',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        sources: <String>['com.tencent.mm'],
      );
      // 先种一条已存消息：关来源不该动它。
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'notif-keep-1',
          summary: '高数群',
          detail: '李四：明天交作业',
          receivedAt: fixedNow,
          status: MessageStatus.review,
        ),
        captureChannel: CaptureChannel.notification,
      );

      await pumpSettings(tester, gateway);
      expect(switchValue(tester, 'com.tencent.mm'), isTrue);

      await tester.tap(
        find.byKey(const Key('notification-source-switch-com.tencent.mm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(switchValue(tester, 'com.tencent.mm'), isFalse);
      expect(gateway.sources, isEmpty);
      expect(
        find.textContaining('已经保存的消息不会自动删除'),
        findsWidgets,
      );
      expect(
        ArrangementStore.instance.byMessageId('notif-keep-1'),
        isNotNull,
        reason: '关闭来源不等于删除历史消息',
      );

      // 让 SnackBar 走完，别把定时器留给下一个用例。
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('没装的应用照常列出，但标「未安装」', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        installed: <String>{'com.tencent.mm'},
      );

      await pumpSettings(tester, gateway);

      expect(find.text('微信'), findsOneWidget);
      expect(find.text('钉钉'), findsOneWidget);
      // 8 个内置来源里只有微信装了 → 7 个「未安装」标记。
      expect(find.text('未安装'), findsNWidgets(7));
    });

    testWidgets('清单外的包名用系统给的应用名，不写「其他应用」',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        sources: <String>['com.example.chat'],
        installed: <String>{'com.example.chat'},
        labels: <String, String?>{'com.example.chat': '某聊天'},
      );

      await pumpSettings(tester, gateway);

      expect(find.text('某聊天'), findsOneWidget);
      expect(
        find.text('其他应用'),
        findsOneWidget,
        reason: '页面上只有"手动添加"那张卡的标题叫这个；'
            '来源名不能退化成一个比真名更含糊的词',
      );
      // 包名照旧显示在下方，用户能确认加的是哪个。
      expect(find.text('com.example.chat'), findsOneWidget);
    });
  });

  group('设置页：手动添加来源', () {
    testWidgets('包名不带点号：拦住，不写白名单', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: true);
      await pumpSettings(tester, gateway);

      await tester.enterText(
        find.byKey(const Key('notification-manual-package')),
        'wechat',
      );
      await tester.tap(find.byKey(const Key('notification-manual-add')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('带点号'), findsOneWidget);
      expect(gateway.sources, isEmpty);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('合法包名：加进白名单并出现在列表里', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: true);
      await pumpSettings(tester, gateway);

      await tester.enterText(
        find.byKey(const Key('notification-manual-package')),
        'com.example.chat',
      );
      await tester.tap(find.byKey(const Key('notification-manual-add')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(gateway.sources, <String>['com.example.chat']);
      expect(
        find.byKey(const Key('notification-source-switch-com.example.chat')),
        findsOneWidget,
      );
    });

    testWidgets('加过又关掉：这一条仍留在列表里，能直接再打开', (
      WidgetTester tester,
    ) async {
      // 回归：来源列表 = 内置清单 + 已勾选包名。手动加的包名一关就从列表消失，
      // 想再打开只能重新背一遍包名。这次停留期间应当还留着。
      final FakeNotificationListenerGateway gateway =
          gatewayWith(granted: true, connected: true);
      await pumpSettings(tester, gateway);

      await tester.enterText(
        find.byKey(const Key('notification-manual-package')),
        'com.example.chat',
      );
      await tester.tap(find.byKey(const Key('notification-manual-add')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final Finder tile = find.byKey(
        const Key('notification-source-switch-com.example.chat'),
      );
      expect(tile, findsOneWidget);

      // 关掉它。
      await tester.tap(tile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(gateway.sources, isEmpty);
      expect(
        tile,
        findsOneWidget,
        reason: '刚加过又关掉的来源不该从列表里消失',
      );
      final Switch toggle = tester.widget<Switch>(tile);
      expect(toggle.value, isFalse);

      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('设置页：同步当前通知', () {
    testWidgets('点一次只收一遍，收进来的标成系统通知来源',
        (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        sources: <String>['com.tencent.mm'],
        installed: <String>{'com.tencent.mm'},
      );
      gateway.queue = <CapturedNotification>[
        capturedNotification(title: '高数群', text: '李四：明天交作业'),
      ];
      NotificationIngest.attach(
        gateway: gateway,
        receipts: InMemoryNotificationReceiptRepository(),
      );

      await pumpSettings(tester, gateway);
      await tester.tap(find.byKey(const Key('notification-sync-active')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(gateway.syncCalls, 1, reason: '点一次只同步一次，后台不许自己扫');
      final List<Arrangement> notifications = ArrangementStore.instance.messages
          .where(
            (Arrangement a) => a.captureChannel == CaptureChannel.notification,
          )
          .toList(growable: false);
      expect(notifications, hasLength(1));
      expect(notifications.single.originalText, '李四：明天交作业');
      expect(find.text('新增 1 条'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('未授权时按钮是灰的，点不动', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith();

      await pumpSettings(tester, gateway);
      final OutlinedButton button = tester.widget<OutlinedButton>(
        find.byKey(const Key('notification-sync-active')),
      );

      expect(button.onPressed, isNull);
    });
  });

  group('设置页：深色 / 小屏 / 放大字体', () {
    testWidgets('360×640、1.35 倍字体、深色：不溢出', (WidgetTester tester) async {
      final FakeNotificationListenerGateway gateway = gatewayWith(
        granted: true,
        connected: true,
        sources: <String>['com.tencent.mm'],
        installed: <String>{'com.tencent.mm'},
        labels: <String, String?>{'com.tencent.mm': '一个名字特别长的聊天应用'},
        acceptedTotal: 128,
        droppedTotal: 9,
      );

      await pumpSettings(
        tester,
        gateway,
        brightness: Brightness.dark,
        size: const Size(360, 640),
        textScale: 1.35,
      );

      expect(tester.takeException(), isNull);
      // 小屏下页尾内容在视口外，滚动到底再看来源开关是否还在。
      await tester.scrollUntilVisible(
        find.byKey(const Key('notification-source-switch-com.tencent.mm')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('notification-source-switch-com.tencent.mm')),
        findsOneWidget,
      );
    });
  });

  group('消息页提示条：只在需要用户做点什么时出现', () {
    const MethodChannel channel = kNotificationListenerChannel;
    final TestDefaultBinaryMessengerBinding binding =
        TestDefaultBinaryMessengerBinding.instance;

    void mockChannel({
      required Map<String, Object?> status,
      List<String> sources = const <String>[],
    }) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (MethodCall call) async {
          switch (call.method) {
            case 'getStatus':
              return status;
            case 'getSources':
              return <String, Object?>{'enabled': sources};
            case 'appLabels':
              return <String, Object?>{
                'labels': <String, Object?>{},
                'installed': <String, Object?>{},
              };
            case 'drain':
              return <Object?>[];
          }
          return null;
        },
      );
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    }

    testWidgets('未授权：提示「通知收集未开启」，并说明不开启也能手动导入',
        (WidgetTester tester) async {
      mockChannel(
        status: <String, Object?>{'granted': false, 'connected': false},
      );
      await openInbox(tester);

      expect(find.byKey(const Key('inbox-notification-hint')), findsOneWidget);
      expect(find.text('通知收集未开启'), findsOneWidget);
      expect(find.textContaining('不开启也能手动导入'), findsOneWidget);
    });

    testWidgets('已授权未连接：说这是正常现象，别反复开关',
        (WidgetTester tester) async {
      mockChannel(
        status: <String, Object?>{'granted': true, 'connected': false},
      );
      await openInbox(tester);

      expect(find.text('通知已授权，等待系统连接'), findsOneWidget);
      expect(find.textContaining('稍等片刻'), findsOneWidget);
    });

    testWidgets('已连接但没选来源：提示去选来源', (WidgetTester tester) async {
      mockChannel(
        status: <String, Object?>{'granted': true, 'connected': true},
        sources: const <String>[],
      );
      await openInbox(tester);

      expect(find.text('已开启收集，但还没选择来源'), findsOneWidget);
    });

    testWidgets('一切正常：页面保持干净，不出现提示条', (WidgetTester tester) async {
      mockChannel(
        status: <String, Object?>{'granted': true, 'connected': true},
        sources: <String>['com.tencent.mm'],
      );
      await openInbox(tester);

      expect(find.byKey(const Key('inbox-notification-hint')), findsNothing);
    });

    testWidgets('没有原生通道（测试环境）：同样不出现提示条',
        (WidgetTester tester) async {
      await openInbox(tester);

      expect(find.byKey(const Key('inbox-notification-hint')), findsNothing);
    });
  });

  group('消息详情：接收方式', () {
    testWidgets('系统通知收来的消息：原文 + 接收方式 + 系统标题 + 本地标题，且写明边界',
        (WidgetTester tester) async {
      const String summary = '明天高数作业记得交到第三章';
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'notif-detail-1',
          origin: const MessageOrigin(
            app: MessageSource.wechat,
            appName: '微信',
            type: MessageSourceType.group,
            groupName: '2024级高数A班学习交流群',
            sender: '李四',
          ),
          summary: summary,
          detail: '李四：明天高数作业记得交到第三章',
          receivedAt: fixedNow,
          status: MessageStatus.review,
          notificationTitle: '2024级高数A班学习交流群',
        ),
        captureChannel: CaptureChannel.notification,
      );

      await openInbox(tester);
      await openDetail(tester, summary);

      expect(find.text('接收方式'), findsOneWidget);
      expect(
        find.text('Android 系统通知（通知栏实际展示的内容）'),
        findsOneWidget,
      );
      // 系统原始标题是群名：作为来源信息展示，不当摘要。
      expect(find.text('系统标题'), findsOneWidget);
      expect(find.text('2024级高数A班学习交流群'), findsWidgets);
      // 卡片上那行字是本地生成的，单独一行并说明用途。
      expect(find.text('列表标题'), findsOneWidget);
      expect(find.text(summary), findsWidgets);
      expect(
        find.textContaining('内容来自系统通知，可能不完整'),
        findsOneWidget,
      );
      expect(
        find.textContaining('不会读取应用内部的完整聊天记录'),
        findsOneWidget,
      );
    });

    testWidgets('详情里的「来源应用」显示包名映射出的应用名，不是枚举标签', (
      WidgetTester tester,
    ) async {
      // 回归：模拟器走查时发现 `com.android.shell` 这类「其他应用」来源，
      // 卡片上写着「Shell」而详情写着「其他应用」，同一页自相矛盾。
      // 根因是详情块用了 `origin.app?.label` 而不是 `origin.appLabel`。
      const String summary = '未在目录里的应用发来一条消息（唯一标题）';
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'notif-detail-other-app',
          origin: const MessageOrigin(
            app: MessageSource.other,
            appName: 'Shell',
          ),
          summary: summary,
          detail: '李四：明天高数作业记得交到第三章',
          receivedAt: fixedNow,
          status: MessageStatus.review,
        ),
        captureChannel: CaptureChannel.notification,
      );

      await openInbox(tester);
      await openDetail(tester, summary);

      expect(find.text('来源应用'), findsOneWidget);
      expect(find.text('Shell'), findsWidgets);
      expect(
        find.text('其他应用'),
        findsNothing,
        reason: '包名能映射出应用名时，不该退回枚举标签',
      );
    });

    testWidgets('系统通知缺发送人 / 群名时写「未提供」，与「未填」分开', (
      WidgetTester tester,
    ) async {
      // 「系统没给」和「我们没填」不是一回事：前者是通知栏本来就没有这一项，
      // 后者是手动录入时漏了。用词混在一起，用户会以为是我们丢数据。
      const String summary = '系统通知里没有发送人的消息（唯一标题）';
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'notif-detail-missing-fields',
          origin: const MessageOrigin(
            app: MessageSource.other,
            appName: 'Shell',
          ),
          summary: summary,
          detail: '明天考试注意事项：带学生证和 2B 铅笔。',
          receivedAt: fixedNow,
          status: MessageStatus.review,
          notificationTitle: '小明',
        ),
        captureChannel: CaptureChannel.notification,
      );

      await openInbox(tester);
      await openDetail(tester, summary);

      expect(find.text('发送人未提供'), findsOneWidget);
      expect(find.text('来源类型未提供'), findsOneWidget);
      expect(
        find.text('发送人未知'),
        findsNothing,
        reason: '系统通知走「未提供」，不要和手动录入的「未知」混用',
      );

      // 转清单面板是另一条组件路径，口径必须一样，否则同一句话在两次
      // 打开时说法不同。
      final Finder convert = find
          .descendant(
            of: find.byType(AppBottomSheet),
            matching: find.text('转为清单'),
          )
          .first;
      await tester.ensureVisible(convert);
      await settle(tester);
      await tester.tap(convert);
      await tester.pumpAndSettle();

      expect(find.text('发送人未提供'), findsOneWidget);
      expect(find.text('发送人未知'), findsNothing);
    });

    testWidgets('手动录入的消息没有「接收方式」这一块', (WidgetTester tester) async {
      const String summary = '买一块面包板（唯一标题）';
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'manual-detail-1',
          summary: summary,
          detail: '买一块面包板',
          receivedAt: fixedNow,
          status: MessageStatus.review,
        ),
      );

      await openInbox(tester);
      await openDetail(tester, summary);

      expect(find.text('接收方式'), findsNothing);
      expect(find.text('系统标题'), findsNothing);
      expect(find.text('列表标题'), findsNothing);
    });
  });
}
