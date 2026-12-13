package cn.edu.cumt.taskflow

import android.os.Handler
import android.util.Log
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * 接收原生侧逐 token 吐字。
 *
 * 单独定义成接口而不是匿名类，是因为 JNI 侧要用 `GetMethodID` 按名字找
 * `onToken(Ljava/lang/String;)V`——名字或签名一变，查找就返回 null。
 * 放在这里能一眼看到签名。
 */
interface TokenSink {
    /**
     * 一段**原始字节**，不是字符串。
     *
     * 字节级 BPE 会把一个汉字切成多个 token，单个 token 往往不是合法 UTF-8。
     * 在这里直接把字节当字符串用，会得到空串或乱码（第一版就是这个坑）。
     * 拼接交给 [Utf8ChunkDecoder]。
     */
    fun onToken(bytes: ByteArray)
}

/**
 * 本地推理桥（v2.19）。
 *
 * ## 线程
 *
 * 单线程池：**加载和生成都不在主线程**，而且天然串行——两次"加载"不会同时
 * 抢同一个句柄，一次"卸载"也不可能插进正在进行的生成中间。这不是偷懒，
 * 是让"同一时刻只有一个引擎操作"这条不变式由线程模型保证，而不是靠一堆
 * 布尔量互相检查。
 *
 * 代价：`unload` 排在 `generate` 后面时要等生成结束。所以 Dart 侧的
 * `unload()` 一定是"先 stop 再 unload"，不会干等几十秒。
 *
 * ## 状态
 *
 * [handle] 非 0 才代表**引擎真的加载了**。文件存在、GGUF 头合法都不算，
 * 这一层不给"看起来可用"的机会：句柄只在 `nativeLoad` 返回非 0 后赋值。
 */
object LocalLlmBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/local-llm"

    // 与 llama_jni.cpp 的 GenStatus 一一对应。改一处必须改两处。
    const val GEN_OK = 0
    const val GEN_STOPPED = 1
    const val GEN_NOT_LOADED = -1
    const val GEN_BUSY = -2
    const val GEN_TOKENIZE_FAILED = -3
    const val GEN_PROMPT_TOO_LONG = -4
    const val GEN_DECODE_FAILED = -5
    const val GEN_GRAMMAR_FAILED = -6
    const val GEN_INTERNAL = -7

    /** 原生句柄。0 = 未加载。所有读写都在 [io] 线程上，除 [stop] 里的原子操作。 */
    @Volatile
    private var handle: Long = 0L

    private val mainHandler = Handler(Looper.getMainLooper())

    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "taskflow-llm").apply { isDaemon = true }
    }

    private var channel: MethodChannel? = null
    private val cancellation = GenerationCancellation()

    fun register(messenger: BinaryMessenger) {
        val ch = MethodChannel(messenger, CHANNEL)
        ch.setMethodCallHandler(this)
        channel = ch
    }

    fun detach() {
        // 页面退出/引擎销毁时打一条：验收"退出释放"只能靠这条日志判断，
        // 进程被杀之后 Dart 侧什么都写不出来。
        Log.i("TFLLM", "detach: handle=$handle")
        channel?.setMethodCallHandler(null)
        channel = null
        // 页面/引擎销毁时把模型吐出来。这里不等结果：detach 发生在 Activity
        // 销毁路径上，等一个 GB 级模型的释放会拖慢退出。
        val h = handle
        handle = 0L
        if (h != 0L) {
            io.execute {
                if (!nativeUnload(h)) {
                    // 正在生成：先让它停，再释放一次。丢一个泄漏也比崩掉好。
                    nativeStop(h)
                    nativeUnload(h)
                }
            }
        }
    }

    private external fun nativeLastError(): String
    private external fun nativeLoad(path: String, nCtx: Int, nThreads: Int): Long
    private external fun nativeContextLength(handle: Long): Int
    private external fun nativeApplyTemplate(
        handle: Long,
        roles: Array<String>,
        contents: Array<String>,
        addAssistant: Boolean,
    ): String?
    private external fun nativePrepare(handle: Long)
    private external fun nativeGenerate(
        handle: Long,
        prompt: String,
        maxTokens: Int,
        temperature: Float,
        grammar: String?,
        sink: TokenSink?,
        stats: IntArray,
    ): Int
    private external fun nativeStop(handle: Long)
    private external fun nativeUnload(handle: Long): Boolean

    @Volatile
    private var libraryState: String = "unknown"

    /**
     * 加载引擎。
     *
     * @return `{ok, millis, contextLength, error}`
     */
    private fun doLoad(path: String, nCtx: Int, threads: Int): Map<String, Any?> {
        if (handle != 0L) {
            if (!nativeUnload(handle)) {
                return mapOf("ok" to false, "error" to "上一次的模型还在生成，无法替换")
            }
            handle = 0L
        }
        val file = File(path)
        if (!file.isFile) {
            return mapOf("ok" to false, "error" to "模型文件不存在")
        }
        if (!ensureLibrary()) {
            return mapOf("ok" to false, "error" to libraryState)
        }
        val t0 = System.nanoTime()
        val h = nativeLoad(path, nCtx, threads)
        val millis = ((System.nanoTime() - t0) / 1_000_000L).toInt()
        if (h == 0L) {
            return mapOf("ok" to false, "error" to nativeLastError(), "millis" to millis)
        }
        handle = h
        return mapOf(
            "ok" to true,
            "millis" to millis,
            "contextLength" to nativeContextLength(h),
        )
    }

    /** `System.loadLibrary` 失败要留一句人话，而不是把 UnsatisfiedLinkError 抛给界面。 */
    private fun ensureLibrary(): Boolean {
        if (libraryState == "ok") {
            return true
        }
        return try {
            System.loadLibrary("taskflow_llm")
            libraryState = "ok"
            true
        } catch (e: UnsatisfiedLinkError) {
            libraryState = "这台设备上没有可用的本地推理库（ABI 不支持或安装包不完整）"
            false
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "load" -> {
                val path = call.argument<String>("path")
                val nCtx = call.argument<Int>("contextLength") ?: 2048
                val threads = call.argument<Int>("threads") ?: defaultThreads()
                if (path.isNullOrEmpty()) {
                    result.error("bad_args", "缺少模型路径", null)
                    return
                }
                io.execute {
                    val out = try {
                        doLoad(path, nCtx, threads)
                    } catch (t: Throwable) {
                        mapOf("ok" to false, "error" to errorText(t))
                    }
                    mainHandler.post { result.success(out) }
                }
            }

            "generate" -> {
                val messages = call.argument<List<Map<String, String>>>("messages")
                    ?: call.argument<List<*>>("messages")?.mapNotNull { item ->
                        (item as? Map<*, *>)?.let { m ->
                            mapOf(
                                "role" to (m["role"] as? String ?: "user"),
                                "content" to (m["content"] as? String ?: ""),
                            )
                        }
                    }
                    ?: emptyList()
                val maxTokens = call.argument<Int>("maxTokens") ?: 256
                val temperature = (call.argument<Double>("temperature") ?: 0.0).toFloat()
                val grammar = call.argument<String>("grammar")
                val stream = call.argument<Boolean>("stream") ?: true
                val ticket = cancellation.ticket()
                io.execute {
                    val out = try {
                        doGenerate(messages, maxTokens, temperature, grammar, stream, ticket)
                    } catch (t: Throwable) {
                        mapOf("status" to GEN_INTERNAL, "text" to "", "error" to errorText(t))
                    }
                    mainHandler.post { result.success(out) }
                }
            }

            "stop" -> {
                // 直接在当前线程置原子标志：界面点"停止"必须立刻生效，
                // 不能排到那个正在跑推理的单线程池后面。
                cancellation.stop {
                    val h = handle
                    if (h != 0L) {
                        nativeStop(h)
                        Log.i("TFLLM", "stop_requested: from=method_channel")
                    }
                }
                result.success(null)
            }

            "unload" -> {
                io.execute {
                    val h = handle
                    if (h == 0L) {
                        mainHandler.post { result.success(true) }
                        return@execute
                    }
                    val freed = nativeUnload(h)
                    if (freed) {
                        handle = 0L
                    }
                    mainHandler.post { result.success(freed) }
                }
            }

            "status" -> result.success(
                mapOf("loaded" to (handle != 0L))
            )

            "lastError" -> result.success(nativeLastError())

            else -> result.notImplemented()
        }
    }

    private fun doGenerate(
        messages: List<Map<String, String>>,
        maxTokens: Int,
        temperature: Float,
        grammar: String?,
        stream: Boolean,
        ticket: Long,
    ): Map<String, Any?> {
        val h = handle
        if (h == 0L || !ensureLibrary()) {
            return mapOf("status" to GEN_NOT_LOADED, "text" to "")
        }
        if (messages.isEmpty()) {
            return mapOf("status" to GEN_INTERNAL, "text" to "", "error" to "没有对话内容")
        }
        // Reset only while holding the same gate used by stop. A stop after this
        // point stays set until nativeGenerate observes it.
        if (!cancellation.prepare(ticket) { nativePrepare(h) }) {
            return mapOf("status" to GEN_STOPPED, "text" to "", "stopped" to true)
        }
        val roles = messages.map { it["role"] ?: "user" }.toTypedArray()
        val contents = messages.map { it["content"] ?: "" }.toTypedArray()
        val prompt = nativeApplyTemplate(h, roles, contents, true)
            ?: return mapOf(
                "status" to GEN_INTERNAL,
                "text" to "",
                "error" to nativeLastError(),
            )

        if (cancellation.isCancelled(ticket)) {
            return mapOf("status" to GEN_STOPPED, "text" to "", "stopped" to true)
        }

        // 无论是否流式都挂 sink：文本只在这一处累积，避免"流式走一遍、
        // 非流式再从原生层取一遍"两套取值路径带来的不一致。
        //
        // 管线：字节 → UTF-8 拼接（TokenTextCollector）→ 去掉思考段
        //      → 累积全文 + 推给 Dart。两段转换各自有单测。
        val text = StringBuilder()
        val stripper = ThinkTagStripper { piece ->
            text.append(piece)
            if (!stream) return@ThinkTagStripper
            val ch = channel ?: return@ThinkTagStripper
            mainHandler.post {
                // 页面已经销毁时 invokeMethod 会抛，吞掉即可：
                // 生成结果本身还会通过 result 返回，不依赖这条流。
                runCatching { ch.invokeMethod("token", mapOf("piece" to piece)) }
            }
        }
        val collector = TokenTextCollector { stripper.accept(it) }
        val sink = object : TokenSink {
            override fun onToken(bytes: ByteArray) = collector.accept(bytes)
        }

        val stats = IntArray(3)
        val status = nativeGenerate(h, prompt, maxTokens, temperature, grammar, sink, stats)
        collector.finish()
        stripper.finish()

        val output = text.toString()
        return mapOf(
            "status" to status,
            "text" to output,
            "promptTokens" to stats[0],
            "completionTokens" to stats[1],
            "millis" to stats[2],
            "stopped" to (status == GEN_STOPPED),
        )
    }

    private fun defaultThreads(): Int {
        val cores = Runtime.getRuntime().availableProcessors()
        // 超过 4 个线程在小模型上收益很小，反而抢主线程的 CPU。
        return cores.coerceIn(1, 4)
    }

    private fun errorText(t: Throwable): String {
        val msg = t.message
        return if (msg.isNullOrBlank()) "推理失败（${t.javaClass.simpleName}）" else msg
    }
}
