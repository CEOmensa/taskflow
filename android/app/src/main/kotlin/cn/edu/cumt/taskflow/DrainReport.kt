package cn.edu.cumt.taskflow

/**
 * 收取报告的**组装**（纯逻辑：不碰 Context、不碰 Keystore、不碰文件）。
 *
 * ## 为什么单独拎出来
 *
 * 「提前返回时把已经发生的事实抹掉」是 V2.18.5 验收里点名的第三个问题：
 * `emptyDrain` 把 `legacyHalted` 固定写成 false，`quarantineFailed` /
 * `readFailed` / `unknownFailed` 固定写成 0。于是下面这条路径上，界面拿到
 * 的是一份"什么都没发生"的报告：
 *
 * ```
 * 迁移因进度不可信停住 → 暂存里若干旧副本被挡住 → 密钥检查失败
 *   → 报告显示：没有停住、没有被挡、没有隔离
 * ```
 *
 * 这类错误只在 `Context` + `Keystore` 齐全时才走得到，JVM 单测跑不了
 * `NotificationSpool`。把组装逻辑挪到这个没有依赖的地方，就能用真实调用
 * 逐项验证"哪些事实必须原样带出去"，而不是靠读代码或匹配源码字符串。
 *
 * 这里只做一件事：**把调用方给的数字原样放进去**。它不做推断、不补默认值、
 * 不根据错误码编造计数——没有发生的事就该是 0，发生了的事不该被抹掉。
 */
object DrainReport {

    /**
     * 这一轮**没有可交给上层的内容**时（密钥不可用 / drain 抛异常）的报告。
     *
     * 每个字段都必须由调用方显式给出实际值：
     *
     * @param corrupt 本轮**已经搬进 `bad/`** 的条数（含迁移阶段隔离的）。
     *        已经隔离就是既成事实，不能因为后面失败了就报 0。
     * @param quarantineFailed 读到了、但没能移出暂存的坏条目数。
     * @param readFailed 文件读不出来的条数（原文件还在）。
     * @param unknownFailed 无法归类的异常条数（原文件还在）。
     * @param legacyHalted 旧队列**后续**迁移是否已暂停且不会自动恢复。固定 false
     *        会让界面把"已暂停"说成"下次会再试"。注意它**不表示**本轮一条都没搬：
     *        暂停前已搬好的行照样在 items 里，界面不能把它写成"本轮什么都没收到"。
     * @param legacyHeldBack 已搬进新暂存、但本轮不交给上层的旧队列条数。
     * @param quarantinePruneDeferred 隔离目录超限、但为了保住旧队列恢复证据
     *        而没有裁到上限以内。**这是取舍，不是"清理完成"**，必须如实带出。
     * @param quarantinePruneFailed 裁剪这一步**没做成**（目录列不出来 / 该删的
     *        删不掉）。与上一条分开：那个是主动取舍，这个是执行失败，不能说成
     *        "为了保证据才没清理"。
     * @param idMissing 密文里没有 `entryId` 的条数（按文件名补上，可修复）。
     * @param idMismatch 密文里的 `entryId` 与文件名不符的条数（**可能被换过**）。
     */
    fun earlyReturn(
        pending: Int,
        legacyPending: Int,
        error: String,
        corrupt: Int = 0,
        quarantineFailed: Int = 0,
        readFailed: Int = 0,
        unknownFailed: Int = 0,
        legacyError: String? = null,
        legacyHalted: Boolean = false,
        legacyHeldBack: Int = 0,
        quarantinePruneDeferred: Boolean = false,
        quarantinePruneFailed: Boolean = false,
        idMissing: Int = 0,
        idMismatch: Int = 0,
    ): Map<String, Any?> = mapOf(
        "items" to emptyList<Map<String, Any?>>(),
        "corrupt" to corrupt,
        "quarantineFailed" to quarantineFailed,
        "readFailed" to readFailed,
        "unknownFailed" to unknownFailed,
        "pending" to pending,
        "legacyPending" to legacyPending,
        "legacyError" to legacyError,
        "legacyHalted" to legacyHalted,
        "legacyHeldBack" to legacyHeldBack,
        "quarantinePruneDeferred" to quarantinePruneDeferred,
        "quarantinePruneFailed" to quarantinePruneFailed,
        "idMissing" to idMissing,
        "idMismatch" to idMismatch,
        "error" to error,
    )
}
