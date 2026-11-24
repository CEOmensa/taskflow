package cn.edu.cumt.taskflow

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * 选图（项目二，P4b）。
 *
 * ## 为什么不引入第三方选图插件
 *
 * 本项目坚持"能用系统能力就不加依赖"。系统自带的选图界面正好够用：
 *
 * - **Android 13(API 33) 及以上**：`ACTION_PICK_IMAGES`，也就是系统的
 *   **照片选择器**。用户在系统界面里挑一张，系统只把**那一张**的临时读取权限
 *   交给应用，所以**不需要任何权限**——清单里没有声明
 *   `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE`，申请了也用不上。
 * - **Android 12 及以下**：退回 `ACTION_GET_CONTENT`（系统文档选择器，
 *   同样只授予被选中那一份的临时权限，同样零权限）。
 *
 * 不自己做相册网格、不申请相册权限：一个记事应用没有理由翻用户的整个相册。
 *
 * ## 为什么不用 `registerForActivityResult`
 *
 * 那是 `ComponentActivity` 的 API，而 `FlutterActivity` 直接继承
 * `Activity`。用它就得把入口换成 `FlutterFragmentActivity`——为了一个选图
 * 去改 Activity 基类，风险和收益不成比例。`startActivityForResult` 虽然
 * 被标记为过时，但在 `Activity` 上行为稳定，且只在用户点「添加图片」时走一次。
 *
 * ## 临时缓存：位置与生命周期
 *
 * 系统给的是 `content://` URI，读权限只在本次进程存活期间有效；而加密层
 * 要的是**文件路径**（`AttachmentService.importImage` 吃 `sourcePath`）。
 * 所以必须落一份临时明文：
 *
 * ```
 * 位置：<应用私有 cacheDir>/p4b-pick/pick-<毫秒>-<序号>.<扩展名>
 * 生命：拷出来（按实际字节数卡 20 MiB）→ Dart 侧加密入库 → Dart 侧立刻删
 *      复制本身失败/超限时本方法立刻删残片；漏删的由 sweepCache 在启动时兜底
 * ```
 *
 * **不碰用户原图**：只读系统给的那一张，原图仍在相册里，删临时文件不影响它。
 * 放在 `cacheDir` 而不是外部存储，是为了让系统在空间紧张时能回收，
 * 也不产生任何外部可见的残留。
 *
 * `sweepCache` 的 1 小时是**保护窗口**，不是滞留上限：它只在启动时跑，
 * 且只删超过那个年龄的文件。应用之后一直不启动，残片就会一直留着。
 *
 * ## 线程
 *
 * 拷一个接近上限的文件可能要好几秒（耗时随设备和内容而变，没有真机数据），
 * 不能放主线程。拷贝跑在单线程执行器上，结果再 post 回主线程——
 * `MethodChannel.Result` 只能在主线程回调。
 */
object ImagePickerBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/image-picker"

    /** 临时目录名。Dart 侧文档与清理逻辑都引用这个名字。 */
    const val CACHE_DIR_NAME = "p4b-pick"

    /** 请求码。只在本模块内用，和别的 Activity 结果不冲突即可。 */
    private const val REQUEST_PICK = 0x4b31

    /**
     * 超过这个年龄的临时文件才由 [sweepCache] 删。
     *
     * 留一小时是因为：用户可能在选图界面上停很久，或者选完图后应用被切到后台、
     * 加密还没跑完。太激进会把"正在用"的文件删掉。
     *
     * **这只是保护窗口，不是"最多留一小时"**：清理只在启动时跑，还要文件已过
     * 这个年龄；之后一直不启动应用，残片就一直留着（只在不root拿不到的私有目录里）。
     */
    private const val STALE_MS = 60L * 60L * 1000L

    private val mainHandler = Handler(Looper.getMainLooper())

    /** 单线程：同一时刻只拷一个文件，避免连点时内存里堆着几份 20 MB。 */
    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "taskflow-pick").apply { isDaemon = true }
    }

    private val seq = AtomicInteger(0)

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    /** 正在等系统界面返回的那一次调用。同一时刻只允许一个。 */
    private var pending: MethodChannel.Result? = null

    fun register(messenger: BinaryMessenger, activity: Activity) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler(this)
        channel = ch
    }

    /** Activity 销毁时把挂着的调用放掉，别让 Dart 侧永远等下去。 */
    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        val p = pending
        pending = null
        if (p != null) {
            mainHandler.post { p.error("no_activity", "选图界面已关闭。", null) }
        }
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> handlePick(result)
            "sweepCache" -> handleSweep(result)
            else -> result.notImplemented()
        }
    }

    private fun handlePick(result: MethodChannel.Result) {
        val act = activity
        if (act == null || act.isFinishing) {
            result.error("no_activity", "当前界面不可用，请返回后重试。", null)
            return
        }
        // 连点两次「添加」：第二次立刻失败，而不是排队开两个系统界面。
        // Dart 侧也会禁用按钮，这里只是最后一道闸。
        if (pending != null) {
            result.error("busy", "上一次选图还没结束。", null)
            return
        }
        val intent = buildPickIntent(act)
        if (intent == null) {
            result.error("unsupported", "这台设备没有可用的图片选择器。", null)
            return
        }
        pending = result
        try {
            act.startActivityForResult(intent, REQUEST_PICK)
        } catch (e: ActivityNotFoundException) {
            pending = null
            result.error("unsupported", "这台设备没有可用的图片选择器。", null)
        } catch (e: Exception) {
            pending = null
            result.error("launch_failed", "打不开图片选择器。", null)
        }
    }

    /**
     * API 33+ 优先用系统照片选择器；更早的版本退回文档选择器。
     * 两者都不需要声明任何权限。
     */
    private fun buildPickIntent(act: Activity): Intent? {
        val pm = act.packageManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val photoPicker = Intent(MediaStore.ACTION_PICK_IMAGES)
            photoPicker.type = "image/*"
            if (photoPicker.resolveActivity(pm) != null) {
                return photoPicker
            }
        }
        val fallback = Intent(Intent.ACTION_GET_CONTENT)
        fallback.type = "image/*"
        fallback.addCategory(Intent.CATEGORY_OPENABLE)
        if (fallback.resolveActivity(pm) != null) {
            return fallback
        }
        return null
    }

    /**
     * 由 MainActivity 转发。
     *
     * @return 是否被本模块消费（请求码匹配）。
     */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK) {
            return false
        }
        val result = pending
        pending = null
        if (result == null) {
            return true
        }
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        // uri 为空 = 用户取消。**正常路径，不是错误**：现有附件一个字都不改。
        if (uri == null) {
            mainHandler.post { result.success(null) }
            return true
        }
        val act = activity
        if (act == null) {
            mainHandler.post { result.success(null) }
            return true
        }
        io.execute {
            try {
                val payload = copyToCache(act, uri)
                mainHandler.post { result.success(payload) }
            } catch (e: PickTooLargeException) {
                // 超限在复制阶段就拦住：不让半截/整份 20 MB+ 明文留在缓存里。
                mainHandler.post {
                    result.error("too_large", "图片超过 20 MB，请压缩后再添加。", null)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("copy_failed", "读取这张图片失败，请换一张试试。", null)
                }
            }
        }
        return true
    }

    private fun handleSweep(result: MethodChannel.Result) {
        val act = activity ?: run {
            result.success(0)
            return
        }
        io.execute {
            var removed = 0
            try {
                val dir = File(act.cacheDir, CACHE_DIR_NAME)
                if (dir.isDirectory) {
                    val cutoff = System.currentTimeMillis() - STALE_MS
                    dir.listFiles()?.forEach { f ->
                        if (f.isFile && f.lastModified() < cutoff) {
                            if (f.delete()) removed++
                        }
                    }
                }
            } catch (_: Exception) {
                // 清理失败不影响任何功能，下次启动再试。
            }
            val n = removed
            mainHandler.post { result.success(n) }
        }
    }

    /**
     * 把系统给的那一张拷进应用私有缓存，返回 Dart 侧要的四元组。
     *
     * 返回的 `name` / `mime` 只用于展示与提示，**加密层不信任它们**：
     * 真正的格式判定靠文件头（`image_header.dart`）。
     */
    private fun copyToCache(act: Activity, uri: Uri): Map<String, Any?> {
        val resolver = act.contentResolver
        val mime = resolver.getType(uri) ?: guessMimeFromName(queryName(act, uri))
        val ext = extensionOf(mime)
        val dir = File(act.cacheDir, CACHE_DIR_NAME)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("cache dir unavailable")
        }
        val name = "pick-${System.currentTimeMillis()}-${seq.incrementAndGet()}.$ext"
        val target = File(dir, name)
        val input = resolver.openInputStream(uri)
            ?: throw IllegalStateException("stream unavailable")
        // 按实际读取字节数卡 20 MiB；超限/读写失败时立即删掉本次的临时文件。
        // 不查 OpenableColumns.SIZE：那个值可能缺失或谎报，不能拿来当上限依据。
        val copied = input.use { copyPickedImage(it, target) }
        return mapOf(
            "path" to target.absolutePath,
            "name" to displayName(act, uri, ext),
            "mime" to (mime ?: "image/*"),
            "bytes" to copied.toInt(),
        )
    }

    private fun queryName(act: Activity, uri: Uri): String? = try {
        act.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
    } catch (_: Exception) {
        null
    }

    private fun displayName(act: Activity, uri: Uri, ext: String): String {
        val queried = queryName(act, uri)?.trim()
        if (!queried.isNullOrEmpty()) return queried
        val last = uri.lastPathSegment?.substringAfterLast('/')?.trim()
        if (!last.isNullOrEmpty() && last.contains('.')) return last
        return "image.$ext"
    }

    private fun guessMimeFromName(name: String?): String? {
        val ext = name?.substringAfterLast('.', "")?.lowercase()
        if (ext.isNullOrEmpty()) return null
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
    }

    /**
     * 只认这几种：与 `image_header.dart` 支持的格式保持一致。
     * 认不出的按 bin 存——加密层会读文件头再判一次，这里只是让文件名好看点。
     */
    private fun extensionOf(mime: String?): String = when (mime?.lowercase()) {
        "image/png" -> "png"
        "image/jpeg", "image/jpg" -> "jpg"
        "image/webp" -> "webp"
        "image/gif" -> "gif"
        "image/heic", "image/heif" -> "heic"
        else -> "bin"
    }
}
