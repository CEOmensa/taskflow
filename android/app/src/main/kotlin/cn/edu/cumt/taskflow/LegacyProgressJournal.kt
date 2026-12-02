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
 * ## 只有「完整性被证明」的记录才能当证据（V2.18.6 收紧）
 *
 * V2.18.5 及以前把 `Truncated`（尾部缺失 / 条数不符 / 校验和不符）与 v1
 * `Unverified` 里**能解析出来的 ID** 当成「这一行记过进度」的证据，理由是
 * 「追加写 + 整份重写，读得出来就是写过」。这条推理只对「文件末尾被截掉」
 * 成立，对「字节被改过」不成立：
 *
 * - 校验和不符意味着记录区**内容**与写出时不一致，ID 完全可能已经被换成
 *   另一条同样合法的 `mig_` ID。此时「解析得出的 ID 集合」描述的不是当初
 *   写下的那份进度，拿它放行等于用一个错误的事实去删数据。
 * - 条数不符同理：尾部说 3 条、只读出 2 条，说明不了少的是一条还是两条，
 *   也说明不了剩下的两条是不是原来那两条。
 *
 * 所以现在只认一种证据：[Snapshot.trusted] == true，也就是**尾部存在、
 * 条数一致、校验和一致**。其余一切（v1、尾部缺失、条数不符、校验和不符、
 * 空文件、认不出、读不出）都不放行，调用方保守挡住暂存里的旧迁移副本。
 *
 * ## 故障模型（说清楚它在防什么、不防什么）
 *
 * 尾部校验用的是 32 位 FNV-1a，**不是密码学摘要**。它能发现的是：
 * 进程被杀 / 掉电造成的截断、写了一半的文件、单字节或少量字节的意外翻转、
 * 以及「改了一处却没重算校验和」的手工编辑。它**不能**证明文件没被恶意
 * 篡改，也不能排除碰撞（攻击者可以构造内容不同而校验和相同的记录区）。
 * 本项目的威胁模型是「本机应用私有目录里的意外损坏与中断」，不是「攻破
 * 应用沙箱的对手」；后者一旦成立，暂存密文与数据库本身也已经在威胁范围内，
 * 不是这一层能兜住的。
 *
 * ## 与「首次迁移」的区分
 *
 * 进度文件不存在有两种含义：**还没开始搬**，或者**曾经有、后来丢了**。
 * 只靠这个文件分不出来，所以另写一个不随进度重写的标记文件
 * `legacy_progress.seen`：第一次写入进度**之前**创建（见 [write]），整批迁移
 * 彻底完成（旧文件已删）时与进度一起删除。于是：
 *
 * | 进度 | 标记 | 结论 |
 * |---|---|---|
 * | 在 | 任意 | 按进度本身的完整性判断 |
 * | 不在 | 在 | **进度曾存在后丢失，或两步之间被中断** → 停止迁移 |
 * | 不在 | 不在 | 首次迁移（是否真有旧内容还要看 `spool.bin` 在不在） |
 *
 * 标记是**先**写的，而且写不进去会让整次写入失败。这样「进度写过、标记没写」
 * 这条会让系统失去区分能力的路径就不存在了。代价是两步之间被中断时，
 * 下一次会保守停下（标记在、进度不在）——误停可以人工核对，误搬会制造重复。
 *
 * 标记文件解决不了的那一种：进度与标记**同时**丢失、且暂存与隔离目录里
 * 一条旧迁移产物都不剩。此时从文件层面与全新升级完全一样，无法区分。
 * 这一点在交付文档里如实列出，没有当成已解决。
 *
 * 这个类**不依赖 Android**：真实的文件读写可以在 JVM 单测里直接跑。
 */
class LegacyProgressJournal(
    private val file: File,
    markerFile: File? = null,
) {

    /**
     * 「迁移写过进度」的标记文件。
     *
     * 故意放在进度文件**之外**：进度被截断 / 清空 / 换掉时它还在，才能
     * 把「曾经开始过」这条事实留下来。
     */
    private val marker: File = markerFile
        ?: File(file.absoluteFile.parentFile ?: File("."), MARKER_FILE_NAME)

    /** 一条旧记录已经走到的状态。 */
    enum class State(val token: String) {
        /** 已经写进新暂存（是否已被确认删除不影响这个结论）。 */
        Migrated("migrated"),

        /** 内容确定读不出，已经原样隔离到 bad/。 */
        Quarantined("quarantined"),
    }

    /** 一条进度记录。 */
    data class Record(val state: State, val at: Long)

    /**
     * v2 文件被判为「不完整」的具体原因。
     *
     * 三种都不放行（见类注释），分开只是为了测试与排查能指名道姓：
     * 「少了尾部」「尾部条数对不上」「记录内容和校验和对不上」是三件
     * 不同的事，报告里混成一句「截断」会让人以为只有末尾被动过。
     */
    enum class Damage(val code: String) {
        /** 有记录区但没有尾部：文件在尾部之前就结束了。 */
        FooterMissing("footer_missing"),

        /** 尾部条数与实际记录条数不一致。 */
        CountMismatch("count_mismatch"),

        /** 记录区校验和与尾部记的不一致：内容被改过 / 坏过。 */
        ChecksumMismatch("checksum_mismatch"),
    }

    /** 读取结果。调用方**必须**按类型分别处理，不能一律当成"有进度"。 */
    sealed class Snapshot {
        /** 读到的记录（[Unreadable] 为空）。只用于如实统计，**不是证据**。 */
        abstract val entries: Map<String, Record>

        /**
         * 这份进度能不能当「这一行搬过了」的证据。
         *
         * **只有 [Ok] 为 true**。其余一律 false：格式能解析不等于内容完整、
         * 更不等于没有被改过。
         */
        abstract val trusted: Boolean

        /** 完整且可信（尾部存在、条数一致、校验和一致）。 */
        class Ok(override val entries: Map<String, Record>) : Snapshot() {
            override val trusted: Boolean get() = true
        }

        /**
         * V2.18.2 的 v1 格式：记录能读，但**结构上没有任何完整性证据**。
         *
         * 调用方必须把它当成「不可信」处理：停下、保留旧队列、如实上报，
         * 并且不能拿里面的 ID 放行暂存副本。
         */
        class Unverified(override val entries: Map<String, Record>) : Snapshot() {
            override val trusted: Boolean get() = false
        }

        /**
         * v2 文件但完整性对不上：尾部缺失 / 条数不符 / 校验和不符。
         *
         * [entries] 里是**解析得出来**的那部分，只用于如实统计（比如算出
         * 旧文件还有几行），**绝不能**当作「这几行搬过了」。
         */
        class Truncated(
            override val entries: Map<String, Record>,
            val reason: Damage,
        ) : Snapshot() {
            override val trusted: Boolean get() = false
        }

        /** 文件存在但连"这是什么文件"都说不清。 */
        object Unreadable : Snapshot() {
            override val entries: Map<String, Record>
                get() = emptyMap()

            override val trusted: Boolean get() = false
        }
    }

    /** 进度文件这个路径上有没有东西（含「被目录占住」这种异常形态）。 */
    fun isPresent(): Boolean = file.exists()

    /**
     * 迁移是否**写过**进度。
     *
     * 见类注释里的表格：进度文件不在、这个标记在，就说明进度丢过，
     * 不能当成「首次迁移」继续搬。
     */
    fun migrationStarted(): Boolean = marker.isFile

    /**
     * 读全部进度。
     *
     * 文件不存在 = 还没开始迁移，返回 [Snapshot.Ok] 空表（不是错误）。
     * 其余情况按类注释里的表格分类，**绝不把无法证明完整性的文件当成完整**。
     */
    fun load(): Snapshot {
        if (!file.exists()) {
            return Snapshot.Ok(emptyMap())
        }
        // 路径被目录 / 别的什么东西占住：连"这是不是一个文件"都说不清。
        if (!file.isFile) {
            return Snapshot.Unreadable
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

    /** v1：只有头 + 记录，没有尾部，因此没有任何完整性证据。 */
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

    /** v2：头 + 记录 + 尾部；尾部缺失、条数不符、校验和不符都判为不完整。 */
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

        val tail = footer
            ?: return Snapshot.Truncated(entries, Damage.FooterMissing)
        if (tail.first != entries.size) {
            return Snapshot.Truncated(entries, Damage.CountMismatch)
        }
        if (tail.second != SpoolRules.fnv1a32(body.toString())) {
            // **这一条最危险**：记录区被改过（或坏过），读出来的 ID 可能已经
            // 不是当初写的那个。绝不能拿它放行暂存副本。
            return Snapshot.Truncated(entries, Damage.ChecksumMismatch)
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
     * 「少了哪几行 / 哪几个 ID 被动过」彻底抹掉：重写之后校验和又是"对"的，
     * 一份被改过的进度就被洗成了"完整"。[Snapshot.Unverified] /
     * [Snapshot.Truncated] / [Snapshot.Unreadable] 一律拒绝，让调用方停下来
     * 而不是原地掩盖。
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

    /**
     * 旧文件已经删掉、所有行都有归宿：进度与「开始过」标记一起清掉。
     *
     * 只在**确认整批完成**或**确认旧文件不存在**时调用。不要在进度损坏时
     * 拿它当"修复"：那会把「曾经搬到哪」永久抹掉，见 [LegacySpoolMigrator]
     * 关于恢复边界的说明。
     */
    fun forget(): Boolean {
        val journalGone = deleteQuietly(file)
        val markerGone = deleteQuietly(marker)
        return journalGone && markerGone
    }

    /**
     * 用给定记录**整份重写**进度（不读旧文件）。
     *
     * 只给「文件证据已经能证明每一行去向」的重建路径用（见
     * [LegacySpoolMigrator] 的恢复边界）：那种情况下旧记录既然不可信、也
     * 就不再是证据，[mark] 会一直拒绝写入，只能整份换掉。
     *
     * **除此之外不要调用**：在一份"少了哪几行已经说不清"的进度上重写，
     * 等于把线索一起抹掉，之后谁都查不出来。
     */
    fun rewrite(entries: Map<String, Record>): Boolean = write(entries)

    private fun deleteQuietly(target: File): Boolean = try {
        !target.exists() || target.delete()
    } catch (_: Exception) {
        false
    }

    /**
     * 写一份新的进度（整份重写）。
     *
     * ## 顺序：标记在前，进度在后（V2.18.7 改了）
     *
     * 「开始过」标记记的是一条事实：这一批迁移动过进度。它唯一的用途是
     * 在进度文件消失之后，把「曾经有、后来丢了」与「从没开始」分开。
     *
     * 旧实现反过来——先进度、后标记，而且标记写失败**静默忽略**、仍然返回
     * 成功。于是「进度成功落盘、标记从未落盘」这条路径上，调用方以为一切可靠，
     * 实际上已经失去区分能力：等进度哪天丢了，系统会按首次迁移处理，把已经
     * 入库并确认删除的行再搬一遍。
     *
     * 现在标记先落盘，并且**写不进去就整份失败**。代价是首次写入时若在两步
     * 之间被杀，会留下「标记在、进度不在」，下一次保守停下（见 [LegacySpoolMigrator]
     * 的恢复边界）——这是刻意选的：误停可以人工核对，误搬会制造重复消息。
     */
    private fun write(entries: Map<String, Record>): Boolean {
        val parent = file.parentFile ?: return false
        if (!parent.isDirectory && !parent.mkdirs()) {
            return false
        }

        // 标记先落。失败就直接放弃，**不要**退回到「先写进度、回头再说」。
        val hadJournal = file.isFile
        val markerState = noteStarted()
        if (markerState == MarkerState.Failed) {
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
            if (!renameOver(temp, file)) {
                dropMarkerIfCreated(markerState, hadJournal)
                false
            } else {
                true
            }
        } catch (_: Exception) {
            temp.delete()
            dropMarkerIfCreated(markerState, hadJournal)
            false
        }
    }

    /** 标记这次写没写、有没有、写失败。 */
    private enum class MarkerState { Present, Created, Failed }

    /**
     * 落下「迁移写过进度」的标记；返回它现在的状态。
     *
     * 写不进去**不能**当成没事：调用方要靠它区分「进度丢过」与「首次迁移」。
     * 所以这里如实返回 [MarkerState.Failed]，由 [write] 把整次写入判为失败。
     */
    private fun noteStarted(): MarkerState {
        if (marker.isFile) {
            return MarkerState.Present
        }
        val parent = marker.absoluteFile.parentFile ?: return MarkerState.Failed
        val temp = File(parent, "${marker.name}.tmp")
        return try {
            if (!parent.isDirectory && !parent.mkdirs()) {
                return MarkerState.Failed
            }
            // 先写临时文件再改名：中途被杀不会留下半份标记。
            // 内容不参与判断（只看文件在不在），但仍写一个版本串便于排查。
            FileOutputStream(temp).use { stream ->
                stream.write(MARKER_VERSION.toByteArray(Charsets.UTF_8))
                stream.flush()
                stream.fd.sync()
            }
            if (renameOver(temp, marker)) {
                MarkerState.Created
            } else {
                temp.delete()
                MarkerState.Failed
            }
        } catch (_: Exception) {
            try {
                temp.delete()
            } catch (_: Exception) {
                // 删不掉临时文件不影响结论。
            }
            MarkerState.Failed
        }
    }

    /**
     * 进度没写成时，把这次刚建出来的标记撤掉。
     *
     * 只撤**本次新建**、且**原本没有进度文件**的那一个：否则等于把一条真实的
     * 「曾经开始过」擦掉，那比多一个标记危险得多。
     */
    private fun dropMarkerIfCreated(state: MarkerState, hadJournal: Boolean) {
        if (state != MarkerState.Created || hadJournal || file.exists()) {
            return
        }
        try {
            marker.delete()
        } catch (_: Exception) {
            // 撤不掉就留着：多一条「开始过」最多让下次保守停下。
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

        /**
         * 「迁移写过进度」标记的文件名。
         *
         * 与进度文件**分开存放**是刻意的：进度被截断、被清空、被换成别的
         * 东西时，这个文件仍然在，才能把「曾经开始过」这条事实留下来。
         */
        const val MARKER_FILE_NAME = "legacy_progress.seen"

        private const val MARKER_VERSION = "taskflow legacy spool progress started v1"

        const val HEADER_V2 = "# taskflow legacy spool progress v2"

        /** V2.18.2 写出的格式：没有尾部校验。 */
        const val HEADER_V1 = "# taskflow legacy spool progress v1"

        /** 尾部行前缀：`# end\t<条数>\t<校验和>`。 */
        const val FOOTER_PREFIX = "# end"
    }
}
