package cn.edu.cumt.taskflow

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 通知监听 ↔ Flutter 的通道（项目五）。
 *
 * ## 为什么权限状态必须由原生侧回答
 *
 * 「通知使用权」不是 Android 的运行时权限，没有 `checkSelfPermission`。
 * 它只存在于系统的 `enabled_notification_listeners` 设置里。Dart 侧看不到，
 * 所以凡是「现在到底有没有权限」「服务到底连上没有」，只能在这里查。
 *
 * ## 三个不准
 *
 * 1. **不准把 `POST_NOTIFICATIONS` 当成读取权限**。那是 Android 13 的
 *    「能不能给我弹通知」，与「我能不能读别人的通知」是两回事，本项目
 *    根本没申请它（应用自己不发通知）。
 * 2. **不准在 `getActiveNotifications()` 上做后台轮询**。它只在用户主动点
 *    「同步当前通知」时调用一次——后台循环扫描等于把监听变成抓取。
 * 3. **不准在返回值里带通知正文**。`drain` 返回的是 spool 里的原始字段，
 *    这里只是搬运，不解析、不打印。
 */
object NotificationBridge : MethodChannel.MethodCallHandler {

    private const val CHANNEL = "cn.edu.cumt.taskflow/notification-listener"

    private var activity: Activity? = null
    @Volatile private var channel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger, host: Activity) {
        activity = host
        NotificationSpool.attach(host.applicationContext)
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    fun detach() {
        activity = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    /** Advisory wakeup only after the encrypted spool entry has been committed. */
    fun notifySpoolAvailable() {
        mainHandler.post { channel?.invokeMethod("spoolAvailable", null) }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context: Context? = activity?.applicationContext
        if (context == null) {
            result.error("no_activity", "当前界面不可用。", null)
            return
        }
        try {
            when (call.method) {
                "getStatus" -> result.success(status(context))
                "openSettings" -> openSettings(context, result)
                "getSources" -> result.success(sources())
                "setSources" -> handleSetSources(call, result)
                "appLabels" -> handleAppLabels(context, call, result)
                "drain" -> NotificationSpool.drainAsync { payload ->
                    result.success(payload)
                }
                "ack" -> handleAck(call, result)
                "syncActive" -> handleSyncActive(result)
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            // 只回类名：异常 message 里可能带包名或系统内部信息。
            result.error("notification_error", error.javaClass.simpleName, null)
        }
    }

    // ---------------------------------------------------------------- 状态

    private fun status(context: Context): Map<String, Any?> {
        val granted = isListenerGranted(context)
        return mapOf(
            "granted" to granted,
            // 已授权但 connected=false 是正常现象：系统还没绑定服务
            // （例如刚重启完手机、或刚在设置里勾选）。界面要如实显示这一档。
            "connected" to NotificationSpool.connected,
            "lastConnectedAt" to NotificationSpool.lastConnectedAt(),
            "lastDisconnectedAt" to NotificationSpool.lastDisconnectedAt(),
            "lastError" to NotificationSpool.lastError(),
            // 上一轮被挡下的旧迁移条目数（进度证明不了记过的那些）。
            "legacyHeldBack" to NotificationSpool.legacyHeldBack(),
            // 迁移是否停住（不会自己恢复）。界面据此分档措辞。
            "legacyHalted" to NotificationSpool.legacyHalted(),
            "acceptedTotal" to NotificationSpool.acceptedTotal(),
            "droppedTotal" to NotificationSpool.droppedTotal(),
            "droppedInSession" to NotificationSpool.droppedInSession().toLong(),
            // 读不出（密钥不可用 / 密文损坏）的暂存条数。界面据此告诉用户
            // 「有通知没能保存」，而不是悄悄跳过。
            "corruptTotal" to NotificationSpool.corruptTotal(),
        )
    }

    /**
     * 查系统「通知使用权」是否包含本应用的监听服务。
     *
     * 读 `Settings.Secure.enabled_notification_listeners`，值是冒号分隔的
     * 扁平化组件名列表。只比包名：本应用只有一个监听服务，比包名足够，
     * 也避开了某些 ROM 存相对类名（`.Xxx`）导致类名比对失败的问题。
     */
    private fun isListenerGranted(context: Context): Boolean {
        val flat = try {
            Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners")
        } catch (_: Exception) {
            null
        } ?: return false
        if (flat.isEmpty()) {
            return false
        }
        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(flat)
        while (splitter.hasNext()) {
            val flattened = splitter.next()
            val component = ComponentName.unflattenFromString(flattened) ?: continue
            if (component.packageName == context.packageName) {
                return true
            }
        }
        return false
    }

    /**
     * 打开系统的「通知使用权」列表页。
     *
     * 只打开列表页，不尝试直接跳到本应用那一项：`ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS`
     * 是 API 30 才有的 action，且部分 ROM 不认。列表页在全部版本上都在。
     */
    private fun openSettings(context: Context, result: MethodChannel.Result) {
        val intent = Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            // 极少数 ROM 没有这个页面，退到应用详情页让用户自己找。
            val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.fromParts("package", context.packageName, null))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(fallback)
                result.success(true)
            } catch (_: Exception) {
                result.error("settings_unavailable", "这台设备打不开通知使用权设置。", null)
            }
        } catch (_: Exception) {
            result.error("settings_unavailable", "这台设备打不开通知使用权设置。", null)
        }
    }

    // ---------------------------------------------------------------- 来源

    private fun sources(): Map<String, Any?> = mapOf(
        "enabled" to NotificationSpool.currentSources(),
    )

    private fun handleSetSources(call: MethodCall, result: MethodChannel.Result) {
        val raw = call.argument<List<String>>("packages")
        if (raw == null) {
            result.error("bad_args", "packages is null", null)
            return
        }
        NotificationSpool.setSources(raw)
        result.success(sources())
    }

    /**
     * 查一批包名的**系统应用名**。
     *
     * 只用来在设置页显示名字，拿不到就返回 null（Dart 侧会退回自己的内置表）。
     * Android 11 起包可见性受限，所以这些包名在 Manifest 的 `<queries>` 里
     * 显式声明过——没声明过的会查不到，这是系统的设计，不是 bug。
     */
    private fun handleAppLabels(
        context: Context,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val packages = call.argument<List<String>>("packages") ?: emptyList()
        val pm = context.packageManager
        val labels = HashMap<String, String>()
        val installed = HashMap<String, Boolean>()
        for (pkg in packages) {
            var isInstalled = false
            try {
                val info = pm.getApplicationInfo(pkg, 0)
                isInstalled = true
                val label = pm.getApplicationLabel(info).toString()
                if (label.isNotBlank()) {
                    labels[pkg] = label
                }
            } catch (_: PackageManager.NameNotFoundException) {
                isInstalled = false
            } catch (_: Exception) {
                isInstalled = false
            }
            installed[pkg] = isInstalled
        }
        result.success(mapOf("labels" to labels, "installed" to installed))
    }

    /**
     * 确认删除已经处理完的暂存项。
     *
     * 只删名单里的 entryId：处理旧批次时新到达的通知有自己的 id，
     * 不在这份名单里，不会被顺手删掉。
     *
     * 回给 Dart 的是**逐项结果**（deleted / missing / invalid / failed）：
     * 一个数量区分不了"删了""本来就不在""ID 非法""删不掉"。
     */
    private fun handleAck(call: MethodCall, result: MethodChannel.Result) {
        val ids = call.argument<List<String>>("entryIds") ?: emptyList()
        NotificationSpool.ackAsync(ids) { payload ->
            result.success(payload)
        }
    }

    // ---------------------------------------------------------------- 主动同步

    /**
     * 用户点「同步当前通知」时，把通知栏里**现在**还在的通知收一遍。
     *
     * 三条约束：
     * 1. 只有用户点了才会走这里，没有定时器、没有后台循环；
     * 2. 走的是和实时通知完全相同的 [NotificationSpool.enqueue]，所以白名单、
     *    常驻过滤、去重规则一字不改；
     * 3. 服务没连上就明确报错，不假装成功。
     */
    private fun handleSyncActive(result: MethodChannel.Result) {
        val service = TaskFlowNotificationListenerService.instance
        if (service == null) {
            result.error(
                "not_connected",
                "通知监听服务还没有连接，先在系统设置里授权，或稍后再试。",
                null,
            )
            return
        }
        val active = try {
            service.activeNotifications
        } catch (_: Exception) {
            null
        }
        if (active == null) {
            result.error("sync_failed", "读不到当前通知，请稍后再试。", null)
            return
        }
        // enqueue 与 drain 都排在同一条单线程队列上，FIFO 保证 drain 读得到
        // 刚刚入队的条目。
        for (sbn in active) {
            NotificationSpool.enqueue(sbn)
        }
        NotificationSpool.drainAsync { payload ->
            result.success(payload)
        }
    }
}
