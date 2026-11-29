package cn.edu.cumt.taskflow

import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Android 系统通知监听（项目五）。
 *
 * ## 它只是系统的一个回调壳子
 *
 * 这个类刻意做得很薄：所有取舍（白名单、常驻通知过滤、字段提取、加密落盘）
 * 都在 [NotificationSpool] 里，这里只负责把系统回调转过去。
 *
 * 原因有两个：
 *
 * 1. `NotificationListenerService` 的生命周期完全由系统控制——它可能在
 *    应用从未启动时被创建，也可能在任何时刻被解绑。把业务逻辑写在这里，
 *    就等于让业务逻辑跟着一个随时消失的对象走；
 * 2. 系统会**在应用进程内**跑这个服务（同进程），所以进程级状态
 *    （[NotificationSpool] 的 object）是可靠的共享点。
 *
 * ## 权限是怎么来的
 *
 * 这个服务不带任何运行时权限请求。用户在系统「通知使用权」里勾选本应用后，
 * 系统才会绑定它。`android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"`
 * 写在 Manifest 里，意思是「只有系统能以这个身份绑定我」——
 * 不是应用去申请什么，而是**拒绝除系统外的任何调用方**。
 *
 * ## 不做什么
 *
 * - 不读应用内部的聊天数据库（服务拿不到，也没有解密的理由）；
 * - 不做无障碍点击、不抓屏、不 OCR；
 * - 不联网（安装包里没有 INTERNET 权限）；
 * - 不在日志里打印通知正文、群名、发送人。
 */
class TaskFlowNotificationListenerService : NotificationListenerService() {

    override fun onCreate() {
        super.onCreate()
        instance = this
        NotificationSpool.attach(applicationContext)
    }

    override fun onDestroy() {
        // 清掉静态引用：这个服务随时可能被系统销毁重建，
        // 留着一个已死的实例给 Bridge 用只会拿到异常。
        if (instance === this) {
            instance = null
        }
        super.onDestroy()
    }

    /** 系统绑定成功：从现在起 [onNotificationPosted] 才会有回调。 */
    override fun onListenerConnected() {
        super.onListenerConnected()
        try {
            NotificationSpool.onConnected()
        } catch (error: Exception) {
            // 连上之后写状态失败不影响收取，不抛、不打印内容。
            Log.w(TAG, "onListenerConnected state write failed: ${error.javaClass.simpleName}")
        }
    }

    /**
     * 系统解绑 / 权限被撤销。
     *
     * **不删任何已保存的消息**：解绑只意味着「以后收不到新通知」，
     * 已经收进来的东西是用户的资料，不因为它现在的权限状态而消失。
     */
    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        try {
            NotificationSpool.onDisconnected()
        } catch (error: Exception) {
            Log.w(TAG, "onListenerDisconnected state write failed: ${error.javaClass.simpleName}")
        }
    }

    /**
     * 收到一条通知。**主线程回调，必须立刻返回**。
     *
     * 真正的字段提取与加密在 [NotificationSpool] 的单线程队列里做，
     * 这里只有几次字段读和一次入队。
     */
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        super.onNotificationPosted(sbn)
        try {
            NotificationSpool.enqueue(sbn)
        } catch (error: Exception) {
            // 连异常类名都只记一次类型，不记包名与正文。
            Log.w(TAG, "enqueue failed: ${error.javaClass.simpleName}")
        }
    }

    /**
     * 通知被移除（用户划掉、应用撤回、通知超时）。
     *
     * **刻意什么都不做**：
     *
     * - 不删已保存的消息——用户划掉通知栏，不代表他要删掉 TaskFlow 里的记录；
     * - 不标记「已消失」——通知的消失与消息的处理状态是两件事，
     *   混在一起会让「已处理」列表里凭空出现用户没做过的动作。
     *
     * 留着这个覆盖是为了让读代码的人看到：这件事我们**想过**，选择了不做。
     */
    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        super.onNotificationRemoved(sbn)
    }

    companion object {
        private const val TAG = "TaskFlowNotif"

        /**
         * 当前活着的服务实例；系统没绑定时为 null。
         *
         * 只给「同步当前通知」用：`getActiveNotifications()` 是实例方法，
         * 而调用方（Bridge）不持有服务实例。**不允许**拿它做后台轮询——
         * 用户没有点「同步」时，这个引用只会在那里躺着。
         */
        @Volatile
        var instance: TaskFlowNotificationListenerService? = null
            private set
    }
}
