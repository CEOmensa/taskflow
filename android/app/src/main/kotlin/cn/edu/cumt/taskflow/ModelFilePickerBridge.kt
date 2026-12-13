package cn.edu.cumt.taskflow

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.io.SequenceInputStream
import java.util.concurrent.Executors

/**
 * 选模型文件（本地推理，v2.19）。
 *
 * ## 与选图桥的三处刻意差异
 *
 * 1. **直接写进调用方给的目录，不落缓存**。图片是 20 MiB 量级，拷两遍无所谓；
 *    模型是 0.5–4 GiB 量级，先落缓存再拷进私有目录，等于把 1.2 GB 写两遍。
 *    所以这里把文件**流式写进 Dart 侧指定的临时路径**，由 Dart 侧校验后改名落地。
 * 2. **复制前先验 4 字节**。系统文档选择器允许用户随便挑，选错一个 1.2 GB 的
 *    压缩包再报"格式不对"，用户已经等了几十秒。先读前 4 字节判 `GGUF`，
 *    不对立刻返回，一个字节都不落盘。
 * 3. **额外提供 `freeBytes`**。Dart 侧在导入前要检查剩余空间，而 Flutter 标准
 *    能力拿不到这个数；用 `StatFs` 读一次即可。
 *
 * ## 仍然是零权限
 *
 * 用的是 `ACTION_OPEN_DOCUMENT`（Android 4.4+），系统只授予被选中那一份的
 * 临时读权限，清单里不需要声明任何存储权限。Android 12 及以下退回
 * `ACTION_GET_CONTENT`，同样零权限。
 *
 * ## 线程
 *
 * 1.2 GB 的复制可能要半分钟以上，必须在后台线程；`MethodChannel.Result`
 * 只能在主线程回调，所以复制完成后 post 回主线程。
 */
object ModelFilePickerBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/model-file"
    private const val REQUEST_PICK = 0x4d32

    /**
     * 单文件上限 8 GiB。
     *
     * 现实里最大的手机可用量化模型在 4 GiB 以内；留一倍余量是为了不误杀
     * 少见的大模型，同时挡住"用户误选了一个巨大的视频"这种情况下的无谓写入。
     */
    private const val MAX_BYTES: Long = 8L * 1024L * 1024L * 1024L

    private val GGUF_MAGIC = byteArrayOf(0x47, 0x47, 0x55, 0x46) // "GGUF"

    private val mainHandler = Handler(Looper.getMainLooper())

    /** 单线程：同一时刻只拷一个文件，避免连点时同时往私有目录写两份。 */
    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "taskflow-model-pick").apply { isDaemon = true }
    }

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    /** 正在等系统界面返回的那一次调用。同一时刻只允许一个。 */
    private var pending: MethodChannel.Result? = null

    /** 本次要写入的临时文件路径，来自 Dart 侧。 */
    private var pendingTarget: File? = null

    /**
     * 用户是否要求中断本次复制。
     *
     * `@Volatile`：写在主线程（`cancel` 方法），读在复制线程。没有它，
     * 复制线程可能一直看自己缓存里的 `false`，取消就永远不生效——
     * 这正是"只在 Dart 层设一个原生读不到的标志"会踩的坑。
     */
    @Volatile
    private var cancelRequested = false

    /** 复制是否正在进行。`cancel` 只在这个为 true 时才受理。 */
    @Volatile
    private var copying = false

    /** 本次复制预计的总字节数（提供方给的 SIZE）；拿不到就是 -1。 */
    @Volatile
    private var expectedBytes: Long = -1L

    fun register(messenger: BinaryMessenger, activity: Activity) {
        this.activity = activity
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler(this)
        channel = ch
    }

    fun detach() {
        // 界面没了就没有"取消按钮"了：正在跑的那次复制必须自己停下，
        // 否则它会继续往私有目录里写几百 MB，还留一个没人管的临时文件。
        cancelRequested = true
        channel?.setMethodCallHandler(null)
        channel = null
        val p = pending
        pending = null
        pendingTarget = null
        if (p != null) {
            mainHandler.post { p.error("no_activity", "选择界面已关闭。", null) }
        }
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> handlePick(call, result)
            "freeBytes" -> handleFreeBytes(result)
            "cancel" -> handleCancel(result)
            else -> result.notImplemented()
        }
    }

    /**
     * 请求取消正在进行的复制。
     *
     * 返回 true = 复制正在进行，已受理（下一个块边界停下）；
     * 返回 false = 当前没有在复制（已经拷完了，或还没开始）——
     * 界面据此不能说"已取消"。
     */
    private fun handleCancel(result: MethodChannel.Result) {
        if (!copying) {
            result.success(false)
            return
        }
        cancelRequested = true
        result.success(true)
    }

    /** 把事件发回 Dart；[MethodChannel.invokeMethod] 只能在主线程调。 */
    private fun emit(event: String, payload: Map<String, Any?>) {
        mainHandler.post {
            runCatching { channel?.invokeMethod(event, payload) }
        }
    }

    private fun handlePick(call: MethodCall, result: MethodChannel.Result) {
        val act = activity
        if (act == null || act.isFinishing) {
            result.error("no_activity", "当前界面不可用，请返回后重试。", null)
            return
        }
        val targetPath = call.argument<String>("targetPath")
        if (targetPath.isNullOrEmpty()) {
            result.error("bad_args", "缺少目标路径。", null)
            return
        }
        val target = File(targetPath)
        // 只允许写进应用自己的私有目录：Dart 侧传什么都行，但这里要挡一道，
        // 避免一条错误的调用把文件写到别处。
        val parent = target.parentFile
        val allowed = parent != null && (
            parent.canonicalPath.startsWith(act.filesDir.canonicalPath) ||
                parent.canonicalPath.startsWith(act.cacheDir.canonicalPath)
            )
        if (!allowed) {
            result.error("bad_args", "目标目录不在应用私有空间内。", null)
            return
        }
        if (pending != null) {
            result.error("busy", "上一次选择还没结束。", null)
            return
        }
        val intent = buildPickIntent(act)
        if (intent == null) {
            result.error("unsupported", "这台设备没有可用的文件选择器。", null)
            return
        }
        pending = result
        pendingTarget = target
        try {
            act.startActivityForResult(intent, REQUEST_PICK)
        } catch (e: ActivityNotFoundException) {
            pending = null
            pendingTarget = null
            result.error("unsupported", "这台设备没有可用的文件选择器。", null)
        } catch (e: Exception) {
            pending = null
            pendingTarget = null
            result.error("launch_failed", "打不开文件选择器。", null)
        }
    }

    /**
     * 优先 `ACTION_OPEN_DOCUMENT`（能浏览所有文档来源，适合选大文件）；
     * 老系统退回 `ACTION_GET_CONTENT`。两者都不需要声明权限。
     */
    private fun buildPickIntent(act: Activity): Intent? {
        val pm = act.packageManager
        val candidates = listOf(
            Intent(Intent.ACTION_OPEN_DOCUMENT),
            Intent(Intent.ACTION_GET_CONTENT),
        )
        for (intent in candidates) {
            intent.addCategory(Intent.CATEGORY_OPENABLE)
            // 模型文件的 MIME 各家文件管理器报得五花八门：有的报
            // application/octet-stream，有的报 application/gguf，还有的报
            // application/x-...。只按 octet-stream 过滤会让大量设备里
            // 根本看不到自己的模型文件，所以这里放开成任意类型，
            // 由"复制前验 GGUF magic"来保证选中的确实是对的东西。
            intent.type = "*/*"
            if (intent.resolveActivity(pm) != null) {
                return intent
            }
        }
        return null
    }

    /** 由 MainActivity 转发。@return 是否被本模块消费。 */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK) {
            return false
        }
        val result = pending
        val target = pendingTarget
        pending = null
        pendingTarget = null
        if (result == null) {
            return true
        }
        val uri: Uri? = if (resultCode == Activity.RESULT_OK) data?.data else null
        // uri 为空 = 用户取消，正常路径。
        if (uri == null || target == null) {
            mainHandler.post { result.success(null) }
            return true
        }
        val act = activity
        if (act == null) {
            mainHandler.post { result.success(null) }
            return true
        }
        io.execute {
            copying = true
            cancelRequested = false
            expectedBytes = sizeOf(act, uri)
            // 复制真的开始了才发这条——Dart 侧据此才会显示"正在导入"和取消按钮。
            // 提前显示（在系统选择器还开着的时候）等于骗用户"已经在导了"。
            emit("copyStarted", mapOf("total" to expectedBytes))
            try {
                val payload = copyWithMagicCheck(act, uri, target)
                mainHandler.post { result.success(payload) }
            } catch (e: PickCancelledException) {
                // 取消不是失败：Dart 侧要能干净地走"已取消"分支。
                mainHandler.post {
                    result.success(mapOf("cancelled" to true))
                }
            } catch (e: NotGgufException) {
                mainHandler.post {
                    result.error(
                        "not_gguf",
                        "选中的文件不是 GGUF 模型（文件头不匹配）。请选择 .gguf 模型权重。",
                        null,
                    )
                }
            } catch (e: PickTooLargeException) {
                mainHandler.post {
                    result.error("too_large", "文件超过 8 GB，当前不支持导入。", null)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("copy_failed", "读取文件失败，请重试。", null)
                }
            } finally {
                copying = false
                cancelRequested = false
                expectedBytes = -1L
            }
        }
        return true
    }

    /** 实际内容不是 GGUF。 */
    private class NotGgufException : IOException("not a gguf file")

    /**
     * 先读 4 字节验 magic，通过后再把"已读的 4 字节 + 剩余流"整体交给
     * [copyPickedImage] 做限长流式复制。
     *
     * 这样做的好处：复用的是已经过测试的拷贝实现（限长、异常即清残片），
     * 而"选错文件"的代价从"白写 1.2 GB"降到"读 4 字节"。
     */
    private fun copyWithMagicCheck(
        act: Activity,
        uri: Uri,
        target: File,
    ): Map<String, Any?> {
        val name = displayName(act, uri)
        target.parentFile?.mkdirs()
        val stream = act.contentResolver.openInputStream(uri)
            ?: throw IOException("cannot open stream")
        val copied = stream.use { raw ->
            val head = ByteArray(4)
            var read = 0
            while (read < 4) {
                val n = raw.read(head, read, 4 - read)
                if (n <= 0) break
                read += n
            }
            if (read < 4 || !head.contentEquals(GGUF_MAGIC)) {
                throw NotGgufException()
            }
            val rest = SequenceInputStream(ByteArrayInputStream(head), raw)
            // 进度节流：每 4 MiB 或 250 ms 报一次。不节流会有几千次跨线程调用，
            // 界面反而卡；节流后 533 MB 的文件大约 130 次上报，够用了。
            var lastBytes = 0L
            var lastAt = System.currentTimeMillis()
            copyPickedImage(
                input = rest,
                target = target,
                maxBytes = MAX_BYTES,
                shouldCancel = { cancelRequested },
                onProgress = { copiedNow ->
                    val now = System.currentTimeMillis()
                    if (copiedNow - lastBytes >= 4L * 1024L * 1024L || now - lastAt >= 250L) {
                        lastBytes = copiedNow
                        lastAt = now
                        emit(
                            "copyProgress",
                            mapOf("copied" to copiedNow, "total" to expectedBytes),
                        )
                    }
                },
            )
        }
        return mapOf(
            "path" to target.absolutePath,
            "name" to name,
            "bytes" to copied,
        )
    }

    /**
     * 提供方报告的文件大小；拿不到返回 -1。
     *
     * 只用于**显示进度**（"已复制 120 / 533 MB"），不参与任何限制判断——
     * 那个数可能缺失、可能是 0、也可能和实际内容不符，真正算数的是
     * [copyPickedImage] 自己数出来的字节。
     */
    private fun sizeOf(act: Activity, uri: Uri): Long {
        var size = -1L
        runCatching {
            act.contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(OpenableColumns.SIZE)
                if (idx >= 0 && c.moveToFirst() && !c.isNull(idx)) {
                    size = c.getLong(idx)
                }
            }
        }
        return size
    }

    /** 取展示用文件名；拿不到就用兜底名。不拿它做任何路径拼接。 */
    private fun displayName(act: Activity, uri: Uri): String {        var name: String? = null
        runCatching {
            act.contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && c.moveToFirst()) {
                    name = c.getString(idx)
                }
            }
        }
        val raw = name?.trim()
        if (raw.isNullOrEmpty()) {
            return "model.gguf"
        }
        // 只留最后一段，防 `../` 之类的名字影响展示
        return raw.substringAfterLast('/').substringAfterLast('\\').take(120)
    }

    /**
     * 应用私有目录所在文件系统的可用字节数。
     *
     * 用 `StatFs` 而不是 `File.usableSpace`：后者在部分 ROM 上会返回
     * 与配额不一致的值。拿不到时返回 null，Dart 侧会跳过空间检查并提示。
     */
    private fun handleFreeBytes(result: MethodChannel.Result) {
        val act = activity
        if (act == null) {
            result.success(null)
            return
        }
        val free = runCatching {
            StatFs(act.filesDir.absolutePath).availableBytes
        }.getOrNull()
        result.success(free)
    }
}
