package cn.edu.cumt.taskflow

/**
 * 通知暂存的**纯逻辑**：容量判定、旧队列迁移身份、确认 ID 校验。
 *
 * ## 为什么单独一个文件
 *
 * 这些规则原来写在 [NotificationSpool] 里，而那个对象一碰就是 Keystore、
 * 文件系统和 Android `Context`——在 `flutter test` 里跑不了，在 JVM 单测里
 * 也跑不了（没有 Robolectric）。于是它们只能靠"看代码"保证正确，
 * 而本轮出的问题恰恰是"看代码看不出来"的那类：
 *
 * - 超限判定用的是「旧总量」而不是「旧总量 + 新密文」；
 * - 旧队列迁移用内容哈希当身份，两行一样的内容会撞成一条；
 * - 确认时把 `../` 之类的路径片段当成合法 ID。
 *
 * 这三件事都不需要 Android 就能判定对错，所以搬到这里，用 `./gradlew test`
 * 直接跑。真正做 IO 的部分仍然留在 [NotificationSpool]，并在报告里如实
 * 标注「JVM 只验证了这些纯规则，文件与 Keystore 行为仍需设备验证」。
 */
object SpoolRules {

    /** 单条通知（JSON）序列化后的上限：64 KiB。 */
    const val MAX_LINE_BYTES = 64 * 1024

    /** 暂存目录总量上限：4 MiB。 */
    const val MAX_SPOOL_BYTES = 4L * 1024L * 1024L

    /** 暂存条数上限。 */
    const val MAX_ENTRIES = 512

    /** 暂存文件名后缀。 */
    const val ENTRY_SUFFIX = ".nentry"

    /** 旧队列迁移出来的条目 ID 前缀；正常收取的 ID 没有前缀。 */
    const val LEGACY_ID_PREFIX = "mig_"

    /** 只允许字母、数字、下划线：既是文件名，也挡住路径片段。 */
    private val ENTRY_ID = Regex("[A-Za-z0-9_]+")

    /** 一次写入的容量判定。 */
    enum class Capacity { Ok, Full }

    /**
     * 这条通知还能不能写进暂存。
     *
     * [currentBytes] 是**已经存在的条目**总字节数，[addingBytes] 是**这次要写的**
     * 密文长度。旧实现只比较 `currentBytes > MAX`，于是「还差一个字节就满」
     * 的时候仍然会写进去——超限判定必须把新条目算进来。
     */
    fun capacityFor(
        entryCount: Int,
        currentBytes: Long,
        addingBytes: Long,
        maxEntries: Int = MAX_ENTRIES,
        maxBytes: Long = MAX_SPOOL_BYTES,
    ): Capacity {
        if (addingBytes < 0) {
            return Capacity.Full
        }
        if (entryCount + 1 > maxEntries) {
            return Capacity.Full
        }
        if (currentBytes + addingBytes > maxBytes) {
            return Capacity.Full
        }
        return Capacity.Ok
    }

    /** 单条序列化后是否超过上限。 */
    fun lineTooLarge(bytes: Int, maxBytes: Int = MAX_LINE_BYTES): Boolean =
        bytes > maxBytes

    /**
     * 旧队列里第 [index] 行迁移后的稳定 ID。
     *
     * ## 身份必须稳定，而且不能只有内容哈希
     *
     * 迁移中断后重跑时，同一条旧记录必须算出同一个 ID，否则每重试一次就多一条
     * 副本。同时，两条**内容完全相同**的旧通知必须是两个不同的 ID——旧实现
     * 用内容哈希当身份，这两条会被合成一条，用户少看一条消息。
     *
     * 所以身份 = 旧文件名 + 行位置 + 行内容哈希：
     *
     * - 行位置区分「同一句话出现两次」；
     * - 内容哈希区分「同一位置换了内容」（文件被重写）；
     * - **不包含文件长度**：旧队列只会在 V2.17 那版运行期间追加，升级后不会
     *   再变；把长度算进去会让「追加一行」把前面所有行的 ID 全部改掉，
     *   重试时凭空多出一整份副本。
     */
    fun legacyEntryId(legacyName: String, index: Int, lineHash: String): String {
        val identity = "$legacyName\u0001$index\u0001$lineHash"
        val position = index.toString().padStart(5, '0')
        return "$LEGACY_ID_PREFIX${fnv1a32(identity)}_$position"
    }

    /**
     * 这条暂存条目是不是旧队列迁移产生的。
     *
     * 正常收取的 ID 是「毫秒_序号」（纯数字），迁移的固定以 `mig_` 开头，
     * 两者不会撞。判断这一点是为了在**证明不了进度**时保守处理：宁可多挡
     * 一条自己的迁移副本（晚一轮收取），也不能把无关的新通知一起挡掉。
     */
    fun isLegacyEntryId(id: String): Boolean = id.startsWith(LEGACY_ID_PREFIX)

    /** 行内容的 32 位 FNV-1a 哈希（只用于身份的一部分，不是身份本身）。 */
    fun fnv1a32(text: String): String {
        var hash = 0x811C9DC5.toInt()
        // 按 UTF-16 码元取值：旧队列是我们自己写的 JSON，不跨平台比哈希。
        for (ch in text) {
            hash = hash xor ch.code
            hash *= 0x01000193
        }
        return (hash.toLong() and 0xFFFFFFFFL).toString(16).padStart(8, '0')
    }

    /**
     * 把调用方传来的确认 ID 规范化。
     *
     * @return 合法 ID；不合法返回 `null`（调用方据此报"非法 ID"，而不是
     *         悄悄当成删除成功）。
     *
     * 只接受**纯文件名**：带 `/` 或 `\` 的一律拒绝，而不是"取最后一段"。
     * 取最后一段等于把 `../pending/e123` 当成 `e123`，那会删掉另一条
     * 完全无关的记录——宁可报非法，也不猜调用方想删哪条。
     */
    fun entryIdOrNull(raw: String?): String? {
        if (raw.isNullOrBlank()) {
            return null
        }
        if (raw.contains('/') || raw.contains('\\')) {
            return null
        }
        // 兼容调用方误把带后缀的文件名传进来。
        val id = raw.removeSuffix(ENTRY_SUFFIX)
        if (id.isEmpty() || !ENTRY_ID.matches(id)) {
            return null
        }
        return id
    }

    /** 一次确认请求分出来的两批：可以删的、连名字都不合法的。 */
    class AckPlan(val ids: List<String>, val invalid: List<String>)

    /**
     * 把一次确认请求规范化：**去重 + 分拣**。
     *
     * 同一个 ID 出现两次时，第一次删掉、第二次只会得到 `missing`，回执于是
     * 变成"删了 1 条、还有 1 条本来就不在"这种自相矛盾的形状，上层对账会
     * 判成不可信。请求里本来就不该有重复，但上游一旦出错，不能让回执跟着变形。
     *
     * 非法 ID 保留**原始字符串**：调用方要能原样报出来是哪一个请求项不合法，
     * 而不是被"规范化"成别的东西——那会掩盖上游的 bug。
     */
    fun ackTargets(raw: Collection<String>): AckPlan {
        val ids = LinkedHashSet<String>()
        val invalid = LinkedHashSet<String>()
        for (item in raw) {
            val id = entryIdOrNull(item)
            if (id == null) {
                invalid.add(item)
            } else {
                ids.add(id)
            }
        }
        return AckPlan(ids.toList(), invalid.toList())
    }

    /** 迁移时对一行的处置。 */
    enum class LegacyAction { Write, Skip, Quarantine }
    /** 一条旧记录当前处在哪个状态。 */
    enum class LegacyState { Pending, Migrated, Quarantined }

    /**
     * 这一行现在处于什么状态。
     *
     * ## 为什么必须传 `recorded`（持久进度）
     *
     * 只看「目标文件还在不在」是不够的：一条记录迁移成功、被 Dart 侧写库并
     * **确认删除**之后，目标文件就没了。下一轮迁移如果只看文件，就会把这一行
     * 当成「还没搬」再搬一遍——用户看到重复消息。所以进度必须单独持久化：
     * 只要记过「已迁移」，哪怕目标文件已经确认删除，也不再搬。
     *
     * 优先级：持久进度 > 目标文件 > 隔离文件 > 待处理。
     * 文件只是**证据之一**，不是判据本身。
     */
    fun legacyStateFor(
        recorded: LegacyState?,
        pendingExists: Boolean,
        quarantinedExists: Boolean,
    ): LegacyState = when {
        recorded != null -> recorded
        pendingExists -> LegacyState.Migrated
        quarantinedExists -> LegacyState.Quarantined
        else -> LegacyState.Pending
    }

    /** 根据状态与解密结果决定动作。已迁移 / 已隔离的行一律跳过，不再碰。 */
    fun legacyAction(state: LegacyState, decoded: Boolean): LegacyAction = when (state) {
        LegacyState.Migrated, LegacyState.Quarantined -> LegacyAction.Skip
        LegacyState.Pending -> if (decoded) LegacyAction.Write else LegacyAction.Quarantine
    }

    /** 隔离目录的保留条数上限。 */
    const val MAX_QUARANTINE_ENTRIES = 50

    /** 隔离目录的保留总字节上限：2 MiB。 */
    const val MAX_QUARANTINE_BYTES = 2L * 1024L * 1024L

    /**
     * 旧队列文件（`spool.bin`）的三种状态。
     *
     * 分三态而不是两态，是因为「看不见」和「没有」的后果完全相反：
     *
     * - [Absent]：父目录列得出来、里面确实没有它。旧队列已经处理完，隔离目录
     *   里的 `.legacy` 不再被任何人依赖，可以按容量裁。
     * - [Present]：是个普通文件。迁移可能还要用它恢复，`.legacy` 是证据。
     * - [Unknown]：路径被别的东西占住、父目录列不出来、读的时候抛了异常。
     *   **这时候不能当成 Absent**：删掉证据是不可逆的，少清理一次只是占点空间。
     */
    enum class LegacyPresence { Absent, Present, Unknown }

    /**
     * 判断旧队列文件的状态，把"能不能看见目录"也作为输入。
     *
     * [exists] / [isFile] 来自 `File`；[siblings] 返回父目录的文件名列表，
     * 返回 `null` 表示**列不出来**（权限、I/O 错误、父目录本身不可读）。
     *
     * `File.exists()` 返回 `false` 时，谁也不知道是"没有"还是"看不见"——
     * 这正是 V2.18.7 里那处 `legacyFileStillPresent()` 的问题：它把两种
     * 情况都当成了"没有"，于是裁剪会不再保护仍可能被依赖的 `.legacy`。
     */
    fun legacyPresence(
        name: String,
        exists: Boolean,
        isFile: Boolean,
        siblings: () -> List<String>?,
    ): LegacyPresence {
        if (exists) {
            // 有这个东西，但不是普通文件（目录、坏链接）：说不清它是不是旧队列。
            return if (isFile) LegacyPresence.Present else LegacyPresence.Unknown
        }
        val listed = try {
            siblings()
        } catch (_: Exception) {
            null
        } ?: return LegacyPresence.Unknown
        return if (listed.contains(name)) LegacyPresence.Present else LegacyPresence.Absent
    }

    /**
     * 这个状态下要不要把隔离目录里的 `.legacy` 当证据保护起来。
     *
     * **只有确认不存在才放行裁剪**。判断不了就保护——这条规则宁可在磁盘上
     * 多留几份原文，也不能把恢复要用的东西删掉。
     */
    fun protectsLegacyEvidence(presence: LegacyPresence): Boolean =
        presence != LegacyPresence.Absent

    /**
     * 隔离目录该删掉多少个**最旧的**文件。
     *
     * 隔离目录同样会无界增长：每次读到确定损坏的条目就往里放一份，从来不清理。
     * 长期下来它会把应用的私有空间吃掉，而且这些内容早就不可恢复了。
     *
     * 所以给一个保留上限（条数 + 字节数），超出就按「最旧优先」删。
     * 传入的 [sizesOldestFirst] 必须**按修改时间从旧到新**排好；返回要删掉
     * 的前几个。留最新的而不是最旧的，是因为最近的更可能与用户正在排查的
     * 问题相关。
     *
     * 一条都不删的情形：没有超限。全部删光的情形不会发生——最后一条无论
     * 多大都会留着（否则"隔离"就等于"删除"，那是对用户的欺骗）。
     */
    fun pruneCount(
        sizesOldestFirst: List<Long>,
        maxEntries: Int = MAX_QUARANTINE_ENTRIES,
        maxBytes: Long = MAX_QUARANTINE_BYTES,
    ): Int = prunePlan(sizesOldestFirst, 0, 0, maxEntries, maxBytes).removeOldest

    /**
     * 一次裁剪的方案。
     *
     * @param removeOldest 该删掉最旧的几个
     * @param deferred 删完之后**仍然**超限：被保护的文件占住了容量。
     *        这时不能对外说"已经清理过、没问题了"，调用方要如实报出去。
     */
    class PrunePlan(val removeOldest: Int, val deferred: Boolean)

    /**
     * 带**保护名单**的裁剪（V2.18.7）。
     *
     * ## 为什么需要它
     *
     * 隔离目录里的 `.legacy` 不只是"已经不可恢复的坏内容"：旧队列还没搬完时，
     * 它同时是「这一行已经有归宿」的证据——进度损坏后要靠它按文件重建
     * （见 [LegacySpoolMigrator]）。按容量把它删掉，会让本来能自动重建的一批
     * 变成"证据不足、永久暂停"。
     *
     * 所以调用方把**不能删的那些**作为 [protectedCount] / [protectedBytes]
     * 传进来：它们照样计入总量，但不参与删除。容量与证据保护冲突时，
     * **保护优先**，并把 `deferred = true` 如实报出去——宁可隔离目录大一点，
     * 也不能把恢复所需的证据删掉。
     */
    fun prunePlan(
        sizesOldestFirst: List<Long>,
        protectedCount: Int = 0,
        protectedBytes: Long = 0,
        maxEntries: Int = MAX_QUARANTINE_ENTRIES,
        maxBytes: Long = MAX_QUARANTINE_BYTES,
    ): PrunePlan {
        var count = sizesOldestFirst.size + protectedCount
        var bytes = sizesOldestFirst.sum() + protectedBytes
        var removed = 0
        while (
            removed < sizesOldestFirst.size &&
            count > 1 &&
            (count > maxEntries || bytes > maxBytes)
        ) {
            bytes -= sizesOldestFirst[removed]
            count -= 1
            removed += 1
        }
        return PrunePlan(removed, count > maxEntries || bytes > maxBytes)
    }

    /** 读暂存 / 解密的失败分类。**决定保留还是隔离**，所以必须分得开。 */
    enum class FailureKind {
        /** 密钥暂时取不到（Keystore 锁着、条目暂时不可用）。内容可能完好。 */
        KeyUnavailable,

        /** 密文认证失败或格式确定不对。内容不可恢复，可以隔离。 */
        AuthFailed,

        /** 文件读不出来（I/O）。数据可能还在，保留重试。 */
        IoError,

        /** 说不清是什么。**不当作损坏**，保留并上报。 */
        Unknown,
    }

    /**
     * 把解密/读取时抛出的异常归类。
     *
     * ## 为什么不能一律当损坏
     *
     * 旧实现把 `Cipher` 之后的任何异常都当成「密文坏了」，于是用户刚重启、
     * Keystore 还没就绪时的 `KeyStoreException`、甚至临时性的 I/O 异常，
     * 都会把好好的暂存内容搬进隔离目录——内容从此不再参与收取。
     *
     * 判据是异常类型，不是消息文本：
     *
     * - 认证失败类（`AEADBadTagException` 等）：GCM 校验不过，密文确实坏了；
     * - 密钥类（`KeyStoreException` / `UnrecoverableKeyException` /
     *   `InvalidKeyException`）：这把钥匙现在用不了，不代表内容坏了；
     * - I/O 与安全异常：读不到，不代表没有；
     * - 其他：未知，保留并让调用方上报，绝不确认删除。
     */
    fun classifyFailure(error: Throwable?): FailureKind {
        if (error == null) {
            return FailureKind.Unknown
        }
        // 按类型名判断而不是 import：android.security.keystore 的异常在 JVM
        // 单测里不存在，但它们都继承自下面这些 java.* 类型。
        var type: Class<*>? = error.javaClass
        while (type != null) {
            when (type.name) {
                "javax.crypto.AEADBadTagException",
                "javax.crypto.BadPaddingException",
                "javax.crypto.IllegalBlockSizeException",
                -> return FailureKind.AuthFailed

                "java.security.KeyStoreException",
                "java.security.UnrecoverableKeyException",
                "java.security.InvalidKeyException",
                "java.security.InvalidAlgorithmParameterException",
                "java.security.ProviderException",
                "java.security.NoSuchAlgorithmException",
                -> return FailureKind.KeyUnavailable

                "java.io.IOException",
                "java.io.FileNotFoundException",
                "java.lang.SecurityException",
                -> return FailureKind.IoError
            }
            type = type.superclass
        }
        if (error is IllegalStateException) {
            // `getExistingKey` 在密钥不存在时抛这个；内容是好的，只是钥匙没了。
            return FailureKind.KeyUnavailable
        }
        return FailureKind.Unknown
    }

    /**
     * 记录的状态是否表示「这一行已经有归宿」。
     *
     * 只有**每一行**都有归宿，旧文件才可以删——这是「不丢内容」的最后一道闸。
     */
    fun legacySettled(state: LegacyState?): Boolean =
        state == LegacyState.Migrated || state == LegacyState.Quarantined
}
