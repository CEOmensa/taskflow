import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/features/profile/presentation/settings_pages.dart';

/// 项目二收口：把「已过时 / 会误导」的表述卡在测试里。
///
/// 两条口径必须同时成立，不能只改一半：
/// 1. 图片附件**已经有本地加密保存**，不许再写成「未实现」；
/// 2. 物理真机、断电、低内存、密钥异常等**尚未验证**，不许写成已验证或已发布。
/// 规则识别同理：是本地规则分值，不是本地 AI 模型概率。
String read(String relativePath) => File(relativePath).readAsStringSync();

void main() {
  test('关于页与「我的」页不再写图片附件加密未实现', () {
    final String about =
        read('lib/features/profile/presentation/settings_pages.dart');
    final String profile =
        read('lib/features/profile/presentation/profile_page.dart');
    final String sheet =
        read('lib/features/quick_add/presentation/quick_add_sheet.dart');

    expect(about.contains('图片附件加密。'), isFalse,
        reason: '关于页仍把图片附件加密列在未实现清单里');
    expect(profile.contains('项目一没有真实附件功能'), isFalse,
        reason: '附件空间说明仍是项目一时代的旧事实');
    expect(profile.contains('图片附件加密与清理。这些都在后续项目里'), isFalse);
    expect(sheet.contains('详情页的「编辑」还是占位'), isFalse);

    expect(about.contains('图片附件在本机加密保存'), isTrue);
    expect(about.contains('物理真机'), isTrue);
    expect(about.contains('尚未验证'), isTrue);
    expect(profile.contains('完整的用户自助备份恢复与换机迁移能力'), isFalse,
        reason: '隐私说明写的是「当前没有」该能力，不应宣称已具备');
    expect(profile.contains('当前没有完整的用户自助'), isTrue);
    expect(profile.contains('删除失败时没有清除时间上界'), isTrue);
  });

  test('规则识别界面：写明本地规则、非模型推理，且不显示精确百分比', () {
    final String detailSheet = read(
      'lib/features/inbox/presentation/widgets/message_detail_sheet.dart',
    );
    final String draft =
        read('lib/features/ai_takeover/data/ai_takeover_store.dart');

    expect(detailSheet.contains('本地规则判断'), isTrue);
    expect(detailSheet.contains('不是本地 AI 模型推理'), isTrue);
    expect(detailSheet.contains('置信度'), isFalse,
        reason: '规则分值不该再以「置信度 xx%」呈现成模型概率');
    expect(detailSheet.contains('规则匹配'), isTrue);
    expect(draft.contains('confidenceLabel'), isFalse,
        reason: '对外展示的精确百分比 getter 必须移除');
    expect(draft.contains('ruleMatchLabel'), isTrue);
    expect(detailSheet.contains('确认并设置安排'), isTrue,
        reason: '人工确认 / 修改结果入口必须保留');
  });

  testWidgets('关于页实际渲染：已实现与未验证两句话都看得到',
      (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 2600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: const AboutPage(),
    ));
    // 关于页是长列表，滚到「当前范围」那张卡再断言。
    await tester.pump();
    await tester.scrollUntilVisible(
      find.textContaining('图片附件在本机加密保存'),
      300,
    );
    await tester.pump();

    expect(find.textContaining('图片附件在本机加密保存'), findsOneWidget);
    expect(find.textContaining('物理真机'), findsOneWidget);
    expect(find.textContaining('尚未验证'), findsOneWidget);
    expect(find.textContaining('图片附件加密。'), findsNothing);
  });
}
