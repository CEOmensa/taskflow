package cn.edu.cumt.taskflow

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * 应用入口 Activity。
 *
 * 项目二起多了几件事：把 [KeystoreBridge]、[AttachmentCipherBridge] 和
 * [ImagePickerBridge] 挂到 Flutter 引擎上。数据库密钥的包裹/解包、附件的
 * 文件级加密全都走 Android Keystore，Dart 侧只能"请求加解密"，拿不到任何
 * 密钥材料；选图走系统选择器，Dart 侧拿到的是一份拷进私有缓存的临时文件。
 *
 * ## 选图结果为什么在这里转发
 *
 * `startActivityForResult` 的结果只会回到发起它的 Activity。所以这里只做
 * 一件事：把 `onActivityResult` 交给 [ImagePickerBridge] 判断是不是它的
 * 请求码，是就消费掉（返回 true），不是就照常交给父类。
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        KeystoreBridge.register(flutterEngine.dartExecutor.binaryMessenger)
        AttachmentCipherBridge.register(flutterEngine.dartExecutor.binaryMessenger)
        ImagePickerBridge.register(
            flutterEngine.dartExecutor.binaryMessenger,
            this,
        )
        // v2.19：选本地模型文件。与选图分开成两条通道，因为两者的写入目标
        // 与体量完全不同（模型可能 1 GB+，且直接写进私有目录，不落缓存）。
        ModelFilePickerBridge.register(
            flutterEngine.dartExecutor.binaryMessenger,
            this,
        )
        // v2.19：本地推理引擎（llama.cpp / JNI）。与选文件分开成两条通道：
        // 选文件要 startActivityForResult，推理要一条长驻、可中断的调用。
        LocalLlmBridge.register(flutterEngine.dartExecutor.binaryMessenger)
        // 项目五：通知监听。服务本身由系统绑定，这里只挂"查询状态 / 开关来源 /
        // 取走暂存队列"的通道——不持有服务实例，也不在这里收取通知。
        NotificationBridge.register(
            flutterEngine.dartExecutor.binaryMessenger,
            this,
        )
    }

    @Deprecated("FlutterActivity 不是 ComponentActivity，只能走这个入口")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (ImagePickerBridge.onActivityResult(requestCode, resultCode, data)) {
            return
        }
        if (ModelFilePickerBridge.onActivityResult(requestCode, resultCode, data)) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        ImagePickerBridge.detach()
        ModelFilePickerBridge.detach()
        LocalLlmBridge.detach()
        NotificationBridge.detach()
        super.onDestroy()
    }
}
