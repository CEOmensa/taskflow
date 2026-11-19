import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app.dart';
import 'shared/data/arrangement_store.dart';

/// TaskFlow Offline 1.0 —— 应用入口。
///
/// 入口只做三件事：绑定引擎、锁定竖屏、启动 App。
/// 具体页面、主题、路由全部交给 [TaskFlowApp]，避免把逻辑堆进 main.dart。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 回收站过期清理（V2.7 B2）：删除超过 7 天的消息在启动时直接永久删除。
  // 进入回收站页面时会再清一次——应用可能开着好几天，只清启动那一次不够。
  // 这里是本地演示数据，退出应用即重置，所以「跨重启保留」并不成立，
  // 文案里也如实写了这一点。
  ArrangementStore.instance.purgeExpired();

  // 项目一优先保证普通 Android 手机的竖屏体验。
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  runApp(const TaskFlowApp());
}
