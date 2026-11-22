import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/features/profile/presentation/settings_pages.dart';

/// 第十二轮：两件「只有真跑起来才会发现」的事。
///
/// 1. 关于页显示的版本号一直是硬编码的 `AppConfig.version`，靠人手同步，
///    已经和 `pubspec.yaml` 漂移到 `1.0.2+3` vs `1.0.10+11`。这类字段一旦
///    不同步，内部测试包就没法靠「关于」页判断装的是哪一版，所以用测试卡住。
/// 2. 关于页「项目一范围」里原写「真实任务与课程数据」，读起来像是以后会补
///    一个课程模块；但日历分类已经收敛成考试与任务两类，课程不建管理。文案
///    必须跟着口径走，别再给用户留一个不存在的期待。
void main() {
  test('AppConfig 的版本号与 pubspec.yaml 一致', () async {
    final String pubspec = File('pubspec.yaml').readAsStringSync();
    final RegExpMatch? match = RegExp(
      r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)',
      multiLine: true,
    ).firstMatch(pubspec);

    expect(match, isNotNull, reason: 'pubspec.yaml 里找不到 version: x.y.z+n');

    expect(
      AppConfig.version,
      match!.group(1),
      reason: 'AppConfig.version 与 pubspec 的 versionName 不一致，'
          '「关于」页会显示错误的版本号',
    );
    expect(
      AppConfig.buildNumber,
      int.parse(match.group(2)!),
      reason: 'AppConfig.buildNumber 与 pubspec 的 versionCode 不一致',
    );
  });

  testWidgets('关于页的未实现清单不提课程，改为考试', (WidgetTester tester) async {
    // 关于页是一整个 ListView，「项目一范围」在比较靠下的位置，
    // 默认 800×600 视口里既滚不到也来不及建，先把视口拉高。
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const AboutPage(),
      ),
    );
    await tester.pump();

    expect(
      find.textContaining('真实任务与考试数据'),
      findsOneWidget,
      reason: '日历只剩考试与任务两类，未实现清单也该说「真实任务与考试数据」',
    );
    expect(
      find.textContaining('课程'),
      findsNothing,
      reason: '关于页任何位置都不该再出现「课程」，否则容易被读成以后有课程模块',
    );
  });

  testWidgets('关于页显示的版本与 AppConfig 一致', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const AboutPage(),
      ),
    );
    await tester.pump();

    expect(
      find.text('${AppConfig.version}+${AppConfig.buildNumber}'),
      findsOneWidget,
    );
  });
}
