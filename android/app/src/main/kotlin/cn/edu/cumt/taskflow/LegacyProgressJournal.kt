package cn.edu.cumt.taskflow

import java.io.File
import java.io.FileOutputStream

/**
 * 旧队列迁移进度的持久记录。
 *
 * ## 为什么需要它
 *
 * 判断「这一行搬没搬过」不能只看新暂存里的目标文件**还在不在**：
 * 一条记录迁移成功、被 Dart 侧写库并确认删除之后，目标文件就没了。
 * 下一轮再迁移时，只看文件会把它当成「还没搬」重新搬一遍，用户看到重复消息。
 *
 * 所以进度单独记在一个文件里。
 *
 * ## 格式（v2）
 *
 * 纯文本 TSV，**头部 + 记录 + 尾部校验**三段：
 *
 * ```
 * # taskflow legacy spool progress v2
 * mig_1a2b3c4d_00003	migrated	1764490000000
 * # end	1	3fa2c1d9
 * ```
 *
 * - 不含正文、包名、联系人——这里只记「哪一行处理过了」；
 * - 每次改动**整份重写**（最多几百行），先写同目录临时文件、`fsync`、再改名，
 *   进程在写入途中被杀不会留下半行；
 * - 文件尾记下**记录条数**与**记录区的 FNV-1a 校验和**。
 *
 * ## 为什么必须有尾部（V2.18.3 补）
 *
 * V2.18.2 的进度文件没有尾部，于是「文件被截断」与「文件本来就是这么长」
 * 在读取时完全一样。危险的不是解析失败，而是**截断点正好落在一条完整记录
 * 的末尾**：读出来是一份语法完全合法、只是少了几行的进度，调用方会认为
 * 那几行从没搬过，于是再搬一遍——而这些行可能已经被确认删除，用户看到重复。
 *
 * 有了尾部就能证明完整性：
 *
 * | 读到的内容 | 结论 | 调用方该做什么 |
 * |---|---|---|
 * | 文件不存在 | 还没开始 | 正常迁移 |
 * | v2 头 + 记录 + 尾部对得上 | 完整，可信 | 正常迁移 |
 * | v2 头 + 记录，尾部缺失/对不上 | **被截断**，不可信 | 停止迁移，保留旧队列 |
 * | v1 头（V2.18.2 写的，无尾部） | 结构上无法证明完整 | 停止迁移，保留旧队列 |
 * | 空文件 / 只有头 / 头不认识 / 行解析不了 | 不可读 | 停止迁移，保留旧队列 |
 *
 * 注意「空文件」不能当成「空进度」：一份真正空着的进度根本不会被写出来
 * （[mark] 至少会写一条记录），空文件只能说明文件被动过。
 *
 * ## v1 的安全兼容
 *
 * V2.18.2 写出的 v1 文件没有尾部，**结构上就无法证明完整**：[Snapshot.Unverified]
 * 会把读到的记录交出来，但「有没有少几行」无从判断。既然证明不了，就不能当成
 * 有效进度继续搬——那正是「截断点落在记录边界」时重复搬运的来源。
 *
 * 所以 v1 文件一律**停止迁移、保留旧队列**，界面如实提示"进度无法验证"。
 * 代价是那次未搬完的旧队列不会再自动搬（内容仍原样留在 `spool.bin` 里，
 * 没有删除、没有覆盖、也没有被当成已处理）。
 *
 * 影响范围是可控的：v1 只由 V2.18.2 那个**内部测试包**写出过，从未对外发布；
 * 从 V2.18.1 及更早版本升级上来的设备根本没有进度文件（文件不存在 =
 * 还没开始迁移 = 正常搬迁）。真正上过架的版本不会遇到这条路径。
 *
 * 换句话说：宁可让一份**无法证明**的进度停下并报告，也不把可能少了几行的
 * 进度当成完整的来用。
 *
 * 这个类**不依赖 Android**：真实的文件读写可以在 JVM 单测里直接跑。
 */
class LegacyProgressJournal(private val file: File) {

    /** 一条旧记录已经走到的状态。 */
    enum class State(val token: String) {
        /** 已经写进新暂存（是否已被确认删除不影响这个结论）。 */
        Migrated("migrated"),

        /** 内容确定读不出，已经原样隔离到 bad/。 */
        Quarantined("quarantined"),
    }

    /** 一条进度记录。 */
    data class Record(val state: State, val at: Long)

    /** 读取结果。调用方**必须**按类型分别处理，不能一律当成"有进度"。 */
    sealed class Snapshot {
        /** 读到的记录（[Unreadable] 为空）。 */
        abstract val entries: Map<String, Record>

        /** 完整且可信。 */
        class Ok(override val entries: Map<String, Record>) : Snapshot()

        /**
         * V2.18.2 的 v1 格式：记录可信，但**无法证明没有少行**。
         *
         * 调用方必须把它当成「不可信」处理：停下、保留旧队列、如实上报。
         */
        class Unverified(override val entries: Map<String, Record>) : Snapshot()

        /**
         * v2 文件但在尾部之前就结束了，或尾部与记录对不上：**确定被截断**。
         *
         * 记录本身可能是真的，但少的那几行无从得知，所以一律按不可信处理。
         */
        class Truncated(override val entries: Map<String, Record>) : Snapshot()

        /** 文件存在但连"这是什么文件"都说不清。 */
        object Unreadable : Snapshot() {
            override val entries: Map<String, Record>
                get() = emptyMap()
        }
    }

    fun isPresent(): Boolean = file.isFile

    /**
     * 读全部进度。
     *
     * 文件不存在 = 还没开始迁移，返回 [Snapshot.Ok] 空表（不是错误）。
     * 其余情况按类注释里的表格分类，**绝不把无法证明完整的文件当成完整**。
     */
    fun load(): Snapshot {
        if (!file.isFile) {
            return Snapshot.Ok(emptyMap())
        }
        val text = try {
            file.readText(Charsets.UTF_8)
        } catch (_: Exception) {
            return Snapshot.Unreadable
        }
        val lines = text.split('\n').map { it.trimEnd('\r') }
        // 文件头必须是**第一个非空行**：前面不能有别的记录，否则说不清这份
        // 文件是谁写的、从哪开始算。
        val headerIndex = lines.indexOfFirst { it.isNotBlank() }
        if (headerIndex < 0) {
            // 空文件 / 全是空行：一份真实的进度至少有一条记录 + 尾部，
            // 空文件只能说明它被动过。
            return Snapshot.Unreadable
        }
        return when (val header = lines[headerIndex].trim()) {
            HEADER_V2 -> parseV2(lines, headerIndex)
            HEADER_V1 -> parseV1(lines, headerIndex)
            else -> Snapshot.Unreadable
        }
    }

    /** v1：只有头 + 记录，没有尾部，因此只能算"记录可信、完整性未知"。 */
    private fun parseV1(lines: List<String>, headerIndex: Int): Snapshot {
        val entries = LinkedHashMap<String, Record>()
        for (index in headerIndex + 1 until lines.size) {
            val line = lines[index]
            if (line.isBlank()) {
                continue
            }
            val record = parseRecord(line) ?: return Snapshot.Unreadable
            entries[record.first] = record.second
        }
        return Snapshot.Unverified(entries)
    }

    /** v2：头 + 记录 + 尾部；尾部缺失或对不上就是截断。 */
    private fun parseV2(lines: List<String>, headerIndex: Int): Snapshot {
        val entries = LinkedHashMap<String, Record>()
        val body = StringBuilder()
        var footer: Pair<Int, String>? = null

        for (index in headerIndex + 1 until lines.size) {
            val line = lines[index]
            if (line.isBlank()) {
                continue
            }
            if (line.startsWith(FOOTER_PREFIX)) {
                val parts = line.split('\t')
                if (parts.size != 3) {
                    return Snapshot.Unreadable
                }
                val count = parts[1].toIntOrNull() ?: return Snapshot.Unreadable
                footer = count to parts[2]
                // 尾部之后不允许还有内容：那说明这份文件被拼接过。
                if (lines.drop(index + 1).any { it.isNotBlank() }) {
                    return Snapshot.Unreadable
                }
                break
            }
            val record = parseRecord(line) ?: return Snapshot.Unreadable
            entries[record.first] = record.second
            body.append(line).append('\n')
        }

        val tail = footer ?: return Snapshot.Truncated(entries)
        if (tail.first != entries.size) {
            return Snapshot.Truncated(entries)
        }
        if (tail.second != SpoolRules.fnv1a32(body.toString())) {
            return Snapshot.Truncated(entries)
        }
        return Snapshot.Ok(entries)
    }

    /** 一条记录行；格式不对返回 null。 */
    private fun parseRecord(line: String): Pair<String, Record>? {
        val parts = line.split('\t')
        if (parts.size != 3) {
            return null
        }
        val id = SpoolRules.entryIdOrNull(parts[0]) ?: return null
        val state = State.entries.firstOrNull { it.token == parts[1] } ?: return null
        val at = parts[2].toLongOrNull() ?: return null
        return id to Record(state, at)
    }

    /**
     * 记下一条进度。返回是否**真的落盘**。
     *
     * 返回 false 时调用方必须保留旧文件并停止本轮迁移：进度没记下来还继续搬，
     * 下次重试就可能重复搬运。
     *
     * **只有 [Snapshot.Ok] 能写**。在无法证明完整的文件上再写一笔，等于把
     * 「少了哪几行」彻底抹掉；[Snapshot.Unverified] / [Snapshot.Truncated] /
     * [Snapshot.Unreadable] 一律拒绝，让调用方停下来而不是原地掩盖。
     */
    fun mark(entryId: String, state: State, at: Long = System.currentTimeMillis()): Boolean {
        // 只接受合法文件名：写进去一个带路径的"ID"，下次 load 会整份不可读。
        if (SpoolRules.entryIdOrNull(entryId) == null) {
            return false
        }
        val entries = when (val snapshot = load()) {
            is Snapshot.Ok -> LinkedHashMap(snapshot.entries)
            is Snapshot.Unverified -> return false
            is Snapshot.Truncated -> return false
            Snapshot.Unreadable -> return false
        }
        entries[entryId] = Record(state, at)
        return write(entries)
    }

    /** 旧文件已经删掉、所有行都有归宿：进度可以一起清掉。 */
    fun forget(): Boolean {
        return try {
            !file.exists() || file.delete()
        } catch (_: Exception) {
            false
        }
    }

    private fun write(entries: Map<String, Record>): Boolean {
        val parent = file.parentFile ?: return false
        if (!parent.isDirectory && !parent.mkdirs()) {
            return false
        }
        val temp = File(parent, "${file.name}.tmp")

        // 记录区单独拼一份：尾部的校验和只覆盖它，不含头部与尾部本身。
        val records = StringBuilder()
        for ((id, record) in entries) {
            records.append(id).append('\t')
                .append(record.state.token).append('\t')
                .append(record.at).append('\n')
        }
        val body = StringBuilder()
        body.append(HEADER_V2).append('\n')
        body.append(records)
        body.append(FOOTER_PREFIX).append('\t')
            .append(entries.size).append('\t')
            .append(SpoolRules.fnv1a32(records.toString())).append('\n')

        return try {
            FileOutputStream(temp).use { stream ->
                stream.write(body.toString().toByteArray(Charsets.UTF_8))
                stream.flush()
                // 尽量让「进度落盘」先于「旧文件删除」，掉电时不至于回退。
                stream.fd.sync()
            }
            renameOver(temp, file)
        } catch (_: Exception) {
            temp.delete()
            false
        }
    }

    /**
     * 用 [source] 覆盖 [target]。
     *
     * Android（Linux）上 `renameTo` 直接覆盖；JVM 单测跑在 Windows 上时
     * 目标存在会让重命名失败，所以先删再试一次。
     */
    private fun renameOver(source: File, target: File): Boolean {
        if (source.renameTo(target)) {
            return true
        }
        if (target.isFile && target.delete() && source.renameTo(target)) {
            return true
        }
        return false
    }

    companion object {
        /** 进度文件名（放在 spool 根目录，和 `spool.bin` 同级）。 */
        const val FILE_NAME = "legacy_progress.tsv"

        const val HEADER_V2 = "# taskflow legacy spool progress v2"

        /** V2.18.2 写出的格式：没有尾部校验。 */
        const val HEADER_V1 = "# taskflow legacy spool progress v1"

        /** 尾部行前缀：`# end\t<条数>\t<校验和>`。 */
        const val FOOTER_PREFIX = "# end"
    }
}
