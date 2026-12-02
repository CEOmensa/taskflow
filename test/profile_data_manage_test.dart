import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/profile/presentation/widgets/ai_model_status_card.dart';
import 'package:taskflow/features/profile/presentation/widgets/data_manage_grid.dart';

/// 「我的」页面（策划案 2.4）。
///
/// 重点不在「有没有这些控件」，而在**诚实**：
/// - AI 模型状态必须写「未接入」，不许出现伪造的加载态或占用数字；
/// - 撤掉的入口只代表**不再展示**，不代表底层功能或数据被删除；
/// - 通知收集与回收站这两个真实能力，入口必须一直在。
///
/// ## 本轮（2026-12-02）范围收口
///
/// 移除了：学习偏好占位入口、数据管理统计宫格 + 「清理演示数据」按钮、
/// 数据管理中心占位入口（以及上一轮的基础提醒占位入口）。
/// **保留**：回收站独立入口、通知监听、AI 模型管理 / AI 自动化 / AI 接管、
/// 主题设置、隐私说明、关于我们。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 15, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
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

  testWidgets('完整设置列表：智能 / 基础 / 关于三组都在',
      (WidgetTester tester) async {
    await openProfile(tester);

    for (final String group in <String>['智能', '基础', '关于']) {
      expect(find.text(group), findsOneWidget, reason: '缺少「$group」分组');
    }
    for (final String item in <String>[
      'AI 模型管理',
      'AI 自动化',
      // 「通知监听」是**通知收集**的入口（授权引导 + 来源选择 + 同步），
      // 不属于被取消的基础提醒，所以它必须还在这里。
      '通知监听',
      '主题设置',
      // 「回收站」原来是数据管理宫格里的一张卡。宫格撤了，但**恢复能力不能
      // 跟着界面一起消失**，所以它作为独立入口留在「基础」分组。
      '回收站',
      '隐私说明',
      '关于我们',
    ]) {
      expect(find.text(item), findsOneWidget, reason: '缺少设置项「$item」');
    }
  });

  testWidgets('本轮撤下的占位入口与统计宫格都不在了',
      (WidgetTester tester) async {
    await openProfile(tester);

    for (final String gone in <String>[
      // 基础提醒：负责人 2026-12-02 决定本期取消。
      '提醒与通知',
      '本地提醒（后续版本）',
      // 学习偏好：负责人决定本期从「我的」页面移除。
      '学习偏好',
      // 数据管理中心：只讲未来的「查看占用与清理」，本期移除。
      '数据管理中心',
      // 数据管理统计宫格与它里面的「清理演示数据」按钮整块撤下。
      '清理演示数据（恢复初始状态）',
    ]) {
      expect(find.text(gone), findsNothing, reason: '「$gone」应该已经撤下');
    }
    expect(
      find.byType(DataManageGrid),
      findsNothing,
      reason: '数据管理统计宫格整块撤下',
    );
    expect(
      find.textContaining('清理演示数据'),
      findsNothing,
      reason: '入口撤了，页面里也不该再出现这个按钮',
    );
  });

  testWidgets('通知收集与回收站两个真实入口都还在',
      (WidgetTester tester) async {
    await openProfile(tester);

    expect(
      find.text('通知监听'),
      findsOneWidget,
      reason: '通知收集是另一项能力，入口必须保留',
    );
    expect(
      find.text('回收站'),
      findsOneWidget,
      reason: '回收站改成独立入口，不能因为宫格撤了就没了',
    );
  });

  testWidgets('点「回收站」：进的是真回收站页面，不是占位页',
      (WidgetTester tester) async {
    await openProfile(tester);

    await tester.tap(find.text('回收站'));
    await tester.pumpAndSettle();

    // 真页面的空态文案：出现它就说明路由走对了。
    expect(find.text('回收站是空的'), findsOneWidget);
    // 占位页统一文案：出现它就说明点进了占位页，恢复能力等于没了。
    expect(
      find.textContaining('该功能将在后续版本开放'),
      findsNothing,
      reason: '回收站是已实现的功能，点进去必须是真页面',
    );
  });

  testWidgets('帮助与已知限制：只说当前不发定时提醒，不再承诺后续交付',
      (WidgetTester tester) async {
    await openProfile(tester);

    await tester.tap(find.text('帮助与已知限制'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('按安排时间主动发送定时通知'),
      findsOneWidget,
      reason: '要如实说明当前的行为',
    );
    expect(
      find.textContaining('系统通知收集'),
      findsOneWidget,
      reason: '不能把"没有定时提醒"写成"没有通知收集"',
    );
    expect(
      find.textContaining('会在后续项目交付'),
      findsNothing,
      reason: '不能再承诺后续交付定时提醒',
    );
    // 入口撤了，帮助页就不能再让用户去找那个按钮。
    expect(
      find.textContaining('清理演示数据'),
      findsNothing,
      reason: '「清理演示数据」按钮已撤，帮助页不能还这么写',
    );
    // 数据安全说明必须还在。
    expect(
      find.textContaining('本地加密数据库'),
      findsWidgets,
      reason: '数据保存在本机加密库这件事必须继续写清楚',
    );
    expect(
      find.textContaining('备份恢复'),
      findsWidgets,
      reason: '自助备份恢复与换机迁移当前不提供，要如实说明',
    );
  });

  testWidgets('小屏 + 1.35 倍字体：面板与设置列表都不溢出',
      (WidgetTester tester) async {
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
