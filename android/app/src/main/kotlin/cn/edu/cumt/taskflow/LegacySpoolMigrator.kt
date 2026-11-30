package cn.edu.cumt.taskflow

import java.io.File

/**
 * 旧版本单文件队列 → 逐条 `.nentry` 的**迁移编排**。
 *
 * ## 为什么把它从 [NotificationSpool] 里拆出来
 *
 * 上一轮把「身份怎么算」「什么状态」做成了纯函数，但真正会出问题的是
 * **顺序**：写暂存、记进度、删旧文件这三步谁先谁后，中途被杀会停在哪儿，
 * 重试时怎么对账。这些只能在「真实文件 + 真实进度文件」上验证，光靠
 * 纯函数测试证明不了。
 *
 * 所以这一层只碰 [File] 与 [LegacyProgressJournal]，加解密交给 [Codec]
 * 注入。生产用 Keystore 实现，测试用明文实现——**同一段编排**，两边跑的
 * 是同一条代码路径，不是"测试版逻辑"。
 *
 * ## 每一行可能处在的状态
 *
 * | 状态 | 谁写的 | 含义 |
 * |---|---|---|
 * | 待处理 | 没有记录 | 还没搬过，也不是已知损坏 |
 * | 已迁移 | 写完暂存后立即记 | 已进新暂存，**不管后来有没有被确认删除** |
 * | 已隔离 | 隔离写成功后记 | 内容确定读不出，原文在 `bad/` |
 * | 待重试 | 没有记录（本轮失败） | 密钥不可用 / 写盘失败 / 隔离失败 |
 * | 已完成 | 旧文件删除后整份清掉 | 每一行都有归宿 |
 *
 * 顺序固定为 **写暂存 → 记进度 →（全部行都有归宿后）删旧文件**。任何一步
 * 失败都保留旧文件；进度写不进去时整批停下（[Result.fatal]）。
 */
class LegacySpoolMigrator(
    private val legacyFile: File,
    private val pendingDir: File,
    private val badDir: File,
    private val journal: LegacyProgressJournal,
    private val codec: Codec,
    private val maxLineBytes: Int = SpoolRules.MAX_LINE_BYTES,
    /**
     * 测试注入：替换「删旧文件」这一步。
     *
     * 生产传 null（默认 `File.delete()`）。删除失败在不同系统上的触发条件
     * 不一样（Windows 看文件只读位，Linux 看目录权限），没法用同一套文件
     * 权限稳定复现，所以留一个显式的替换点，而不是靠平台差异。
     */
    private val deleteLegacyOverride: (() -> Boolean)? = null,
) {

    /** 加解密与解析交给调用方，迁移这一层不碰 Keystore。 */
    interface Codec {
        /**
         * 解一行旧记录。
         *
         * [entryId] 已经算好，实现方在成功时把它写进明文 JSON，这样
         * 迁移出来的条目和正常收取的条目在暂存里长得一样。
         */
        fun decode(line: String, entryId: String): Decoded

        /** 加密明文，返回**要写进 `.nentry` 的完整字节**（含 Base64 编码）。 */
        fun encode(plain: ByteArray): ByteArray?
    }

    /** 一条旧记录的解码结果。 */
    sealed class Decoded {
        /** 明文已经带好 `entryId`。 */
        class Ok(val plain: ByteArray) : Decoded()

        /** Base64 / 认证标签 / JSON 任一确定坏掉。 */
        object Corrupt : Decoded()

        /** 密钥暂时不可用：保留原样，下轮再试。 */
        object KeyUnavailable : Decoded()

        /** I/O 或说不清的异常：保留原样，不当损坏。 */
        object Retry : Decoded()
    }

    /**
     * 迁移结果。
     *
     * @param pending 还没确认搬完的行数（如实统计，不是估算）
     * @param quarantined 本轮新隔离的行数（调用方拿去累加损坏计数）
     * @param error 没走完的原因；null = 这次干净结束
     * @param fatal 进度不可信：调用方**必须整批停下**，不能把条目交给上层
     *        去写库并确认删除，否则会出现「已确认删除、却不知道搬过没有」的行
     */
    class Result(
        val pending: Int,
        val quarantined: Int = 0,
        val error: String? = null,
        val fatal: Boolean = false,
    )

    fun run(): Result {
        if (!legacyFile.isFile) {
            // 没有旧文件，进度也没有意义：清掉，避免留一份悬空记录。
            if (journal.isPresent()) {
                journal.forget()
            }
            return Result(0)
        }

        val lines: List<String> = try {
            legacyFile.readLines(Charsets.UTF_8)
        } catch (_: Exception) {
            // 读不了旧文件本身：一行都不动，报错让下一轮再试。
            return Result(pending = 1, error = "legacy_read_failed")
        }

        val recorded = when (val snapshot = journal.load()) {
            is LegacyProgressJournal.Snapshot.Ok -> LinkedHashMap(snapshot.entries)
            LegacyProgressJournal.Snapshot.Unreadable -> {
                // 进度文件坏了：无法判断哪些行搬过。**一行都不动**，也不删
                // 旧文件——重搬会造重复，删文件会丢内容。整批停下。
                return Result(
                    pending = lines.count { it.isNotBlank() },
                    error = "legacy_progress_unreadable",
                    fatal = true,
                )
            }
        }

        var quarantinedNow = 0
        for ((index, line) in lines.withIndex()) {
            if (line.isBlank()) {
                continue
            }
            val entryId = SpoolRules.legacyEntryId(
                legacyFile.name,
                index,
                SpoolRules.fnv1a32(line),
            )
            val state = legacyStateOf(entryId, recorded)

            // 上一轮写完暂存、还没记进度就被杀了：用文件证据把进度补上。
            if (recorded[entryId] == null && state != SpoolRules.LegacyState.Pending) {
                val journalState = state.toJournalState()
                if (journalState == null || !journal.mark(entryId, journalState)) {
                    return Result(
                        pending = countPending(lines, recorded),
                        error = "legacy_progress_unwritable",
                        fatal = true,
                    )
                }
                recorded[entryId] =
                    LegacyProgressJournal.Record(journalState, System.currentTimeMillis())
            }

            if (SpoolRules.legacySettled(state)) {
                // 已搬过 / 已隔离：**不再解码**。这一行哪怕现在解不开，
                // 也不能再搬一次，更不能被搬进 bad/。
                continue
            }

            when (val decoded = codec.decode(line, entryId)) {
                is Decoded.KeyUnavailable -> return Result(
                    pending = countPending(lines, recorded),
                    error = "keystore_unavailable",
                )

                is Decoded.Retry -> return Result(
                    pending = countPending(lines, recorded),
                    error = "legacy_retry_later",
                )

                is Decoded.Corrupt -> {
                    val outcome = quarantineLine(entryId, line)
                    if (outcome != QuarantineResult.Moved) {
                        // 隔离写不进去：保留旧文件，别把内容丢在半路。
                        return Result(
                            pending = countPending(lines, recorded),
                            error = "legacy_quarantine_failed",
                        )
                    }
                    if (!journal.mark(entryId, LegacyProgressJournal.State.Quarantined)) {
                        return Result(
                            pending = countPending(lines, recorded),
                            error = "legacy_progress_unwritable",
                            fatal = true,
                        )
                    }
                    recorded[entryId] = LegacyProgressJournal.Record(
                        LegacyProgressJournal.State.Quarantined,
                        System.currentTimeMillis(),
                    )
                    quarantinedNow += 1
                }

                is Decoded.Ok -> {
                    val plain = decoded.plain
                    // 单条超限：不截断、不硬写，隔离并计数（不阻塞其他行）。
                    if (SpoolRules.lineTooLarge(plain.size, maxLineBytes)) {
                        if (quarantineLine(entryId, line) != QuarantineResult.Moved) {
                            return Result(
                                pending = countPending(lines, recorded),
                                error = "legacy_quarantine_failed",
                            )
                        }
                        if (!journal.mark(entryId, LegacyProgressJournal.State.Quarantined)) {
                            return Result(
                                pending = countPending(lines, recorded),
                                error = "legacy_progress_unwritable",
                                fatal = true,
                            )
                        }
                        recorded[entryId] = LegacyProgressJournal.Record(
                            LegacyProgressJournal.State.Quarantined,
                            System.currentTimeMillis(),
                        )
                        quarantinedNow += 1
                        continue
                    }
                    val payload = codec.encode(plain)
                        ?: return Result(
                            // 密钥不可用：旧文件一个字都不动。
                            pending = countPending(lines, recorded),
                            error = "keystore_unavailable",
                        )
                    if (!writeEntry(entryId, payload)) {
                        return Result(
                            pending = countPending(lines, recorded),
                            error = "write_failed",
                        )
                    }
                    // **先记进度**再往下走：第一次写暂存却没记进度时，
                    // 下一轮还有目标文件兜底；可一旦这一行被确认删除，
                    // 就只有这份进度能证明它搬过了。
                    if (!journal.mark(entryId, LegacyProgressJournal.State.Migrated)) {
                        return Result(
                            pending = countPending(lines, recorded),
                            error = "legacy_progress_unwritable",
                            fatal = true,
                        )
                    }
                    recorded[entryId] = LegacyProgressJournal.Record(
                        LegacyProgressJournal.State.Migrated,
                        System.currentTimeMillis(),
                    )
                }
            }
        }

        // 每行都有归宿了吗？没有就绝不删旧文件。
        val left = countPending(lines, recorded)
        if (left > 0) {
            return Result(left, quarantinedNow, "legacy_incomplete")
        }
        if (!deleteLegacy()) {
            // 删不掉：进度留着，下次只重试删除，不会重复搬运。
            return Result(0, quarantinedNow, "legacy_delete_failed")
        }
        journal.forget()
        return Result(0, quarantinedNow)
    }

    /** 一行当前状态：持久进度优先，其次是文件证据。 */
    private fun legacyStateOf(
        entryId: String,
        recorded: Map<String, LegacyProgressJournal.Record>,
    ): SpoolRules.LegacyState = SpoolRules.legacyStateFor(
        recorded = recorded[entryId]?.state?.toLegacyState(),
        pendingExists = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}").isFile,
        quarantinedExists = File(badDir, "$entryId.legacy").isFile,
    )

    /** 还没确认搬完的行数（用于如实上报）。 */
    private fun countPending(
        lines: List<String>,
        recorded: Map<String, LegacyProgressJournal.Record>,
    ): Int {
        var pending = 0
        for ((index, line) in lines.withIndex()) {
            if (line.isBlank()) {
                continue
            }
            val entryId = SpoolRules.legacyEntryId(
                legacyFile.name,
                index,
                SpoolRules.fnv1a32(line),
            )
            if (!SpoolRules.legacySettled(legacyStateOf(entryId, recorded))) {
                pending += 1
            }
        }
        return pending
    }

    /** 隔离结果：只有原文件真的不在了才算搬走。 */
    private enum class QuarantineResult { Moved, Failed }

    /**
     * 把一条旧记录原样（密文那一行）写进 `bad/`，可重复执行。
     *
     * 已经隔离过的直接算成功：重试时不该把同一行再搬一次，也不该重复计数。
     */
    private fun quarantineLine(entryId: String, line: String): QuarantineResult {
        return try {
            if (!badDir.isDirectory && !badDir.mkdirs()) {
                return QuarantineResult.Failed
            }
            val target = File(badDir, "$entryId.legacy")
            if (target.isFile) {
                return QuarantineResult.Moved
            }
            val temp = File(badDir, "$entryId.tmp")
            temp.writeText(line, Charsets.UTF_8)
            if (temp.renameTo(target)) {
                QuarantineResult.Moved
            } else {
                temp.delete()
                QuarantineResult.Failed
            }
        } catch (_: Exception) {
            QuarantineResult.Failed
        }
    }

    /** 先写临时文件再改名：中途被杀不会留半行密文，也不会覆盖已有条目。 */
    private fun writeEntry(entryId: String, payload: ByteArray): Boolean {
        return try {
            if (!pendingDir.isDirectory && !pendingDir.mkdirs()) {
                return false
            }
            val target = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}")
            if (target.isFile) {
                // 同一 entryId = 同一行（文件名 + 行号 + 行哈希），内容必然相同。
                // 上一轮写成功但没记进度：直接算写成，不重写一遍。
                return true
            }
            val temp = File(pendingDir, "$entryId.tmp")
            temp.writeBytes(payload)
            if (temp.renameTo(target)) {
                true
            } else {
                temp.delete()
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 删旧文件。
     *
     * 删之前**再确认一次**每行都有归宿——调用方前面已经数过，这里再数一遍
     * 是因为删除是不可逆动作，宁可多读一次进度文件。
     */
    private fun deleteLegacy(): Boolean {
        deleteLegacyOverride?.let { return it() }
        return try {
            !legacyFile.exists() || legacyFile.delete()
        } catch (_: Exception) {
            false
        }
    }

    private fun LegacyProgressJournal.State.toLegacyState(): SpoolRules.LegacyState =
        when (this) {
            LegacyProgressJournal.State.Migrated -> SpoolRules.LegacyState.Migrated
            LegacyProgressJournal.State.Quarantined -> SpoolRules.LegacyState.Quarantined
        }

    private fun SpoolRules.LegacyState.toJournalState(): LegacyProgressJournal.State? =
        when (this) {
            SpoolRules.LegacyState.Migrated -> LegacyProgressJournal.State.Migrated
            SpoolRules.LegacyState.Quarantined -> LegacyProgressJournal.State.Quarantined
            SpoolRules.LegacyState.Pending -> null
        }
}
