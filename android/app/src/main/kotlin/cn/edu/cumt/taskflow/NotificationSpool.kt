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
import java.util.concurrent.atomic.AtomicLong
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 通知暂存队列（项目五；V2.18 改为「逐条确认」）。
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
 *   → 白名单不在？放弃
 *   → 把 sbn 交给单线程队列（其余工作全部在后台）
 *       → 提取系统给的字段
 *       → 每条一个密文文件：spool/pending/<entryId>.nentry
 *
 * Dart 侧起来后（启动、回前台、打开消息页）
 *   → `drain` 读出全部条目（**不删除**），每项带 entryId
 *   → 自己解析、去重、经 ArrangementStore 落库
 *   → 逐条 `ack` 确认：只有写库成功的才删
 * ```
 *
 * ## 为什么必须是「先处理、后删除」
 *
 * V2.17 及以前是 `drain` 读完就把整个 spool 文件删掉。Dart 侧写库失败或
 * 进程被系统杀掉时，这一批通知就彻底没了——用户既看不到消息，也没有任何
 * 「稍后会重试」的可能。
 *
 * 现在每条消息是独立文件：读不删，处理完才按 entryId 删。写库失败的那条
 * 留在原处，下次再读；已经写进库、只是没来得及确认的那条，重读时会被
 * 消息 id / 回执认成重复，**不会多出一条**。处理旧批次的同时来了新通知，
 * 它有自己的 entryId，不在旧批次的确认名单里，不会被误删。
 *
 * ## 为什么 spool 要加密
 *
 * spool 里是通知正文——用户最私密的那类文本。它虽然躺在应用私有目录
 * （不 root 拿不到），但和已加密的数据库放在同一台设备上却明文躺着，
 * 等于把整套「本地数据加密」的承诺从侧面破掉。
 *
 * 加密用一把**独立的** Keystore AES-256-GCM 密钥（别名见 [KEY_ALIAS]），
 * 与数据库包裹密钥分开。Keystore 不可用时**直接丢弃并计数**，
 * 绝不降级成明文。
 *
 * ## 容量
 *
 * 三道闸，任何一道拦下都只累加 `droppedTotal` 并记一个错误类别：
 *
 * 1. 同时排队等待写入的任务上限 [MAX_IN_FLIGHT]；
 * 2. 单条通知（JSON）序列化后上限 [MAX_LINE_BYTES]（64 KiB）；
 * 3. 暂存目录总量 [MAX_SPOOL_BYTES]（4 MiB）与条数 [MAX_ENTRIES]（512）。
 *
 * **超限不截断**：截断的正文比没有更糟——用户会把它当成完整消息。
 * 界面通过「累计丢弃 N 条」让用户知道有通知没保存。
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

    /**
     * 上一轮被挡下（证明不了记过进度）的旧迁移条目数。
     *
     * 与 `last_error` 一起给界面用：只报"阻断原因"不报"挡住了几条"，用户
     * 会以为那一批内容凭空消失了。数字只存**条数**，不存任何内容。
     */
    private const val KEY_LEGACY_HELD = "legacy_held_back"
    private const val KEY_ACCEPTED = "total_accepted"
    private const val KEY_DROPPED = "total_dropped"
    private const val KEY_CORRUPT = "total_corrupt"

    /** spool 目录名（应用私有 `filesDir` 下）。 */
    const val SPOOL_DIR = "notification_spool"
    private const val PENDING_DIR = "pending"
    private const val BAD_DIR = "bad"
    private const val ENTRY_SUFFIX = SpoolRules.ENTRY_SUFFIX

    /** V2.17 及以前的单文件队列；启动时一次性迁移成逐条文件。 */
    private const val LEGACY_FILE = "spool.bin"

    /**
     * 单条通知（JSON）序列化后的上限。
     *
     * 64 KiB 的依据：一条通知正文是给人读的，正常聊天/邮件远小于此；
     * 放大到 4 倍是为了容纳「长邮件 + 多段引用」这类真的长通知。
     * SQLite 的 TEXT 与 Flutter 的 String 都能轻松放下，限制存在的原因
     * 是防御异常数据（某个应用把整个日志塞进通知），不是存储能力。
     *
     * 数值定义在 [SpoolRules]：容量判定是纯逻辑，放在那里才能在 JVM 上测。
     */
    private const val MAX_LINE_BYTES = SpoolRules.MAX_LINE_BYTES

    /** 暂存目录总量上限。4 MiB ≈ 数百条长通知，够 Dart 侧一天内取走。 */
    private const val MAX_SPOOL_BYTES = SpoolRules.MAX_SPOOL_BYTES

    /** 暂存条数上限：防止小文件把目录塞满。 */
    private const val MAX_ENTRIES = SpoolRules.MAX_ENTRIES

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

    /** entryId 的序号部分：同一毫秒内多条通知也能保持唯一与先后。 */
    private val sequence = AtomicLong(0)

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
        return HashSet(p.getStringSet(KEY_ENABLED_SOURCES, emptySet()) ?: emptySet())
    }

    // ---------------------------------------------------------------- 白名单

    fun currentSources(): List<String> = enabledSources.sorted()

    fun setSources(packages: Collection<String>) {
        val cleaned = packages.mapNotNull { it.trim().takeIf(String::isNotEmpty) }.toSet()
        enabledSources = cleaned
        requirePrefs().edit().putStringSet(KEY_ENABLED_SOURCES, HashSet(cleaned)).apply()
    }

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

    /** 记录一条**安全的**错误类型名，不写正文、不写群名、不写发送人。 */
    fun noteError(type: String) {
        requirePrefs().edit().putString(KEY_LAST_ERROR, type).apply()
    }

    fun lastConnectedAt(): Long = requirePrefs().getLong(KEY_LAST_CONNECTED, 0L)

    fun lastDisconnectedAt(): Long = requirePrefs().getLong(KEY_LAST_DISCONNECTED, 0L)

    fun lastError(): String? = requirePrefs().getString(KEY_LAST_ERROR, null)

    /** 记下这一轮挡了多少条；0 也要写，否则界面会一直显示上一轮的数字。 */
    fun noteLegacyHeld(count: Int) {
        requirePrefs().edit().putLong(KEY_LEGACY_HELD, count.toLong()).apply()
    }

    fun legacyHeldBack(): Long = requirePrefs().getLong(KEY_LEGACY_HELD, 0L)

    fun acceptedTotal(): Long = requirePrefs().getLong(KEY_ACCEPTED, 0L)

    fun droppedTotal(): Long = requirePrefs().getLong(KEY_DROPPED, 0L)

    fun droppedInSession(): Int = droppedSession.get()

    /** 累计读不出（密钥不可用 / 密文损坏）的暂存条数。 */
    fun corruptTotal(): Long = requirePrefs().getLong(KEY_CORRUPT, 0L)

    // ---------------------------------------------------------------- 收取

    /**
     * 收到一条通知。**在主线程调用，必须很快返回**。
     *
     * 这里只做两件不需要解析 extras 的事：
     * 1. 白名单/常驻/分组摘要这类**一眼就能排除**的通知直接丢弃；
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
            // 用户没勾这个来源。**默认不收集**，静默丢弃、不计数——
            // 这不是异常，是用户的选择。
            return
        }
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
                val entryId = newEntryId()
                payload.put("entryId", entryId)
                // **只有真的写成了才计成功**。旧实现不管 writeEntry 是否因为
                // 超限 / 密钥不可用 / 写盘失败而放弃，都加一次 accepted，
                // 于是「累计接收 N 条」里混着从未落盘的那些。
                if (writeEntry(entryId, payload.toString())) {
                    val p = prefs
                    p?.edit()
                        ?.putLong(KEY_ACCEPTED, p.getLong(KEY_ACCEPTED, 0L) + 1L)
                        ?.apply()
                }
            } catch (error: Exception) {
                recordDrop(error.javaClass.simpleName)
            } finally {
                inFlight.decrementAndGet()
            }
        }
    }

    private fun newEntryId(): String {
        val stamp = System.currentTimeMillis()
        val seq = sequence.incrementAndGet()
        return String.format("%013d_%06d", stamp, seq)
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

    private fun recordCorrupt(count: Int) {
        try {
            val p = requirePrefs()
            p.edit()
                .putLong(KEY_CORRUPT, p.getLong(KEY_CORRUPT, 0L) + count.toLong())
                .putString(KEY_LAST_ERROR, "corrupt_entry")
                .apply()
        } catch (_: Exception) {
            // 计数失败不影响「继续处理其他正常条目」。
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
     * 系统跨进程传递通知时会做「去样式化」，`MessagingStyle` 这个 Parcelable
     * 本身**通常不会出现在 extras 里**，落到 extras 的是平铺字段：
     * `EXTRA_TEMPLATE` / `EXTRA_CONVERSATION_TITLE` / `EXTRA_MESSAGES`。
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
                // 0 表示系统没给时间；Dart 侧会把它当成「未提供」，不是 1970 年。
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
        return textOf(person.name)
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
        // **中间的空白行要留着**：那是系统给的排版。只去掉首尾空行。
        while (out.isNotEmpty() && out.first().isBlank()) {
            out.removeAt(0)
        }
        while (out.isNotEmpty() && out.last().isBlank()) {
            out.removeAt(out.size - 1)
        }
        return out
    }

    // ---------------------------------------------------------------- 目录

    private fun spoolRoot(context: Context = requireContext()): File {
        val dir = File(context.filesDir, SPOOL_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("spool dir unavailable")
        }
        return dir
    }

    private fun pendingDir(context: Context = requireContext()): File {
        val dir = File(spoolRoot(context), PENDING_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("spool pending dir unavailable")
        }
        return dir
    }

    private fun badDir(context: Context = requireContext()): File {
        val dir = File(spoolRoot(context), BAD_DIR)
        if (!dir.isDirectory && !dir.mkdirs()) {
            throw IllegalStateException("spool bad dir unavailable")
        }
        return dir
    }

    private fun entries(context: Context = requireContext()): List<File> {
        val files = pendingDir(context).listFiles { file ->
            file.isFile && file.name.endsWith(ENTRY_SUFFIX)
        } ?: return emptyList()
        // entryId 以毫秒时间戳开头，字典序就是到达顺序。
        return files.sortedBy { it.name }
    }

    private fun totalBytes(context: Context): Long {
        var total = 0L
        for (file in entries(context)) {
            total += file.length()
        }
        return total
    }

    /**
     * 清掉写了一半的临时文件。
     *
     * 只在 IO 线程上调用，而写也在这条线程上，所以不会删到正在写的那个。
     * 不清理的话，进程在 `writeBytes` 与 `renameTo` 之间被杀一次就留一个
     * `.tmp`，久了会把目录塞满——而它们不会被 `entries()` 统计，也不会被
     * 容量判定看见。
     */
    private fun cleanupTempFiles(context: Context) {
        try {
            pendingDir(context)
                .listFiles { file: File -> file.isFile && file.name.endsWith(".tmp") }
                ?.forEach { it.delete() }
        } catch (_: Exception) {
            // 清理失败不影响收取本身。
        }
    }

    /** 加密写一条。**只在这个单线程执行器上调用**。返回是否真的写成。 */
    private fun writeEntry(entryId: String, json: String): Boolean {
        val plain = json.toByteArray(Charsets.UTF_8)
        if (SpoolRules.lineTooLarge(plain.size, MAX_LINE_BYTES)) {
            recordDrop("line_too_large")
            return false
        }
        val context = requireContext()
        val existing = entries(context)
        val sealed = seal(plain) ?: run {
            // 密钥不可用：不降级成明文，也不占容量。
            recordDrop("keystore_unavailable")
            return false
        }
        val payload = Base64.encodeToString(sealed, Base64.NO_WRAP).toByteArray(Charsets.UTF_8)
        // **上限要把这一条的密文算进去**。旧实现只比较「已有总量 > 上限」，
        // 于是还剩 100 字节时仍然照写，写完之后才超。
        val verdict = SpoolRules.capacityFor(
            entryCount = existing.size,
            currentBytes = totalBytes(context),
            addingBytes = payload.size.toLong(),
            maxEntries = MAX_ENTRIES,
            maxBytes = MAX_SPOOL_BYTES,
        )
        if (verdict != SpoolRules.Capacity.Ok) {
            recordDrop("spool_full")
            return false
        }
        return writeSealed(context, entryId, payload)
    }

    /** 先写临时文件再改名：中途被杀不会留下半行密文，也不会覆盖已有条目。 */
    private fun writeSealed(context: Context, entryId: String, payload: ByteArray): Boolean {
        val dir = try {
            pendingDir(context)
        } catch (_: Exception) {
            return false
        }
        val target = File(dir, "$entryId$ENTRY_SUFFIX")
        val temp = File(dir, "$entryId.tmp")
        return try {
            temp.writeBytes(payload)
            if (temp.renameTo(target)) {
                true
            } else {
                temp.delete()
                false
            }
        } catch (_: Exception) {
            temp.delete()
            false
        }
    }

    // ---------------------------------------------------------------- 读取 / 确认

    /**
     * 读出全部条目，**不删除**。
     *
     * 返回 `{items, corrupt, quarantineFailed, pending, legacyPending, error}`。
     *
     * ## 三种失败必须分开
     *
     * - **密钥不可用**：这是"现在读不了"，不是"内容坏了"。此时直接返回错误，
     *   一条都不动——否则会在用户刚重启、还没解锁 Keystore 的时候把整个暂存
     *   搬进坏项目录，内容永久找不回来。
     * - **密文损坏 / JSON 坏了**：内容确实不可恢复。移到 `bad/` 保留密文，
     *   计数后继续处理其他条目。
     * - **隔离失败**：内容还在原地（没有被删），计 [quarantineFailed]，
     *   下一轮再试，不谎称"已跳过"。
     */
    fun drainEntries(): Map<String, Any?> {
        val context = requireContext()

        // 迁移要在读取之前完成；它自己会因为读不了而放弃并保留旧文件。
        val migration = migrateLegacySpool(context)
        cleanupTempFiles(context)
        // 迁移这一轮的隔离结果也要算进**这一轮**的报告：只搬旧队列里的坏
        // 条目时，用户以前只能看到"没有新的系统通知"，而实际上有一条内容
        // 已经确认读不出来。它不加进下面的读取循环，所以不会重复计数。
        var migratedQuarantined = migration.quarantined

        val initial = entries(context)
        if (initial.isNotEmpty()) {
            // 先确认密钥可用：不可用时一条都别碰。
            val keyUsable = try {
                getExistingKey()
                true
            } catch (_: Exception) {
                false
            }
            if (!keyUsable) {
                return emptyDrain(
                    pending = initial.size,
                    legacyPending = migration.pending,
                    error = "keystore_unavailable",
                    corrupt = migratedQuarantined,
                    legacyError = migration.error,
                    legacyHeldBack = migration.unproven.size,
                )
            }
        }

        val items = ArrayList<Map<String, Any?>>()
        var corrupt = 0
        var quarantineFailed = 0
        var readFailed = 0
        var unknownFailed = 0

        for (file in entries(context)) {
            val fileId = file.name.removeSuffix(ENTRY_SUFFIX)
            // 迁移把内容写进了暂存，但**证明不了它记过进度**（进度文件写不进去，
            // 或者写完后撤销副本也没成功）。这一条不能交出去：上层写库成功就会
            // 确认删除，而同一行还躺在旧文件里、进度里又没有它——下一轮进度恢复
            // 可写时会再搬一遍，用户看到重复消息。
            //
            // 留在原地、这一轮跳过，等下一次迁移把进度补记上；补记成功后它会自动
            // 从 unproven 里消失，下一轮正常收取。**只跳过这一条**，同一批里
            // 与旧迁移无关的新通知照常处理。
            if (migration.unproven.contains(fileId)) {
                continue
            }
            // 1) **读文件**。读不出来是 I/O 问题，不是内容坏了：
            //    旧实现把读失败和 Base64 解析失败一起当成 null，于是
            //    一次临时性的文件错误就把可恢复的通知搬进了隔离目录。
            val text = try {
                file.readText(Charsets.UTF_8).trim()
            } catch (error: Exception) {
                when (SpoolRules.classifyFailure(error)) {
                    SpoolRules.FailureKind.IoError,
                    SpoolRules.FailureKind.KeyUnavailable,
                    -> readFailed += 1

                    else -> unknownFailed += 1
                }
                continue
            }
            // 2) 空文件里没有任何可恢复内容，按格式损坏处理。
            if (text.isEmpty()) {
                when (quarantine(context, file)) {
                    QuarantineResult.Moved -> corrupt += 1
                    else -> quarantineFailed += 1
                }
                continue
            }
            val blob = try {
                Base64.decode(text, Base64.NO_WRAP)
            } catch (_: Exception) {
                null
            }
            if (blob == null) {
                when (quarantine(context, file)) {
                    QuarantineResult.Moved -> corrupt += 1
                    else -> quarantineFailed += 1
                }
                continue
            }
            // 3) 解密。只有「认证失败」才是确定损坏。
            val opened = openWithReason(blob)
            if (opened is OpenResult.Failed) {
                when (opened.kind) {
                    SpoolRules.FailureKind.KeyUnavailable -> {
                        // 中途密钥不可用：剩下的都不动，报错让 Dart 下次再试。
                        return emptyDrain(
                            pending = entries(context).size,
                            legacyPending = migration.pending,
                            error = "keystore_unavailable",
                            corrupt = migratedQuarantined + corrupt,
                            legacyError = migration.error,
                            legacyHeldBack = migration.unproven.size,
                        )
                    }

                    SpoolRules.FailureKind.AuthFailed -> {
                        when (quarantine(context, file)) {
                            QuarantineResult.Moved -> corrupt += 1
                            else -> quarantineFailed += 1
                        }
                    }

                    // I/O 与未知异常：内容可能完好，**保留原文件**。
                    SpoolRules.FailureKind.IoError -> readFailed += 1
                    SpoolRules.FailureKind.Unknown -> unknownFailed += 1
                }
                continue
            }
            val bytes = (opened as OpenResult.Ok).bytes
            val json = try {
                JSONObject(String(bytes, Charsets.UTF_8))
            } catch (_: Exception) {
                null
            }
            if (json == null) {
                // 解密成功但 JSON 明确无效：内容确定不可用，隔离。
                when (quarantine(context, file)) {
                    QuarantineResult.Moved -> corrupt += 1
                    else -> quarantineFailed += 1
                }
                continue
            }
            // entryId 以文件名为主：JSON 里的那份只用于校验，防止文件被换过。
            if (json.optString("entryId").isEmpty()) {
                json.put("entryId", fileId)
            }
            items.add(jsonToMap(json))
        }

        if (corrupt > 0) {
            recordCorrupt(corrupt)
        }
        // 隔离目录也要有上限：否则它只会越来越大，而里面的内容早已不可恢复。
        pruneQuarantine(context)

        return mapOf(
            "items" to items,
            // 迁移中本轮隔离的 + 读取暂存时隔离的：两处都计入当轮，
            // 迁移那部分只在本轮新隔离时才算，不会跨轮重复。
            "corrupt" to (migratedQuarantined + corrupt),
            "quarantineFailed" to quarantineFailed,
            "readFailed" to readFailed,
            "unknownFailed" to unknownFailed,
            "pending" to entries(context).size,
            "legacyPending" to migration.pending,
            // 迁移没完成但不是致命的（写盘失败、隔离失败、旧文件删不掉、暂存满）：
            // 内容都留在原地，如实告诉上层，别让它以为"已经搬完了"。
            "legacyError" to migration.error,
            // 进度不可信（被截断 / 无校验的旧格式 / 读不出）：这一轮一行都没搬。
            // 与"迁移没搬完"分开报，界面才能说清"停下来了"而不是"下次会再试"。
            "legacyHalted" to migration.halted,
            // 被挡下、这一轮不交给上层的旧迁移条目有几条。它们**确实在暂存里**
            // （读得出来、写得进去），只是证明不了记过进度；不报的话用户只会
            // 看到"旧内容原样保留"却不知道有一部分已经搬进新队列、暂时收不了。
            "legacyHeldBack" to migration.unproven.size,
        )
    }

    private fun emptyDrain(
        pending: Int,
        legacyPending: Int,
        error: String,
        corrupt: Int = 0,
        legacyError: String? = null,
        legacyHeldBack: Int = 0,
    ): Map<String, Any?> = mapOf(
        "items" to emptyList<Map<String, Any?>>(),
        // 这一轮在迁移里已经隔离的条目不能因为后面读取失败就"消失"：
        // 它们确实被搬进了 bad/，报告里必须照样算上。
        "corrupt" to corrupt,
        "quarantineFailed" to 0,
        "readFailed" to 0,
        "unknownFailed" to 0,
        "pending" to pending,
        "legacyPending" to legacyPending,
        "legacyError" to legacyError,
        "legacyHalted" to false,
        "legacyHeldBack" to legacyHeldBack,
        "error" to error,
    )

    /**
     * 逐条确认删除，返回**逐项结果**。
     *
     * ```
     * deleted  真的删掉了
     * missing  本来就不在（重复确认）
     * invalid  ID 非法，拒绝执行
     * failed   文件在，但删不掉
     * ```
     *
     * 只回数量时，调用方无法区分这四种，只能把差额一律当成"还在暂存里"。
     */
    fun ack(entryIds: List<String>): Map<String, Any?> {
        val deleted = ArrayList<String>()
        val missing = ArrayList<String>()
        val invalid = ArrayList<String>()
        val failed = ArrayList<String>()
        if (entryIds.isEmpty()) {
            return ackMap(deleted, missing, invalid, failed)
        }
        val dir = try {
            pendingDir()
        } catch (_: Exception) {
            return mapOf("error" to "spool_unavailable")
        }
        for (raw in entryIds) {
            val id = SpoolRules.entryIdOrNull(raw)
            if (id == null) {
                invalid.add(raw)
                continue
            }
            val file = File(dir, "$id$ENTRY_SUFFIX")
            when {
                !file.isFile -> missing.add(id)
                file.delete() -> deleted.add(id)
                else -> failed.add(id)
            }
        }
        return ackMap(deleted, missing, invalid, failed)
    }

    private fun ackMap(
        deleted: List<String>,
        missing: List<String>,
        invalid: List<String>,
        failed: List<String>,
    ): Map<String, Any?> = mapOf(
        "deleted" to deleted,
        "missing" to missing,
        "invalid" to invalid,
        "failed" to failed,
    )

    /** 隔离一条坏条目的结果。 */
    private enum class QuarantineResult {
        /** 已经移出 pending，原文件不在了。 */
        Moved,

        /** 坏目录里已有副本，但原文件删不掉——内容保住了，位置还没腾出来。 */
        CopiedOriginalKept,

        /** 连副本都没写成。原文件必须原样保留。 */
        Failed,
    }

    /**
     * 把一条读不出的条目移进 `bad/`，**保留密文**。
     *
     * 旧实现无论 `delete()` 成不成功都返回 true，于是「复制成功但删不掉」
     * 会被当成已隔离：计数说搬走了，实际下一轮还会读到同一份，重复计数。
     * 现在三态分开，只有原文件真的不在了才算 [QuarantineResult.Moved]。
     */
    private fun quarantine(context: Context, file: File): QuarantineResult {
        return try {
            val target = File(badDir(context), file.name)
            if (file.renameTo(target)) {
                return QuarantineResult.Moved
            }
            // 跨挂载点或目标已存在时 rename 会失败，退一步复制再删。
            // 上一轮已经复制过（内容长度一致）就不再重复写一遍。
            if (!target.isFile || target.length() != file.length()) {
                file.copyTo(target, overwrite = true)
            }
            if (!target.isFile || target.length() != file.length()) {
                QuarantineResult.Failed
            } else if (file.delete()) {
                QuarantineResult.Moved
            } else {
                QuarantineResult.CopiedOriginalKept
            }
        } catch (_: Exception) {
            QuarantineResult.Failed
        }
    }

    /**
     * 给隔离目录设上限：超了就从最旧的开始删。
     *
     * 隔离只保留密文，本来就已经不可恢复，删掉不影响用户能看到的任何东西；
     * 反过来，不清理会让它随使用时间无限增长。规则在
     * [SpoolRules.pruneCount] 里（纯函数，有 JVM 单测）。
     *
     * 只允许删「真正的隔离文件」（`.nentry` / `.legacy`），不碰临时文件以外
     * 的任何东西——清理动作出错远比不上误删严重。
     */
    private fun pruneQuarantine(context: Context) {
        try {
            val dir = badDir(context)
            val files = dir.listFiles { file: File ->
                file.isFile &&
                    (file.name.endsWith(ENTRY_SUFFIX) || file.name.endsWith(".legacy"))
            } ?: return
            if (files.size <= 1) {
                return
            }
            val oldestFirst = files.sortedBy { it.lastModified() }
            val remove = SpoolRules.pruneCount(oldestFirst.map { it.length() })
            for (index in 0 until remove) {
                oldestFirst[index].delete()
            }
        } catch (_: Exception) {
            // 清理失败不影响这一轮收取。
        }
    }

    /**
     * 迁移结果。
     *
     * [halted] 表示「进度不可信，这一轮一条都没搬」：调用方必须停止搬迁这张
     * 旧表、保留旧文件，并如实上报。
     *
     * **但它不等于「停止收取」**：暂存里原有的条目与进度无关，它们的正文
     * 早就在磁盘上了，照样可以交给 Dart 写库并确认删除。旧实现把两者混为
     * 一谈——进度一旦不可读，连新通知都收不了，用户会以为通知功能坏了。
     *
     * [quarantined] 是本轮**新**隔离的条数：只统计这一轮真正搬进 `bad/` 的行，
     * 已经隔离过的行下一轮直接跳过，所以不会重复计数。
     */
    private class MigrationOutcome(
        val pending: Int,
        val error: String? = null,
        val halted: Boolean = false,
        val quarantined: Int = 0,
        /** 暂存里有文件、但证明不了记过进度的条目：这一轮不许交给上层。 */
        val unproven: Set<String> = emptySet(),
    )

    /**
     * V2.17 的单文件队列 → 逐条文件。
     *
     * 编排本身在 [LegacySpoolMigrator]（只碰文件与进度文件，因此可以在 JVM
     * 单测里跑真实文件），这里只提供 Keystore 与 Context：
     *
     * - 解码：Base64 → AES-GCM → JSON，并区分「密钥不可用 / 确定损坏 / 说不清」；
     * - 加密：`seal` + Base64，写进 `.nentry` 的字节。
     *
     * 顺序与状态表见 [LegacySpoolMigrator] 的类注释；这里只做两件事：
     * 把上下文喂进去、把损坏计数记到偏好里。
     */
    private fun migrateLegacySpool(context: Context): MigrationOutcome {
        val root = spoolRoot(context)
        val migrator = LegacySpoolMigrator(
            legacyFile = File(root, LEGACY_FILE),
            pendingDir = pendingDir(context),
            badDir = badDir(context),
            journal = LegacyProgressJournal(File(root, LegacyProgressJournal.FILE_NAME)),
            codec = object : LegacySpoolMigrator.Codec {
                override fun decode(line: String, entryId: String): LegacySpoolMigrator.Decoded {
                    val blob = try {
                        Base64.decode(line, Base64.NO_WRAP)
                    } catch (_: Exception) {
                        return LegacySpoolMigrator.Decoded.Corrupt
                    }
                    return when (val opened = openWithReason(blob)) {
                        is OpenResult.Ok -> try {
                            val json = JSONObject(String(opened.bytes, Charsets.UTF_8))
                            json.put("entryId", entryId)
                            LegacySpoolMigrator.Decoded.Ok(
                                json.toString().toByteArray(Charsets.UTF_8),
                            )
                        } catch (_: Exception) {
                            // 解密成功、JSON 明确无效：内容确定不可用。
                            LegacySpoolMigrator.Decoded.Corrupt
                        }

                        is OpenResult.Failed -> when (opened.kind) {
                            SpoolRules.FailureKind.AuthFailed ->
                                LegacySpoolMigrator.Decoded.Corrupt

                            SpoolRules.FailureKind.KeyUnavailable ->
                                LegacySpoolMigrator.Decoded.KeyUnavailable

                            SpoolRules.FailureKind.IoError,
                            SpoolRules.FailureKind.Unknown,
                            -> LegacySpoolMigrator.Decoded.Retry
                        }
                    }
                }

                override fun encode(plain: ByteArray): ByteArray? {
                    val sealed = seal(plain) ?: return null
                    return Base64.encodeToString(sealed, Base64.NO_WRAP)
                        .toByteArray(Charsets.UTF_8)
                }
            },
            maxLineBytes = MAX_LINE_BYTES,
        )
        val result = try {
            migrator.run()
        } catch (_: Exception) {
            // 迁移里出现没预料到的异常：一行都不确认，报错让下一轮重试。
            //
            // 这时候连"哪几行搬过"都不知道，**只能保守处理**：暂存里凡是旧队列
            // 留下的条目（`mig_` 前缀）这一轮都不交出去。少交一轮只是晚一轮
            // 收取，交错了就是重复消息。下一轮迁移正常跑起来时，这个集合会
            // 按真实进度重新算，之前挡住的会自动放行。
            noteError("legacy_migration_failed")
            val held = legacyPendingIds(context)
            noteLegacyHeld(held.size)
            return MigrationOutcome(
                pending = 1,
                error = "legacy_migration_failed",
                halted = true,
                unproven = held,
            )
        }
        if (result.quarantined > 0) {
            recordCorrupt(result.quarantined)
        }
        if (result.error != null) {
            noteError(result.error)
        }
        // 挡住几条也要落盘：界面要能说清"这些内容没被丢，只是这一轮不收取"。
        noteLegacyHeld(result.unproven.size)
        return MigrationOutcome(
            pending = result.pending,
            error = result.error,
            halted = result.halted,
            quarantined = result.quarantined,
            unproven = result.unproven,
        )
    }

    /** 暂存里所有**旧队列迁移产生的**条目 ID（不管有没有记过进度）。 */
    private fun legacyPendingIds(context: Context): Set<String> =
        entries(context)
            .mapNotNull { SpoolRules.entryIdOrNull(it.name) }
            .filter { SpoolRules.isLegacyEntryId(it) }
            .toSet()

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

    /** 解密结果：分得清「密钥没了」「内容坏了」「说不清」。 */
    private sealed class OpenResult {
        class Ok(val bytes: ByteArray) : OpenResult()

        /** 失败，并带上分类。只有 [SpoolRules.FailureKind.AuthFailed] 可以隔离。 */
        class Failed(val kind: SpoolRules.FailureKind) : OpenResult()
    }

    /**
     * 解密一条暂存记录。
     *
     * 旧实现把任何异常都变成 null，于是「密钥暂时不可用」「I/O 出错」
     * 与「密文损坏」在调用方看来完全一样——前两者稍后再读就能恢复，
     * 后者才是真的没了。处置完全不同：可恢复的原样等下轮，确定的才隔离。
     *
     * 这里的判据交给 [SpoolRules.classifyFailure]：按异常类型分，不按文案分。
     */
    private fun openWithReason(blob: ByteArray): OpenResult {
        if (blob.size <= IV_BYTES) {
            // 连 IV 都不够：这不是"暂时读不了"，是格式确定不对。
            return OpenResult.Failed(SpoolRules.FailureKind.AuthFailed)
        }
        val key = try {
            getExistingKey()
        } catch (error: Exception) {
            val kind = SpoolRules.classifyFailure(error)
            return OpenResult.Failed(
                if (kind == SpoolRules.FailureKind.Unknown) {
                    SpoolRules.FailureKind.KeyUnavailable
                } else {
                    kind
                },
            )
        }
        return try {
            val iv = blob.copyOfRange(0, IV_BYTES)
            val cipherText = blob.copyOfRange(IV_BYTES, blob.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            OpenResult.Ok(cipher.doFinal(cipherText))
        } catch (error: Exception) {
            OpenResult.Failed(SpoolRules.classifyFailure(error))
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

    /** 供 Bridge 在自己的单线程上调用（避免主线程做 IO）。 */
    fun drainAsync(callback: (Map<String, Any?>) -> Unit) {
        io.execute {
            val result = try {
                drainEntries()
            } catch (_: Exception) {
                // **不能**返回一个空列表：那会让 Dart 侧把"读失败"显示成
                // "没有新的系统通知"。项还在暂存里，如实报错。
                emptyDrain(pending = 0, legacyPending = 0, error = "drain_failed")
            }
            mainHandler.post { callback(result) }
        }
    }

    fun ackAsync(entryIds: List<String>, callback: (Map<String, Any?>) -> Unit) {
        io.execute {
            val result = try {
                ack(entryIds)
            } catch (error: Exception) {
                mapOf("error" to error.javaClass.simpleName)
            }
            mainHandler.post { callback(result) }
        }
    }
}
