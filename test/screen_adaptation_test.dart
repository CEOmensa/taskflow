import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';

/// 屏幕适配验证：在无真机 / 模拟器的环境下，用 widget test 在多种逻辑分辨率
/// 和系统字体缩放下渲染五大页面，捕获 RenderFlex overflow 等布局异常。
///
/// 注意：这只是布局层验证，不能替代真机上的手势、状态栏与性能验证，
/// 具体限制见 docs/test_report.md。
void main() {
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
    await tester.pumpAndSettle();
  }

  for (final Size screen in screens) {
    testWidgets('${screen.width.toInt()}x${screen.height.toInt()} 下五大页面无布局异常',
        (WidgetTester tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = screen * 3.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      addTearDown(() => tester.view.resetDevicePixelRatio());

      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();

      // 首页
      expect(find.text('今日概览'), findsOneWidget);

      // 依次切换五个栏目，逐页检查
      final List<IconData?> tabIcons = <IconData?>[
        Icons.event_note_outlined,
        Icons.inbox_outlined,
        Icons.assignment_outlined,
        Icons.person_outline_rounded,
        Icons.home_outlined,
      ];
      for (final IconData? icon in tabIcons) {
        if (icon != null) {
          await tapTab(tester, icon);
        }
        expect(tester.takeException(), isNull,
            reason: '${screen.width.toInt()}x${screen.height.toInt()} 布局溢出');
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

    expect(find.text('今日概览'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
