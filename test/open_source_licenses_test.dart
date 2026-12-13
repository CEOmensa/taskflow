import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/about/data/third_party_licenses.dart';
import 'package:taskflow/features/about/presentation/open_source_licenses_page.dart';

/// 许可声明是**分发义务**，不是文档装饰。
///
/// 这里锁三件事：
/// 1. 应用内那份 MIT 文本与 `third_party/LICENSE-llama.cpp` 逐字一致；
/// 2. 页面上真的能看到版权行与许可正文（不是只有个标题）；
/// 3. 「代码许可」与「模型权重」分开写，不能让人以为模型也遵循 MIT。
void main() {
  group('llama.cpp 许可文本', () {
    test('与仓库里的 LICENSE-llama.cpp 逐字一致', () {
      final File file = File('third_party/LICENSE-llama.cpp');
      expect(file.existsSync(), isTrue,
          reason: 'third_party/LICENSE-llama.cpp 缺失：MIT 要求随副本分发声明');

      String normalize(String s) => s.replaceAll('\r\n', '\n').trim();

      expect(
        normalize(kLlamaCppLicenseText),
        normalize(file.readAsStringSync()),
        reason: 'Dart 常量与仓库里的许可文件不一致，改一处漏一处',
      );
    });

    test('包含版权行与关键条款，不是占位符', () {
      expect(kLlamaCppLicenseText, contains('MIT License'));
      expect(kLlamaCppLicenseText,
          contains('Copyright (c) 2023-2026 The ggml authors'));
      expect(kLlamaCppLicenseText, contains('Permission is hereby granted'));
      expect(kLlamaCppLicenseText, contains('WITHOUT WARRANTY OF ANY KIND'));
    });

    test('版本常量与 README 口径一致', () {
      expect(kLlamaCppTag, 'b12939');
      expect(kLlamaCppCommit, '0df40737cdbfc607aab2f21a5b75eec6d36be656');
      expect(kLlamaCppArtifact, 'libtaskflow_llm.so');
    });
  });

  group('许可页', () {
    Future<void> pumpPage(WidgetTester tester) async {
      // 许可原文很长，默认 800×600 的测试窗口只会渲染到第一张卡片；
      // 撑高画布让后面的章节也进构建范围，避免"没找到"其实是没滚到。
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: OpenSourceLicensesPage()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('能看到 llama.cpp 的 MIT 原文与版权行', (WidgetTester tester) async {
      await pumpPage(tester);

      expect(find.text('本地推理引擎'), findsOneWidget);
      expect(find.textContaining('MIT'), findsWidgets);
      // SelectableText 的正文在语义树里查不到精确文本，直接按内容找。
      expect(
        find.byWidgetPredicate(
          (Widget w) =>
              w is SelectableText && w.data!.contains('The ggml authors'),
        ),
        findsOneWidget,
        reason: '许可正文没渲染出来',
      );
    });

    testWidgets('模型权重单独说明，不混进代码许可', (WidgetTester tester) async {
      await pumpPage(tester);

      expect(find.text('模型权重不属于上面这些许可'), findsOneWidget);
      expect(find.textContaining('模型权重不随应用分发'), findsOneWidget);
      // 依赖清单里不能出现 .gguf 之类的"组件"。
      for (final DependencyNotice notice in kDependencyNotices) {
        expect(notice.name.contains('gguf'), isFalse);
      }
    });

    testWidgets('依赖清单包含直接随包分发的三条', (WidgetTester tester) async {
      await pumpPage(tester);

      expect(find.textContaining('path_provider'), findsWidgets);
      expect(find.textContaining('sqflite_sqlcipher'), findsWidgets);
      expect(find.textContaining('BSD-3-Clause'), findsWidgets);
    });
  });
}
