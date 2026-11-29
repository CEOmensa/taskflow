package cn.edu.cumt.taskflow

import android.app.Notification
import android.app.Person
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.service.notification.StatusBarNotification
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 通知暂存队列（项目五）。
 *
 * ## 为什么通知不能直接进数据库
 *
 * 数据库是 SQLCipher 加密的，口令由 Android Keystore 包裹、由 Dart 侧
 * 通过 `DatabaseKeyManager` 取出来再打开。**通知监听服务运行时，Flutter
 * 引擎完全可能不在**（用户退出应用后系统仍会投递通知）。
 *
 * 所以链路必须是：
 *
 * ```
 * 通知到达（主线程，几十微秒）
 *   → 只读包名 / key / 时间 / 是否常驻
 *   → 白名单不在？直接丢
 *   → 把 sbn 交给单线程队列（其余工作全部在后台）
 *       → 提取系统给的字段
 *       → AES-GCM 加密后追加到私有目录的 spool 文件
 *
 * Dart 侧起来后（启动、回前台、打开消息页）
 *   → 通过 MethodChannel `drain` 取走全部条目
 *   → 自己解析、去重、经 ArrangementStore 落库
 *   → 原生侧删掉 spool 文件
 * ```
 *
 * 这样「通知服务不直接操作 SQLite」这条规则不是靠自觉，而是**物理上做不到**。
 *
 * ## 为什么 spool 要加密
 *
 * spool 里是通知正文——用户最私密的那类文本。它虽然躺在应用私有目录
 * （不 root 拿不到），但和已加密的数据库放在同一台设备上却明文躺着，
 * 等于把整套「本地数据加密」的承诺从侧面破掉。
 *
 * 加密用一把**独立的** Keystore AES-256-GCM 密钥（别名见 [KEY_ALIAS]），
 * 与数据库包裹密钥分开：两者生命周期不同，混用会让「库打不开」和
 * 「队列读不出」互相牵连。Keystore 不可用时**直接丢弃并计数**，
 * 绝不降级成明文——宁可丢一条通知，也不留一份明文正文。
 *
 * ## 队列为什么是有界的
 *
 * 通知风暴（例如某个应用疯狂刷新）不能变成无限任务。这里有三道闸：
 *
 * 1. 同时排队等待写入的任务上限 [MAX_IN_FLIGHT]；
 * 2. 单条通知序列化后上限 [MAX_LINE_BYTES]；
 * 3. spool 文件总量上限 [MAX_SPOOL_BYTES]。
 *
 * 任何一道闸拦下来都只累加 [droppedCount]，不改界面、不弹窗——
 * 界面上「已丢弃 N 条」是唯一出口，不会为了丢一条通知打断用户。
 *
 * ## 线程模型
 *
 * - [enqueue] 在通知回调（主线程）里跑，只做几次字段读 + 一次入队；
 * - 其余全部在 [io] 单线程执行器上：同一时刻只有一条通知在加密落盘，
 *   顺序与到达顺序一致；
 * - [drain] 也从主线程发起，IO 在 [io] 上做，结果 post 回主线程。
 */
object NotificationSpool {

    // ---------------------------------------------------------------- 常量

    /** 白名单与状态所在的 SharedPreferences。 */
    const val PREFS_NAME = "taskflow_notification_listener"

    /** 用户允许收集的包名集合（StringSet）。 */
    const val KEY_ENABLED_SOURCES = "enabled_sources"

    private const val KEY_LAST_CONNECTED = "last_connected_at"
    private const val KEY_LAST_DISCONNECTED = "last_disconnected_at"
    private const val KEY_LAST_ERROR = "last_error"
    private const val KEY_ACCEPTED = "total_accepted"
    private const val KEY_DROPPED = "total_dropped"

    /** spool 目录名（应用私有 `filesDir` 下）。 */
    const val SPOOL_DIR = "notification_spool"
    private const val SPOOL_FILE = "spool.bin"

    /** 单条通知（JSON）序列化后的上限。超了就丢，不截断——截断的正文比没有更糟。 */
    private const val MAX_LINE_BYTES = 24 * 1024

    /** spool 文件上限。1 MiB 大约能装几百条文本通知，够 Dart 侧一天内取走。 */
    private const val MAX_SPOOL_BYTES = 1024L * 1024L

    /** 同时在排队等待落盘的通知条数上限。 */
    private const val MAX_IN_FLIGHT = 64

    /** spool 加密密钥别名。与数据库包裹密钥分开，**不要复用**。 */
    private const val KEY_ALIAS = "taskflow.notification.spool.v1"

    private const val KEYSTORE = "AndroidKeyStore"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val IV_BYTES = 12

    /** MessagingStyle 在 extras 里的键。用字面量而不是常量：常量在低版本不可见。 */
    private const val EXTRA_MESSAGING_STYLE = "android.messagingStyle"

    // ---------------------------------------------------------------- 状态

    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    private val io: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "taskflow-notif-spool").apply { isDaemon = true }
    }

    private val inFlight = AtomicInteger(0)

    @Volatile
    private var appContext: Context? = null

    @Volatile
    private var prefs: SharedPreferences? = null

    /** 白名单缓存：通知回调里不能有 IO。 */
    @Volatile
    private var enabledSources: Set<String> = emptySet()

    /** 服务是否处于已连接状态（由 onListenerConnected/Disconnected 维护）。 */
    @Volatile
    var connected: Boolean = false
        private set

    /** 本次进程内被丢弃的条数（主线程与 IO 线程都会写，所以用原子计数）。 */
    private val droppedSession = AtomicInteger(0)

    // ---------------------------------------------------------------- 初始化

    /**
     * 绑定上下文。由 [TaskFlowNotificationListenerService.onCreate] 与
     * [NotificationBridge.register] 各自调用一次——两边谁先起来都行。
     */
    fun attach(context: Context) {
        if (appContext == null) {
            appContext = context.applicationContext
            val p = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs = p
            enabledSources = readEnabledSources(p)
        }
    }

    private fun requireContext(): Context =
        appContext ?: throw IllegalStateException("spool not attached")

    private fun requirePrefs(): SharedPreferences =
        prefs ?: requireContext().getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    private fun readEnabledSources(p: SharedPreferences): Set<String> {
        // 复制一份：SharedPreferences 返回的 Set 不保证可安全跨线程读。
        return HashSet(p.getStringSet(KEY_ENABLED_SOURCES, emptySet()) ?: emptySet())
    }

    // ---------------------------------------------------------------- 白名单

    /** 当前允许收集的包名（只读快照）。 */
    fun currentSources(): List<String> = enabledSources.sorted()

    fun setSources(packages: Collection<String>) {
        val cleaned = packages.mapNotNull { it.trim().takeIf(String::isNotEmpty) }.toSet()
        enabledSources = cleaned
        requirePrefs().edit().putStringSet(KEY_ENABLED_SOURCES, HashSet(cleaned)).apply()
    }

    /** 某个包名是否被允许收集。 */
    fun isAllowed(packageName: String): Boolean = enabledSources.contains(packageName)

    // ---------------------------------------------------------------- 连接状态

    fun onConnected() {
        connected = true
        requirePrefs().edit()
            .putLong(KEY_LAST_CONNECTED, System.currentTimeMillis())
            .remove(KEY_LAST_ERROR)
            .apply()
    }

    fun onDisconnected() {
        connected = false
        requirePrefs().edit()
            .putLong(KEY_LAST_DISCONNECTED, System.currentTimeMillis())
            .apply()
    }

    /** 记录一条**安全的**错误类型名，不写正文、不写包名相关内容以外的信息。 */
    fun noteError(type: String) {
        requirePrefs().edit().putString(KEY_LAST_ERROR, type).apply()
    }

    fun lastConnectedAt(): Long = requirePrefs().getLong(KEY_LAST_CONNECTED, 0L)

    fun lastDisconnectedAt(): Long = requirePrefs().getLong(KEY_LAST_DISCONNECTED, 0L)

    fun lastError(): String? = requirePrefs().getString(KEY_LAST_ERROR, null)

    fun acceptedTotal(): Long = requirePrefs().getLong(KEY_ACCEPTED, 0L)

    fun droppedTotal(): Long = requirePrefs().getLong(KEY_DROPPED, 0L)

    fun droppedInSession(): Int = droppedSession.get()

    // ---------------------------------------------------------------- 收取

    /**
     * 收到一条通知。**在主线程调用，必须很快返回**。
     *
     * 这里只做两件不需要解析 extras 的事：
     * 1. 白名单/常驻/分组摘要这类**一眼就能排除**的通知直接丢；
     * 2. 其余的交给单线程队列，字段提取与加密都在后台做。
     */
    fun enqueue(sbn: StatusBarNotification?) {
        if (sbn == null) {
            return
        }
        val packageName: String = sbn.packageName
        if (packageName.isBlank()) {
            return
        }
        if (!isAllowed(packageName)) {
            // 用户没勾这个来源。**默认不收集**，静默丢弃，不计数——
            // 这不是异常，是用户的选择。
            return
        }
        // 常驻通知（音乐播放、下载进度、正在充电……）
        // 不是「收到的消息」，收进来只会把待处理列表塞满噪音。
        if (sbn.isOngoing) {
            return
        }
        val notification: Notification = sbn.notification ?: return
        // 分组摘要（"3 条新消息"）不带具体内容，收进来是一条没有正文的空壳。
        if (notification.flags and Notification.FLAG_GROUP_SUMMARY != 0) {
            return
        }
        if (inFlight.incrementAndGet() > MAX_IN_FLIGHT) {
            inFlight.decrementAndGet()
            recordDrop("queue_full")
            return
        }
        io.execute {
            try {
                val payload = extract(sbn, notification)
                if (payload == null) {
                    // 没有可保存的文本：静默丢弃，不算错误。
                    return@execute
                }
                appendLine(payload.toString())
                val p = prefs
                p?.edit()
                    ?.putLong(KEY_ACCEPTED, p.getLong(KEY_ACCEPTED, 0L) + 1L)
                    ?.apply()
            } catch (error: Exception) {
                recordDrop(error.javaClass.simpleName)
            } finally {
                inFlight.decrementAndGet()
            }
        }
    }

    private fun recordDrop(reason: String) {
        droppedSession.incrementAndGet()
        try {
            val p = requirePrefs()
            p.edit()
                .putLong(KEY_DROPPED, p.getLong(KEY_DROPPED, 0L) + 1L)
                .putString(KEY_LAST_ERROR, reason)
                .apply()
        } catch (_: Exception) {
            // 记录失败不影响主流程：内存里的 droppedInSession 仍然对。
        }
    }

    // ---------------------------------------------------------------- 字段提取

    /**
     * 把系统实际提供的内容抄成 JSON。**拿不到的字段就不写**，
     * 不补空串、不猜内容。返回 null 表示这条通知没有任何可保存的文本。
     */
    private fun extract(sbn: StatusBarNotification, notification: Notification): JSONObject? {
        val extras = notification.extras ?: return null

        val title = textOf(extras.getCharSequence(Notification.EXTRA_TITLE))
        val text = textOf(extras.getCharSequence(Notification.EXTRA_TEXT))
        val bigText = textOf(extras.getCharSequence(Notification.EXTRA_BIG_TEXT))
        val subText = textOf(extras.getCharSequence(Notification.EXTRA_SUB_TEXT))
        val lines = linesOf(extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES))

        val messaging = messagingOf(notification)

        val hasAny = title.isNotBlank() ||
            text.isNotBlank() ||
            bigText.isNotBlank() ||
            lines.isNotEmpty() ||
            messaging.messages.length() > 0
        if (!hasAny) {
            return null
        }

        val json = JSONObject()
        json.put("packageName", sbn.packageName)
        // key 可能为空（部分系统实现如此），Dart 侧会退化成按内容指纹去重。
        val key = sbn.key
        if (!key.isNullOrEmpty()) {
            json.put("key", key)
        }
        json.put("postTime", sbn.postTime)
        if (title.isNotEmpty()) json.put("title", title)
        if (text.isNotEmpty()) json.put("text", text)
        if (bigText.isNotEmpty()) json.put("bigText", bigText)
        if (subText.isNotEmpty()) json.put("subText", subText)
        if (lines.isNotEmpty()) json.put("textLines", JSONArray(lines))
        val category = notification.category
        if (!category.isNullOrEmpty()) json.put("category", category)
        if (messaging.conversationTitle != null) {
            json.put("conversationTitle", messaging.conversationTitle)
        }
        if (messaging.messages.length() > 0) {
            json.put("messages", messaging.messages)
        }
        json.put("capturedAt", System.currentTimeMillis())
        return json
    }

    private class Messaging(
        val conversationTitle: String?,
        val messages: JSONArray,
    )

    /**
     * 读 MessagingStyle。这是系统通知里**唯一**能拿到「哪条消息、谁发的、
     * 什么时候」的结构化来源——群名也只在它的 conversationTitle 里出现。
     *
     * ## 为什么直接读 extras，而不是读 `Notification.MessagingStyle` 对象
     *
     * 系统跨进程传递通知时会做「去样式化」（unparcel / strip），
     * `MessagingStyle` 这个 Parcelable 本身**通常不会出现在 extras 里**——
     * 落到 extras 的是它 build 出来的几个平铺字段：
     *
     * - `EXTRA_TEMPLATE` = `"android.app.Notification$MessagingStyle"`（判断是不是这种样式）；
     * - `EXTRA_CONVERSATION_TITLE`（群名 / 会话名）；
     * - `EXTRA_MESSAGES`（`Parcelable[]`，每项是 Bundle：`text` / `time` / `sender` / `sender_person`）。
     *
     * 2026-11-29 模拟器走查时确认了这一点：用
     * `cmd notification post -S messaging --conversation ...` 投递的通知，
     * 群里看到的群名与发送人全是「未知」——因为旧实现只找了那个不存在的
     * Parcelable。改成读平铺字段后两类字段都能取到。
     *
     * 读不到就是读不到：返回空，不拿标题去凑群名。
     */
    private fun messagingOf(notification: Notification): Messaging {
        val extras = notification.extras ?: return Messaging(null, JSONArray())

        val template = extras.getString(Notification.EXTRA_TEMPLATE)
        val looksLikeMessaging =
            (template != null && template.contains("MessagingStyle")) ||
                (extras.getParcelableArray(Notification.EXTRA_MESSAGES)?.isNotEmpty() == true)

        val conversation = textOf(extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE))
            .takeIf { it.isNotBlank() }
            // 没有 conversationTitle 时，部分应用把会话名放在 subText。
            // 只有在**确认是 MessagingStyle** 时才敢这么认，否则 subText
            // 在普通通知里是别的东西（例如「3 条新消息」）。
            ?: if (looksLikeMessaging) {
                textOf(extras.getCharSequence(Notification.EXTRA_SUB_TEXT)).takeIf { it.isNotBlank() }
            } else {
                null
            }

        val array = JSONArray()
        val raw = try {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        } catch (_: Exception) {
            null
        }
        if (raw != null) {
            for (item in raw) {
                val bundle = item as? Bundle ?: continue
                val body = textOf(bundle.getCharSequence("text"))
                val sender = personNameOf(
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            bundle.getParcelable("sender_person", Person::class.java)
                        } else {
                            @Suppress("DEPRECATION")
                            bundle.getParcelable("sender_person")
                        }
                    } catch (_: Exception) {
                        null
                    },
                ).ifEmpty {
                    textOf(bundle.getCharSequence("sender"))
                }
                if (body.isEmpty() && sender.isEmpty()) {
                    continue
                }
                val message = JSONObject()
                if (body.isNotEmpty()) message.put("text", body)
                message.put("timestamp", bundle.getLong("time", 0L))
                if (sender.isNotEmpty()) message.put("sender", sender)
                array.put(message)
            }
        }

        // 兜底：极少数实现真的把样式对象塞进 extras（自定义 ROM / 老版本）。
        if (array.length() == 0 && conversation == null) {
            val style = styleObjectOf(extras)
            if (style != null) {
                return messagingFromStyle(style)
            }
        }
        return Messaging(conversation, array)
    }

    private fun styleObjectOf(extras: Bundle): Notification.MessagingStyle? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelable(EXTRA_MESSAGING_STYLE, Notification.MessagingStyle::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelable(EXTRA_MESSAGING_STYLE)
        }
    } catch (_: Exception) {
        null
    }

    private fun messagingFromStyle(style: Notification.MessagingStyle): Messaging {
        val conversation = textOf(style.conversationTitle).takeIf { it.isNotBlank() }
        val array = JSONArray()
        // messages 只会返回通知里实际带的那几条（系统限制的数量），不是完整聊天。
        for (message in style.messages) {
            val item = JSONObject()
            val body = textOf(message.text)
            val sender = senderOf(message)
            if (body.isEmpty() && sender.isEmpty()) {
                continue
            }
            if (body.isNotEmpty()) item.put("text", body)
            item.put("timestamp", message.timestamp)
            if (sender.isNotEmpty()) item.put("sender", sender)
            array.put(item)
        }
        return Messaging(conversation, array)
    }

    /** `Person` 只在 API 28+ 有；取不到名字就返回空串，不编。 */
    private fun personNameOf(person: Person?): String {
        if (person == null) {
            return ""
        }
        val name = textOf(person.name)
        if (name.isNotBlank()) {
            return name
        }
        // 只有 uri、没有名字时，uri 是「系统给的标识」，比空着有用，但不算名字。
        return ""
    }

    private fun senderOf(message: Notification.MessagingStyle.Message): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val person: Person? = message.senderPerson
            val name = personNameOf(person)
            if (name.isNotEmpty()) {
                return name
            }
            val uri = person?.uri
            if (!uri.isNullOrBlank()) {
                return uri
            }
            return ""
        }
        @Suppress("DEPRECATION")
        return textOf(message.sender)
    }

    /** 保留原文与换行，**不做 trim**——只把 null 变成空串。 */
    private fun textOf(value: CharSequence?): String = value?.toString() ?: ""

    private fun linesOf(values: Array<CharSequence>?): List<String> {
        if (values == null) {
            return emptyList()
        }
        val out = ArrayList<String>(values.size)
        for (value in values) {
            out.add(textOf(value))
        }
        // **中间的空白行要留着**：那是系统给的排版（例如"今天\n\n三条新消息"）。
        // 只去掉首尾空行——它们多半是数组两端的填充，留着会让正文以一个
        // 空行开头。旧实现把所有空白行都过滤了，等于把原文的分段抹平。
        while (out.isNotEmpty() && out.first().isBlank()) {
            out.removeAt(0)
        }
        while (out.isNotEmpty() && out.last().isBlank()) {
            out.removeAt(out.size - 1)
        }
        return out
    }

    // ---------------------------------------------------------------- 落盘 / 读取

    private fun spoolFile(context: Context = requireContext()): File {
        val dir = File(context.filesDir, SPOOL_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("spool dir unavailable")
        }
        return File(dir, SPOOL_FILE)
    }

    /** 加密后按行追加。**只在这个单线程执行器上调用**。 */
    private fun appendLine(json: String) {
        val plain = json.toByteArray(Charsets.UTF_8)
        if (plain.size > MAX_LINE_BYTES) {
            recordDrop("line_too_large")
            return
        }
        val file = spoolFile()
        if (file.length() > MAX_SPOOL_BYTES) {
            recordDrop("spool_full")
            return
        }
        val sealed = seal(plain) ?: run {
            recordDrop("keystore_unavailable")
            return
        }
        file.appendBytes(Base64.encodeToString(sealed, Base64.NO_WRAP).toByteArray(Charsets.UTF_8))
        file.appendBytes(byteArrayOf('\n'.code.toByte()))
    }

    /**
     * 取走全部条目并删除 spool 文件。
     *
     * 返回 `List<Map>`，每项就是原生提取出来的原始字段。**不做任何解析**
     * ——解析、去重、入库全在 Dart 侧，这样这些逻辑才有自动化测试。
     *
     * 解不开的行直接丢弃并计数：宁可少一条通知，也不要把解不开的密文
     * 当成空正文写进消息列表。
     */
    fun drain(): List<Map<String, Any?>> {
        val context = requireContext()
        val file = spoolFile(context)
        if (!file.exists()) {
            return emptyList()
        }
        val out = ArrayList<Map<String, Any?>>()
        var corrupt = 0
        try {
            val lines = file.readLines(Charsets.UTF_8)
            for (line in lines) {
                if (line.isBlank()) {
                    continue
                }
                val opened = try {
                    open(Base64.decode(line, Base64.NO_WRAP))
                } catch (_: Exception) {
                    null
                }
                if (opened == null) {
                    corrupt += 1
                    continue
                }
                val json = try {
                    JSONObject(String(opened, Charsets.UTF_8))
                } catch (_: Exception) {
                    corrupt += 1
                    continue
                }
                out.add(jsonToMap(json))
            }
        } catch (_: Exception) {
            // 读失败：保留文件，下次再试（Dart 侧有去重表，不会因此产生重复）。
            return out
        }

        if (corrupt > 0) {
            recordDrop("corrupt_entry")
        }
        // 只有完整读完才删文件：中途异常会把文件留着，下次继续读。
        file.delete()
        return out
    }

    private fun jsonToMap(json: JSONObject): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            when (val value = json.get(key)) {
                is JSONArray -> {
                    val list = ArrayList<Any?>()
                    for (i in 0 until value.length()) {
                        val item = value.get(i)
                        list.add(if (item is JSONObject) jsonToMap(item) else item)
                    }
                    map[key] = list
                }
                is JSONObject -> map[key] = jsonToMap(value)
                JSONObject.NULL -> map[key] = null
                else -> map[key] = value
            }
        }
        return map
    }

    // ---------------------------------------------------------------- 加密

    private fun seal(plain: ByteArray): ByteArray? {
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val cipherText = cipher.doFinal(plain)
            val blob = ByteArray(iv.size + cipherText.size)
            System.arraycopy(iv, 0, blob, 0, iv.size)
            System.arraycopy(cipherText, 0, blob, iv.size, cipherText.size)
            blob
        } catch (_: Exception) {
            null
        }
    }

    private fun open(blob: ByteArray): ByteArray? {
        if (blob.size <= IV_BYTES) {
            return null
        }
        return try {
            val iv = blob.copyOfRange(0, IV_BYTES)
            val cipherText = blob.copyOfRange(IV_BYTES, blob.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getExistingKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            cipher.doFinal(cipherText)
        } catch (_: Exception) {
            null
        }
    }

    private fun getOrCreateKey(): SecretKey {
        keyStore().getEntry(KEY_ALIAS, null)?.let { entry ->
            (entry as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setUserAuthenticationRequired(false)
                .build(),
        )
        return generator.generateKey()
    }

    /** 解密只取已有密钥，**绝不新建**：造一把新的只会让旧条目永远解不开。 */
    private fun getExistingKey(): SecretKey {
        val entry = keyStore().getEntry(KEY_ALIAS, null)
        return (entry as? KeyStore.SecretKeyEntry)?.secretKey
            ?: throw IllegalStateException("spool key missing")
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(KEYSTORE).apply { load(null) }

    /** 供 Bridge 在自己的单线程上调用 drain（避免主线程做 IO）。 */
    fun drainAsync(callback: (List<Map<String, Any?>>) -> Unit) {
        io.execute {
            val items = try {
                drain()
            } catch (_: Exception) {
                emptyList()
            }
            mainHandler.post { callback(items) }
        }
    }
}
