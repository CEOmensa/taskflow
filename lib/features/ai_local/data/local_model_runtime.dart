import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../domain/local_inference.dart';
import 'local_model_controller.dart';
import 'local_model_store.dart';
import 'platform_local_engine.dart';

/// 进程级的模型运行时。
///
/// ## 为什么是单例而不是"页面各自 new 一个"
///
/// 模型是一份**独占资源**：两个页面各持一个引擎，要么内存翻倍，要么
/// 第二个 `load` 把第一个的句柄顶掉。而「AI 模型管理」和「AI 助手」
/// 必须看到同一个状态——用户在管理页加载完，回到助手页不能还是"未加载"。
///
/// 所以：controller 全局一份，页面只做订阅者。代价是模型会在用户离开页面
/// 后继续驻留内存（0.8B 约 600 MB）。这是有意的取舍，卸载入口是页面上
/// 那个「卸载」按钮，以及删除 / 更换模型时的自动卸载。
class LocalModelRuntime {
  LocalModelRuntime._();

  static LocalModelController? _controller;

  static LocalModelController get controller =>
      _controller ??= LocalModelController(
        store: LocalModelStore(directoryProvider: _directory),
        engine: PlatformLocalEngine(),
      );

  /// 模型目录：应用私有 support 目录下的 `ai_local/`。
  ///
  /// 不放 external storage：模型是用户自己的文件，但落地副本属于应用数据，
  /// 放进私有目录可以跟着卸载一起清掉，也不受分区存储的路径限制。
  static Future<Directory> _directory() async {
    final Directory base = await getApplicationSupportDirectory();
    final Directory dir =
        Directory('${base.path}${Platform.pathSeparator}ai_local');
    await dir.create(recursive: true);
    return dir;
  }

  /// 测试用：换掉全局实例。
  @visibleForTesting
  static void useForTest(LocalModelController controller) {
    _controller = controller;
  }

  @visibleForTesting
  static void resetForTest() {
    _controller = null;
  }

  /// 引擎接口，方便助手页判断"能不能真的推理"。
  static LocalInferenceEngine get engine => controller.engine;
}
