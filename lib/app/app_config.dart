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
  static const String version = '4.0.6';
  static const int buildNumber = 59;

  /// Android 唯一包名（后续版本不得随意更改，否则会被系统视为不同应用）
  ///
  /// 默认值就是正式包名。**设备测试包**（debug 构建，见
  /// `android/app/build.gradle.kts` 的 `applicationIdSuffix = ".devtest"`）
  /// 的实际包名会多一个 `.devtest`，构建时通过
  /// `--dart-define=APP_ID=cn.edu.cumt.taskflow.devtest` 传进来。
  ///
  /// 为什么要这样做：这个值会显示在「关于」和设置页。如果测试包沿用常量，
  /// 屏幕上会写着 `cn.edu.cumt.taskflow`，而系统里装的是另一个包——
  /// 那正是"只看包名就以为隔离了"的反面。让人一眼看出装的是哪个包。
  static const String applicationId = String.fromEnvironment(
    'APP_ID',
    defaultValue: 'cn.edu.cumt.taskflow',
  );
  static const int minSdkVersion = 24;
  static const int targetSdkVersion = 36;

  /// 尚未实现的后续功能统一反馈文案，避免伪装成已完成功能。
  static const String placeholderMessage = '该功能将在后续版本开放';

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
