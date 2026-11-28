import 'package:flutter/material.dart';

/// 应用级静态配置与全局轻量状态。
///
/// 状态管理选型：项目一没有真实业务数据，使用 Flutter 自带的
/// [ValueNotifier] + [StatefulWidget] 即可，不引入 Provider / Riverpod / Bloc
/// 等第三方库，避免为架构而架构，也保证完全离线可构建。
class AppConfig {
  const AppConfig._();

  static const String appName = 'TaskFlow';
  static const String appTagline = '把今天安排明白';
  /// 与 `pubspec.yaml` 的 `version:` 必须保持一致，否则「关于」页显示的版本
  /// 会和实际安装包对不上（有测试守住，见 `test/version_consistency_test.dart`）。
  static const String version = '2.14.0';
  static const int buildNumber = 38;

  /// Android 唯一包名（后续版本不得随意更改，否则会被系统视为不同应用）
  static const String applicationId = 'cn.edu.cumt.taskflow';
  static const int minSdkVersion = 24;
  static const int targetSdkVersion = 36;

  /// 尚未实现的后续功能统一反馈文案，避免伪装成已完成功能。
  static const String placeholderMessage = '该功能将在后续版本开放';

  /// 工作台底部的说明。项目二起数据已落在本地加密数据库里，
  /// 所以不能再写「未接入本地数据库」——那是 V2.7 的旧事实。
  static const String demoHint = '演示数据存于本地加密数据库';

  /// 版本用途说明：内部测试包与正式发布包必须能一眼区分。
  static const String buildChannel = '内部测试包 · 仅用于界面与交互验收';

  /// 主题模式：由「我的 → 主题设置」真实修改，全局即时生效。
  static final ValueNotifier<ThemeMode> themeMode =
      ValueNotifier<ThemeMode>(ThemeMode.system);

  static String themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return '浅色';
      case ThemeMode.dark:
        return '深色';
      case ThemeMode.system:
        return '跟随系统';
    }
  }
}
