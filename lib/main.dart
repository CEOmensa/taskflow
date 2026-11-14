import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';

/// TaskFlow Offline 1.0 —— 应用入口。
///
/// 入口只做三件事：绑定引擎、锁定竖屏、启动 App。
/// 具体页面、主题、路由全部交给 [TaskFlowApp]，避免把逻辑堆进 main.dart。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 项目一优先保证普通 Android 手机的竖屏体验。
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  runApp(const TaskFlowApp());
}
