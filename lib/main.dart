import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/app_bootstrap.dart';

/// TaskFlow Offline 1.0 —— 应用入口。
///
/// ## 项目二起，入口多了一步
///
/// V2.7 的入口只做三件事：绑定引擎、锁竖屏、启动 App。
/// 现在中间插入了**数据库启动流程**（取密钥 → 开加密库 → 灌数据）：
///
/// ```
/// main
///  └─ AppBootstrap.boot
///      ├─ 成功 → TaskFlowApp（页面读的仍是 ArrangementStore）
///      └─ 失败 → DatabaseErrorApp（说明原文件还在，可重试）
/// ```
///
/// 这一步**必须**在 `runApp` 之前完成：页面一挂载就会读
/// `ArrangementStore.all`，如果那时库还没加载，用户会先看到一屏空态，
/// 再看到数据"自己冒出来"——看起来像丢过数据，很难解释。
///
/// 代价是启动时多等 50–200 ms（开库 + 读几百行）。用原生启动图覆盖这段
/// 时间，不会出现白屏。
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 项目一优先保证普通 Android 手机的竖屏体验。
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  await AppBootstrap.boot();
}
