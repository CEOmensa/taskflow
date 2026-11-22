package cn.edu.cumt.taskflow

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * 应用入口 Activity。
 *
 * 项目二起多了一件事：把 [KeystoreBridge] 挂到 Flutter 引擎上。
 * 数据库密钥的包裹/解包全都走 Android Keystore，Dart 侧通过
 * `cn.edu.cumt.taskflow/keystore` 通道调用，密钥材料本身不经过 Dart 落盘。
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        KeystoreBridge.register(flutterEngine.dartExecutor.binaryMessenger)
    }
}
