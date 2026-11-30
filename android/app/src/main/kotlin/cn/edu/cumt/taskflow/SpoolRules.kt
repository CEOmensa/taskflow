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
        return "mig_${fnv1a32(identity)}_$position"
    }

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

    /** 迁移时对一行的处置。 */
    enum class LegacyAction { Write, AlreadyMigrated, Quarantine }

    /**
     * 决定这一行要怎么处理。
     *
     * 顺序是有意的：**先看目标是否已经存在**。上一轮已经写成功的行，
     * 这一轮哪怕解不开也不能再隔离一次，否则重试会把好好的条目搬进坏项目录。
     */
    fun legacyAction(
        targetExists: Boolean,
        decoded: Boolean,
    ): LegacyAction = when {
        targetExists -> LegacyAction.AlreadyMigrated
        !decoded -> LegacyAction.Quarantine
        else -> LegacyAction.Write
    }
}
