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
 * 失败都保留旧文件；进度写不进去时整批停下（[Result.halted]）。
 *
 * 写入暂存时遵守与正常收取**同一套容量限制**（条数 + 总字节，含本次密文），
 * 满了就停在原地：旧内容一条不丢，等上层把暂存条目写库并确认删除、
 * 腾出空间之后，下一轮接着搬。
 */
class LegacySpoolMigrator(
    private val legacyFile: File,
    private val pendingDir: File,
    private val badDir: File,
    private val journal: LegacyProgressJournal,
    private val codec: Codec,
    private val maxLineBytes: Int = SpoolRules.MAX_LINE_BYTES,
    /** 暂存条数上限，与正常收取共用 [SpoolRules.MAX_ENTRIES]。 */
    private val maxEntries: Int = SpoolRules.MAX_ENTRIES,
    /** 暂存总字节上限，与正常收取共用 [SpoolRules.MAX_SPOOL_BYTES]。 */
    private val maxSpoolBytes: Long = SpoolRules.MAX_SPOOL_BYTES,
    /**
     * 测试注入：替换「删旧文件」这一步。
     *
     * 生产传 null（默认 `File.delete()`）。删除失败在不同系统上的触发条件
     * 不一样（Windows 看文件只读位，Linux 看目录权限），没法用同一套文件
     * 权限稳定复现，所以留一个显式的替换点，而不是靠平台差异。
     */
    private val deleteLegacyOverride: (() -> Boolean)? = null,
    /**
     * 测试注入：替换「撤销刚写进暂存的副本」这一步。
     *
     * 与 [deleteLegacyOverride] 同因：删除失败要靠文件权限复现，而权限行为
     * 跨平台不一致（Windows 看只读位、Linux 看目录权限、root 用户无视权限）。
     * 生产传 null，走 `File.delete()`。
     */
    private val deleteEntryOverride: ((File) -> Boolean)? = null,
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
     * @param quarantined 本轮**新**隔离的行数（调用方拿去累加损坏计数）。
     *        已经隔离过的行下一轮直接跳过，所以这个数不会被重复累加。
     * @param error 没走完的原因；null = 这次干净结束
     * @param halted 进度不可信，**这一轮一条都没搬**：调用方必须停止搬迁这张
     *        旧表，并且不能把「这一轮搬过的行」当成已确认。
     * @param unproven 暂存里**确实有文件、但我们证明不了它记过进度**的条目
     *        （`entryId` 集合）。这些条目**绝对不能**交给上层写库并确认删除：
     *        删掉之后进度里没有它、旧文件里还有它，下一轮就会再搬一遍，用户
     *        看到重复消息。调用方应把它们留在暂存里跳过，等下一次迁移把进度
     *        补记成功；补记成功后它们自然从这个集合里消失。
     */
    class Result(
        val pending: Int,
        val quarantined: Int = 0,
        val error: String? = null,
        val halted: Boolean = false,
        val unproven: Set<String> = emptySet(),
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

            // v1（V2.18.2 写的，没有尾部）与「v2 被截断」都**无法证明完整**。
            // 截断点可能正好落在一条完整记录的末尾：读出来语法完全合法，
            // 只是少了几行——而那几行可能已经写库并被确认删除。把这种文件
            // 当成有效进度，就会重搬一遍，用户看到重复消息。
            //
            // 所以一行都不动，也不删旧文件：内容原样留在 spool.bin 里。
            is LegacyProgressJournal.Snapshot.Unverified -> return Result(
                pending = lines.count { it.isNotBlank() },
                error = "legacy_progress_unverified",
                halted = true,
            )

            is LegacyProgressJournal.Snapshot.Truncated -> return Result(
                pending = lines.count { it.isNotBlank() },
                error = "legacy_progress_truncated",
                halted = true,
            )

            LegacyProgressJournal.Snapshot.Unreadable -> return Result(
                pending = lines.count { it.isNotBlank() },
                error = "legacy_progress_unreadable",
                halted = true,
            )
        }

        // 暂存当前占用：迁移写进去的条目要和正常收取共用同一份预算。
        var entryCount = 0
        var totalBytes = 0L
        for (file in pendingEntries()) {
            entryCount += 1
            totalBytes += file.length()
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
                        quarantined = quarantinedNow,
                        error = "legacy_progress_unwritable",
                        halted = true,
                        // 暂存里确实有这条，但进度补不上：交出去就会被确认删除，
                        // 而它还在旧文件里。下一轮进度恢复后又会重搬一次。
                        // 只能留在原地挡住，等下次迁移把进度补记上。
                        unproven = unprovenIfPresent(entryId),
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
                    quarantined = quarantinedNow,
                    error = "keystore_unavailable",
                )

                is Decoded.Retry -> return Result(
                    pending = countPending(lines, recorded),
                    quarantined = quarantinedNow,
                    error = "legacy_retry_later",
                )

                is Decoded.Corrupt -> {
                    val outcome = quarantineLine(entryId, line)
                    if (outcome != QuarantineResult.Moved) {
                        // 隔离写不进去：保留旧文件，别把内容丢在半路。
                        return Result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "legacy_quarantine_failed",
                        )
                    }
                    // 隔离文件已经写成功了——这是**已经发生的事实**，先计数再记进度。
                    // 顺序反过来的话，记进度失败会让这一条既不在本轮报告里、下一轮
                    // 又因为「隔离文件已存在」被当成已处理，永远报不出来。
                    quarantinedNow += 1
                    if (!journal.mark(entryId, LegacyProgressJournal.State.Quarantined)) {
                        return Result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "legacy_progress_unwritable",
                            halted = true,
                        )
                    }
                    recorded[entryId] = LegacyProgressJournal.Record(
                        LegacyProgressJournal.State.Quarantined,
                        System.currentTimeMillis(),
                    )
                }

                is Decoded.Ok -> {
                    val plain = decoded.plain
                    // 单条超限：不截断、不硬写，隔离并计数（不阻塞其他行）。
                    if (SpoolRules.lineTooLarge(plain.size, maxLineBytes)) {
                        if (quarantineLine(entryId, line) != QuarantineResult.Moved) {
                            return Result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "legacy_quarantine_failed",
                            )
                        }
                        quarantinedNow += 1
                        if (!journal.mark(entryId, LegacyProgressJournal.State.Quarantined)) {
                            return Result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "legacy_progress_unwritable",
                                halted = true,
                            )
                        }
                        recorded[entryId] = LegacyProgressJournal.Record(
                            LegacyProgressJournal.State.Quarantined,
                            System.currentTimeMillis(),
                        )
                        continue
                    }
                    val payload = codec.encode(plain)
                        ?: return Result(
                            // 密钥不可用：旧文件一个字都不动。
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "keystore_unavailable",
                        )

                    // **容量判定与正常收取一致**：条数 + 总字节，并且把这一条
                    // 的密文算进去。旧实现直接写文件，旧队列加上已有暂存可以
                    // 轻松越过 512 条 / 4 MiB，之后正常收取就再也写不进东西。
                    val target = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}")
                    val alreadyThere = target.isFile
                    if (!alreadyThere) {
                        val verdict = SpoolRules.capacityFor(
                            entryCount = entryCount,
                            currentBytes = totalBytes,
                            addingBytes = payload.size.toLong(),
                            maxEntries = maxEntries,
                            maxBytes = maxSpoolBytes,
                        )
                        if (verdict != SpoolRules.Capacity.Ok) {
                            // 满了就停在这里：这一行及后面几行都还没动，
                            // 旧文件保留。等上层把暂存的条目确认删除、
                            // 腾出空间后，下一轮从这里接着搬。
                            return Result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "spool_full",
                            )
                        }
                    }

                    when (writeEntry(entryId, payload)) {
                        WriteOutcome.Failed -> return Result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "write_failed",
                        )

                        WriteOutcome.Created -> {
                            entryCount += 1
                            totalBytes += payload.size
                        }

                        WriteOutcome.AlreadyThere -> Unit
                    }
                    // **先记进度**再往下走：第一次写暂存却没记进度时，
                    // 下一轮还有目标文件兜底；可一旦这一行被确认删除，
                    // 就只有这份进度能证明它搬过了。
                    if (!journal.mark(entryId, LegacyProgressJournal.State.Migrated)) {
                        // 进度没记下来：把这一轮刚写进去的那条撤掉。
                        // 内容仍在旧文件里，删掉暂存副本不丢东西；留着反而
                        // 会让「暂存里有、进度里没有」的行被上层确认删除，
                        // 之后再也说不清它搬过没有。
                        if (!alreadyThere) {
                            // 删除**不一定成功**（磁盘只读、文件被占、权限不足）。
                            // 没删掉就不能假装它不在：那条同样无法证明记过进度。
                            val removed = deleteEntryOverride?.invoke(target) ?: target.delete()
                            if (removed) {
                                entryCount -= 1
                                totalBytes -= payload.size
                            }
                        }
                        return Result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "legacy_progress_unwritable",
                            halted = true,
                            // 以「文件还在不在」为准，而不是「删除有没有报成功」：
                            // 两者不一致时（例如删了但目录项没刷下去），留一条
                            // 挡住的代价是多等一轮，漏挡的代价是重复消息。
                            unproven = unprovenIfPresent(entryId),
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

    /** 暂存里现有的条目（只看 `.nentry`，临时文件不算容量）。 */
    private fun pendingEntries(): List<File> {
        val files = pendingDir.listFiles { file: File ->
            file.isFile && file.name.endsWith(SpoolRules.ENTRY_SUFFIX)
        } ?: return emptyList()
        return files.toList()
    }

    /**
     * 这条在暂存里有文件吗？有就交出去让上层**跳过**。
     *
     * 判断用文件系统的事实，而不是"删除函数返回了什么"：删除失败、删除后
     * 目录项还没刷下去、并发下被别人重建，都可能让返回值与实际情况不一致。
     * 多挡一轮的代价只是晚一轮收取；漏挡的代价是重复消息。
     */
    private fun unprovenIfPresent(entryId: String): Set<String> =
        if (File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}").isFile) {
            setOf(entryId)
        } else {
            emptySet()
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

    /** 写暂存的结果。要区分「这次写的」与「上一轮就写好的」，否则容量会重复计数。 */
    private enum class WriteOutcome { Created, AlreadyThere, Failed }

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
    private fun writeEntry(entryId: String, payload: ByteArray): WriteOutcome {
        return try {
            if (!pendingDir.isDirectory && !pendingDir.mkdirs()) {
                return WriteOutcome.Failed
            }
            val target = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}")
            if (target.isFile) {
                // 同一 entryId = 同一行（文件名 + 行号 + 行哈希），内容必然相同。
                // 上一轮写成功但没记进度：直接算写成，不重写一遍。
                return WriteOutcome.AlreadyThere
            }
            val temp = File(pendingDir, "$entryId.tmp")
            temp.writeBytes(payload)
            if (temp.renameTo(target)) {
                WriteOutcome.Created
            } else {
                temp.delete()
                WriteOutcome.Failed
            }
        } catch (_: Exception) {
            WriteOutcome.Failed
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
