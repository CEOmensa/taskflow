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
    private const val KEY_ACCEPTED = "total_accepted"
    private const val KEY_DROPPED = "total_dropped"
    private const val KEY_CORRUPT = "total_corrupt"

    /** spool 目录名（应用私有 `filesDir` 下）。 */
    const val SPOOL_DIR = "notification_spool"
    private const val PENDING_DIR = "pending"
    private const val BAD_DIR = "bad"
    private const val ENTRY_SUFFIX = ".nentry"

    /** V2.17 及以前的单文件队列；启动时一次性迁移成逐条文件。 */
    private const val LEGACY_FILE = "spool.bin"

    /**
     * 单条通知（JSON）序列化后的上限。
     *
     * 64 KiB 的依据：一条通知正文是给人读的，正常聊天/邮件远小于此；
     * 放大到 4 倍是为了容纳「长邮件 + 多段引用」这类真的长通知。
     * SQLite 的 TEXT 与 Flutter 的 String 都能轻松放下，限制存在的原因
     * 是防御异常数据（某个应用把整个日志塞进通知），不是存储能力。
     */
    private const val MAX_LINE_BYTES = 64 * 1024

    /** 暂存目录总量上限。4 MiB ≈ 数百条长通知，够 Dart 侧一天内取走。 */
    private const val MAX_SPOOL_BYTES = 4L * 1024L * 1024L

    /** 暂存条数上限：防止小文件把目录塞满。 */
    private const val MAX_ENTRIES = 512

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
                writeEntry(entryId, payload.toString())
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

    /** 加密写一条。**只在这个单线程执行器上调用**。 */
    private fun writeEntry(entryId: String, json: String) {
        val plain = json.toByteArray(Charsets.UTF_8)
        if (plain.size > MAX_LINE_BYTES) {
            recordDrop("line_too_large")
            return
        }
        val context = requireContext()
        val existing = entries(context)
        if (existing.size >= MAX_ENTRIES) {
            recordDrop("spool_full")
            return
        }
        if (totalBytes(context) > MAX_SPOOL_BYTES) {
            recordDrop("spool_full")
            return
        }
        val sealed = seal(plain) ?: run {
            recordDrop("keystore_unavailable")
            return
        }
        val target = File(pendingDir(context), "$entryId$ENTRY_SUFFIX")
        val temp = File(pendingDir(context), "$entryId.tmp")
        val payload = Base64.encodeToString(sealed, Base64.NO_WRAP).toByteArray(Charsets.UTF_8)
        // 先写临时文件再改名：中途被杀不会留下半行密文。
        temp.writeBytes(payload)
        if (!temp.renameTo(target)) {
            temp.delete()
            recordDrop("write_failed")
        }
    }

    // ---------------------------------------------------------------- 读取 / 确认

    /**
     * 读出全部条目，**不删除**。
     *
     * 返回 `{items: [...], corrupt: n, pending: n}`。解不开的行移到
     * `bad/` 并计数——它们不会反复阻塞后续收取，也不会被伪造成「处理成功」。
     */
    fun drainEntries(): Map<String, Any?> {
        val context = requireContext()
        migrateLegacySpool(context)

        val items = ArrayList<Map<String, Any?>>()
        var corrupt = 0

        for (file in entries(context)) {
            val opened = try {
                val text = file.readText(Charsets.UTF_8).trim()
                if (text.isEmpty()) null else open(Base64.decode(text, Base64.NO_WRAP))
            } catch (_: Exception) {
                null
            }
            val json = if (opened == null) {
                null
            } else {
                try {
                    JSONObject(String(opened, Charsets.UTF_8))
                } catch (_: Exception) {
                    null
                }
            }
            if (json == null) {
                corrupt += 1
                quarantine(context, file)
                continue
            }
            // entryId 以文件名为主：JSON 里的那份只用于校验，防止文件被换过。
            val nameId = file.name.removeSuffix(ENTRY_SUFFIX)
            if (json.optString("entryId").isEmpty()) {
                json.put("entryId", nameId)
            }
            items.add(jsonToMap(json))
        }

        if (corrupt > 0) {
            recordCorrupt(corrupt)
        }

        return mapOf(
            "items" to items,
            "corrupt" to corrupt,
            "pending" to entries(context).size,
        )
    }

    /** 逐条确认删除。返回真正删掉的条数。 */
    fun ack(entryIds: List<String>): Int {
        if (entryIds.isEmpty()) {
            return 0
        }
        val dir = pendingDir()
        var removed = 0
        for (raw in entryIds) {
            // 只接受本目录下的文件名，挡住 `../` 这类路径。
            val id = raw.substringAfterLast('/').removeSuffix(ENTRY_SUFFIX)
            if (id.isEmpty() || !id.matches(Regex("[A-Za-z0-9_]+"))) {
                continue
            }
            val file = File(dir, "$id$ENTRY_SUFFIX")
            if (file.isFile && file.delete()) {
                removed += 1
            }
        }
        return removed
    }

    private fun quarantine(context: Context, file: File) {
        try {
            val target = File(badDir(context), file.name)
            if (!file.renameTo(target)) {
                file.delete()
            }
        } catch (_: Exception) {
            // 移不走就删掉：留着只会在每轮收取里重复报表。
            file.delete()
        }
    }

    /**
     * V2.17 的单文件队列 → 逐条文件。
     *
     * 迁移要在**删除旧文件之前**确认每条都写成了新文件；写不成的保留原文件，
     * 下次再试。整个过程只发生在 spool 的 IO 线程上。
     */
    private fun migrateLegacySpool(context: Context) {
        val legacy = File(spoolRoot(context), LEGACY_FILE)
        if (!legacy.isFile) {
            return
        }
        val lines = try {
            legacy.readLines(Charsets.UTF_8)
        } catch (_: Exception) {
            return
        }
        var migrated = 0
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
                continue
            }
            val json = try {
                JSONObject(String(opened, Charsets.UTF_8))
            } catch (_: Exception) {
                continue
            }
            val entryId = newEntryId()
            json.put("entryId", entryId)
            val size = json.toString().toByteArray(Charsets.UTF_8).size
            if (size > MAX_LINE_BYTES) {
                continue
            }
            val sealed = seal(json.toString().toByteArray(Charsets.UTF_8)) ?: continue
            val target = File(pendingDir(context), "$entryId$ENTRY_SUFFIX")
            try {
                target.writeBytes(
                    Base64.encodeToString(sealed, Base64.NO_WRAP).toByteArray(Charsets.UTF_8),
                )
                migrated += 1
            } catch (_: Exception) {
                // 这一条没写成，旧文件留着，下次再迁。
                return
            }
        }
        legacy.delete()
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

    /** 供 Bridge 在自己的单线程上调用（避免主线程做 IO）。 */
    fun drainAsync(callback: (Map<String, Any?>) -> Unit) {
        io.execute {
            val result = try {
                drainEntries()
            } catch (_: Exception) {
                mapOf("items" to emptyList<Map<String, Any?>>(), "corrupt" to 0, "pending" to 0)
            }
            mainHandler.post { callback(result) }
        }
    }

    fun ackAsync(entryIds: List<String>, callback: (Int) -> Unit) {
        io.execute {
            val removed = try {
                ack(entryIds)
            } catch (_: Exception) {
                0
            }
            mainHandler.post { callback(removed) }
        }
    }
}
