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
 * 所以进度单独记在一个文件里，只有「确认隔离失败 / 进度写不进去 / 旧文件读不出」
 * 这类**说不清**的情况才保留旧文件让它重试。
 *
 * ## 格式与写入
 *
 * 纯文本 TSV，一行一条：
 *
 * ```
 * # taskflow legacy spool progress v1
 * mig_1a2b3c4d_00003	migrated	1764490000000
 * ```
 *
 * - 不带正文、不带包名、不带联系人——这里只记「哪一行处理过了」；
 * - 每次改动**整份重写**（最多几百行），先写同目录临时文件再改名，
 *   进程在写入途中被杀不会留下半行；
 * - 解析时任何一行不认识 → 整份视为不可读（[Snapshot.Unreadable]）。
 *   宁可停下来报错，也不猜「这一行大概是迁移过了」。
 *
 * 这个类**不依赖 Android**：真实的文件读写可以在 JVM 单测里直接跑。
 * 需要 Keystore 的那部分迁移编排仍在 [NotificationSpool] 里。
 */
class LegacyProgressJournal(private val file: File) {

    /** 一条旧记录已经走到的状态。 */
    enum class State(val token: String) {
        /** 已经写进新暂存（是否已被确认删除不影响这个结论）。 */
        Migrated("migrated"),

        /** 内容确定读不出，已经原样隔离到 bad/。 */
        Quarantined("quarantined"),
    }

    /** 读取结果。 */
    sealed class Snapshot {
        class Ok(val entries: Map<String, Record>) : Snapshot()

        /** 文件存在但读不出来 / 内容不认识。调用方必须**停止迁移**，不能猜。 */
        object Unreadable : Snapshot()
    }

    /** 一条进度记录。 */
    data class Record(val state: State, val at: Long)

    fun isPresent(): Boolean = file.isFile

    /**
     * 读全部进度。
     *
     * 文件不存在 = 还没开始迁移，返回空表（不是错误）。
     * 文件存在但读不出、或有一行格式不对 = [Snapshot.Unreadable]。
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
        val out = LinkedHashMap<String, Record>()
        for (raw in text.lineSequence()) {
            val line = raw.trimEnd('\r')
            if (line.isBlank() || line.startsWith("#")) {
                continue
            }
            val parts = line.split('\t')
            if (parts.size != 3) {
                return Snapshot.Unreadable
            }
            val id = SpoolRules.entryIdOrNull(parts[0]) ?: return Snapshot.Unreadable
            val state = State.entries.firstOrNull { it.token == parts[1] } ?: return Snapshot.Unreadable
            val at = parts[2].toLongOrNull() ?: return Snapshot.Unreadable
            out[id] = Record(state, at)
        }
        return Snapshot.Ok(out)
    }

    /**
     * 记下一条进度。返回是否**真的落盘**。
     *
     * 返回 false 时调用方必须保留旧文件并停止本轮迁移：进度没记下来还继续搬，
     * 下次重试就可能重复搬运。
     */
    fun mark(entryId: String, state: State, at: Long = System.currentTimeMillis()): Boolean {
        // 只接受合法文件名：写进去一个带路径的"ID"，下次 load 会整份不可读。
        if (SpoolRules.entryIdOrNull(entryId) == null) {
            return false
        }
        val entries = when (val snapshot = load()) {
            is Snapshot.Ok -> LinkedHashMap(snapshot.entries)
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
        val body = StringBuilder()
        body.append(HEADER).append('\n')
        for ((id, record) in entries) {
            body.append(id).append('\t')
                .append(record.state.token).append('\t')
                .append(record.at).append('\n')
        }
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

        private const val HEADER = "# taskflow legacy spool progress v1"
    }
}
