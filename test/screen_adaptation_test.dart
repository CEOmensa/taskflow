import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/inbox/mock/inbox_mock_data.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/design_system/spacing.dart';

import 'support/workbench_nav.dart';

/// 屏幕适配验证：在无真机 / 模拟器的环境下，用 widget test 在多种逻辑分辨率
/// 和系统字体缩放下渲染五大页面，捕获 RenderFlex overflow 等布局异常。
///
/// 注意：这只是布局层验证，不能替代真机上的手势、状态栏与性能验证，
/// 具体限制见 docs/test_report.md。
void main() {
  // 演示任务源是单例：每条用例开始前重置，避免相互污染。
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
  });

  const List<Size> screens = <Size>[
    Size(360, 640),  // 小屏 / 老机型
    Size(412, 915),  // 主流全面屏
    Size(600, 960),  // 大屏 / 折叠屏外屏
  ];

  Future<void> tapTab(WidgetTester tester, IconData icon) async {
    final Finder finder = find.byIcon(icon);
    if (finder.evaluate().isEmpty) {
      return;
    }
    await tester.tap(finder.first);
    // 收集箱页有 AI 状态闪烁动画（无限循环），用 pump 而非 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final Size screen in screens) {
    testWidgets('${screen.width.toInt()}x${screen.height.toInt()} 下四大栏目无布局异常',
        (WidgetTester tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = screen * 3.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => tester.view.resetDevicePixelRatio());

      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();

      // 工作台默认页：清单
      expect(find.text('今日进度'), findsOneWidget);

      // 依次切换四个底部栏目 + 工作台的三个内部 Tab，逐页检查
      final List<IconData> tabIcons = <IconData>[
        Icons.event_note_outlined,
        Icons.auto_awesome_outlined,
        Icons.person_outline_rounded,
      ];
      for (final IconData icon in tabIcons) {
        await tapTab(tester, icon);
        expect(tester.takeException(), isNull,
            reason: '${screen.width.toInt()}x${screen.height.toInt()} 布局溢出');
      }
      for (final String label in <String>['清单', '消息']) {
        await openWorkbenchTab(tester, label);
        expect(tester.takeException(), isNull,
            reason: '${screen.width.toInt()}x${screen.height.toInt()} 工作台「$label」布局溢出');
      }
    });
  }

  testWidgets('系统字体放大 1.35 倍时页面仍可渲染',
      (WidgetTester tester) async {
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

    expect(find.text('今日进度'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // 「转为任务」面板是本项目里信息密度最高的一屏（原文 + 任务名 +
  // 截止时间 + 三个小按钮 + 说明），单独在小屏 + 大字下压一遍。
  const List<String> sheetMessageIds = <String>['msg-007', 'msg-002', 'msg-001'];

  for (final Size screen in screens) {
    testWidgets('${screen.width.toInt()}x${screen.height.toInt()} 转为任务面板无布局异常',
        (WidgetTester tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = screen * 3.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => tester.view.resetDevicePixelRatio());

      final List<InboxMessage> messages = InboxMockData.items();
      for (final String id in sheetMessageIds) {
        final InboxMessage message =
            messages.firstWhere((InboxMessage m) => m.id == id);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: MediaQuery(
            data: MediaQueryData(
              size: screen,
              devicePixelRatio: 3.0,
              textScaler: const TextScaler.linear(1.35),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: ConvertToArrangementSheet(
                  message: message,
                  // 纯布局用例：只为覆盖含图片区的小屏 / 大字体排版，不触发写入。
                  attachable: true,
                  submit: (draft, {required bool retryOnlyImages}) async {
                    throw StateError('layout-only');
                  },
                ),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull,
            reason: '$id 在 ${screen.width.toInt()} 宽 + 1.35 倍字体下布局溢出');
      }
    });
  }
}
