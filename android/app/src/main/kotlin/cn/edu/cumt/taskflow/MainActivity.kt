package cn.edu.cumt.taskflow

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * 应用入口 Activity。
 *
 * 项目二起多了两件事：把 [KeystoreBridge] 和 [AttachmentCipherBridge] 挂到
 * Flutter 引擎上。数据库密钥的包裹/解包、附件的文件级加密全都走 Android
 * Keystore，Dart 侧只能"请求加解密"，拿不到任何密钥材料。
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        KeystoreBridge.register(flutterEngine.dartExecutor.binaryMessenger)
        AttachmentCipherBridge.register(flutterEngine.dartExecutor.binaryMessenger)
    }
}
