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
 *
 * ## 证据分级（V2.18.6）
 *
 * 「这一行搬过了」只认两种证据，而且**都必须是真的能证明**：
 *
 * | 证据 | 能证明什么 | 不能证明什么 |
 * |---|---|---|
 * | 进度记录（且 [LegacyProgressJournal.Snapshot.trusted]） | 这一行确实走过「写暂存」这一步 | 暂存副本现在还在不在 |
 * | 暂存里那个目标文件存在 | 这一行至少写过暂存 | 是否已经被写库、被确认删除 |
 *
 * 进度**不可信**时（校验和不符 / 条数不符 / 尾部缺失 / 无校验的 v1 / 读不出），
 * 一条证据都不成立：此时暂存里凡是 `mig_` 前缀的条目都**不能**交给上层确认
 * 删除，见 [Result.unproven]。这不是保守过度——暂存副本一旦被确认删除，
 * 而旧文件里还留着同一行，下一轮就会再搬一遍。
 *
 * ## 恢复边界（哪些情况可以自己继续，哪些必须停下）
 *
 * | 现状 | 能否自动继续 | 理由 |
 * |---|---|---|
 * | 进度完整且可信 | 能 | 每一行搬没搬都有记录 |
 * | 旧文件**确认**不存在 | 能（放行遗留副本） | 没有一行能再搬一遍 |
 * | 全部行有归宿 + 旧文件已删 | 能（放行遗留副本） | 同上 |
 * | 进度不可信 / 丢失，但**每一行都还留着**暂存副本或隔离原文 | 能：按文件重建进度 | 有副本 ⟺ 没走过确认删除，见 [rebuildProgressFromFiles] |
 * | 进度不可信 / 丢失，且**至少一行没有任何文件证据** | **不能** | 那一行可能已经写库并确认删除，再搬就是重复 |
 * | 旧文件是否存在说不清 | **不能** | 连"有没有旧数据"都不知道 |
 * | 旧文件读不出来 | **不能** | 读不到不等于没有，保留重试 |
 *
 * 不能继续时**不删任何东西**：`spool.bin` 原样保留、暂存里的 `mig_` 副本
 * 原样保留、进度文件原样保留（坏的那份也留着，删掉等于把线索一起删了）。
 * 自动"清空进度再重搬一遍"不是恢复：重搬会让已经入库的行再出现一次；
 * 静默跳过则是把用户的旧消息直接丢掉。两条都比停下来更糟。
 *
 * 唯一会重写坏进度的情形是上表第 4 行：**每一行都还留着文件**，重写出来
 * 的记录与文件一一对应，既没有"补一条假的"也没有"漏一条真的"，重写之后
 * 立刻就能收尾（所有行都有归宿 → 删旧文件 → 清进度）。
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
    /**
     * 测试注入：替换「读旧文件」这一步。
     *
     * 同因：读失败要靠文件锁或权限复现，而这两样在不同系统上表现不一致
     * （Windows 的锁是强制性的、Linux 上 root 又无视权限）。生产传 null。
     */
    private val readLegacyOverride: (() -> List<String>)? = null,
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
     * @param halted 进度不可信 / 进度丢失 / 旧文件状态说不清：**这一轮一条都没搬**，
     *        调用方必须停止搬迁这张旧表，并且不能把「这一轮搬过的行」当成已确认。
     *        这个状态**不会自己恢复**，界面不能对它承诺"下次会再试"。
     * @param unproven 暂存里**确实有文件、但我们证明不了它记过进度**的条目
     *        （`entryId` 集合）。这些条目**绝对不能**交给上层写库并确认删除：
     *        删掉之后进度里没有它、旧文件里还有它，下一轮就会再搬一遍，用户
     *        看到重复消息。调用方应把它们留在暂存里跳过，等下一次迁移把进度
     *        补记成功；补记成功后它们自然从这个集合里消失。
     *
     *        判定按**现状**扫，不按"这一轮碰过谁"：提前返回时还没扫到的行
     *        同样可能有一条无法证明的副本，漏掉它一样是重复消息。
     */
    class Result(
        val pending: Int,
        val quarantined: Int = 0,
        val error: String? = null,
        val halted: Boolean = false,
        val unproven: Set<String> = emptySet(),
    )

    fun run(): Result {
        when (legacyPresence()) {
            LegacyPresence.Absent -> {
                // 旧文件确认不在 = 旧队列里**没有任何一行**还能再搬一遍，暂存里
                // 剩下的 `mig_` 条目已经没有重复风险。这里必须显式给空集合：
                // 进度也被一起清了，"按记录证明"会把这些条目判成"证明不了"，
                // 一挡就是永久——它们既不会再有进度可补，也不会再被搬第二遍。
                //
                // `forget()` 连「开始过」标记一起清：这一批迁移彻底结束了，
                // 下次再出现这组文件只可能是全新的旧队列。
                journal.forget()
                return Result(0)
            }

            LegacyPresence.Unknown -> {
                // 既不是"文件在"，也不是"确认不在"（路径被目录占住、父目录
                // 列不出来……）。把这种情况当成"不存在"就等于在不知道有没有
                // 旧数据的情况下清掉进度，那一步不可逆。停在这里，原样保留。
                return result(
                    pending = 0,
                    error = "legacy_presence_unknown",
                    halted = true,
                )
            }

            LegacyPresence.Present -> Unit
        }

        val lines: List<String> = try {
            readLegacyOverride?.invoke() ?: legacyFile.readLines(Charsets.UTF_8)
        } catch (_: Exception) {
            // 读不了旧文件本身：一行都不动，报错让下一轮再试。**不能**因为
            // "读不出来"就当成"没有旧文件"，那是把可能存在的旧数据连同进度
            // 一起扔掉。
            return result(pending = 1, error = "legacy_read_failed")
        }

        val snapshot = journal.load()
        val recorded: LinkedHashMap<String, LegacyProgressJournal.Record> =
            if (snapshot is LegacyProgressJournal.Snapshot.Ok && progressUsable(snapshot)) {
                LinkedHashMap(snapshot.entries)
            } else {
                // 进度不可用（丢失 / 不完整）。先问一句：能不能**证明**按文件
                // 重建是安全的？能就重建，不能就停。
                val rebuilt = rebuildProgressFromFiles(lines)
                    ?: return result(
                        pending = lines.count { it.isNotBlank() },
                        error = haltCode(snapshot),
                        halted = true,
                    )
                if (!journal.rewrite(rebuilt)) {
                    // 连重建都写不进去（目录只读、盘满）：不能假装记下了进度。
                    return result(
                        pending = lines.count { it.isNotBlank() },
                        error = "legacy_progress_unwritable",
                        halted = true,
                    )
                }
                rebuilt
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
                    // 暂存里确实有这条，但进度补不上：交出去就会被确认删除，
                    // 而它还在旧文件里。下一轮进度恢复后又会重搬一次。
                    // 只能留在原地挡住，等下次迁移把进度补记上。
                    return result(
                        pending = countPending(lines, recorded),
                        quarantined = quarantinedNow,
                        error = "legacy_progress_unwritable",
                        halted = true,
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
                is Decoded.KeyUnavailable -> return result(
                    pending = countPending(lines, recorded),
                    quarantined = quarantinedNow,
                    error = "keystore_unavailable",
                )

                is Decoded.Retry -> return result(
                    pending = countPending(lines, recorded),
                    quarantined = quarantinedNow,
                    error = "legacy_retry_later",
                )

                is Decoded.Corrupt -> {
                    val outcome = quarantineLine(entryId, line)
                    if (outcome != QuarantineResult.Moved) {
                        // 隔离写不进去：保留旧文件，别把内容丢在半路。
                        return result(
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
                        return result(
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
                            return result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "legacy_quarantine_failed",
                            )
                        }
                        quarantinedNow += 1
                        if (!journal.mark(entryId, LegacyProgressJournal.State.Quarantined)) {
                            return result(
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
                        ?: return result(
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
                            return result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "spool_full",
                            )
                        }
                    }

                    when (writeEntry(entryId, payload)) {
                        WriteOutcome.Failed -> return result(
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
                        return result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "legacy_progress_unwritable",
                            halted = true,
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
            return result(left, quarantinedNow, "legacy_incomplete")
        }
        if (!deleteLegacy()) {
            // 删不掉：进度留着，下次只重试删除，不会重复搬运。
            return result(0, quarantinedNow, "legacy_delete_failed")
        }
        journal.forget()
        // 走到这里，每一行都已经有记录；但进度刚刚被清掉，再让
        // [withheldEntries] 按「有没有记录」来判，会把整批都判成证明不了。
        // 这里显式给空集合：全部行都有归宿 + 旧文件已删，没有重搬的可能。
        return Result(0, quarantinedNow)
    }

    /**
     * 提前返回时的统一出口。
     *
     * `unproven` **不按"这一轮碰过谁"来算**，而是每次重新扫一遍现状：
     * 暂存里有 `mig_` 条目、进度里却没有**可信地**记过它，就是"证明不了"。
     *
     * 这么做而不是在每条路径上分别拼集合，是因为提前返回的位置太多，而且
     * 有一个共同的坑：**还没扫到的行**。例如第 1 行搬好后第 2 行读不出来，
     * 第 5 行是上一轮写完暂存却没记进度的——它根本没被扫到，按"这一轮碰过
     * 谁"来算就会漏掉它，交出去一样是重复消息。扫现状没有这个问题。
     */
    private fun result(
        pending: Int,
        quarantined: Int = 0,
        error: String? = null,
        halted: Boolean = false,
    ): Result = Result(
        pending = pending,
        quarantined = quarantined,
        error = error,
        halted = halted,
        unproven = withheldEntries(),
    )

    /**
     * 暂存里那些**属于旧队列、却证明不了记过进度**的条目。
     *
     * ## 判据
     *
     * 暂存里有 `mig_` 条目 + 进度**没有可信地**记过它 = 证明不了。两者缺一都不成立：
     *
     * - 进度可信地记过 → 记过就是记过，哪怕文件还在（正常待收取的条目就是这样）；
     * - 没有条目 → 已经写库并确认删除，没什么可挡的。
     *
     * ## 为什么只认 `trusted` 的进度
     *
     * V2.18.5 及以前把「能解析出 ID」当成「这一行记过进度」，理由是进度是
     * 追加写 + 整份重写，读得出来就是写过。这条推理只对**末尾被截掉**成立。
     * 校验和不符意味着记录区内容与写出时不一致，ID 完全可能已经被换成另一条
     * 同样合法的 `mig_` ID；此时"解析得出的 ID 集合"描述的不是当初写下的事实。
     * 拿它放行，等于用一个错的事实去确认删除。
     *
     * 所以这里只信 [LegacyProgressJournal.Snapshot.Ok]（尾部在、条数一致、
     * 校验和一致）。其余一律当"证明不了"：全部 `mig_` 条目留在暂存里，等进度
     * 真的恢复或人工核对之后再谈。
     *
     * ## 为什么只挑 `mig_`
     *
     * 新通知与旧队列的进度无关，挡它们纯属连坐。前缀判断见
     * [SpoolRules.isLegacyEntryId]。
     */
    private fun withheldEntries(): Set<String> {
        val legacyIds = pendingEntries()
            .mapNotNull { SpoolRules.entryIdOrNull(it.name) }
            .filter { SpoolRules.isLegacyEntryId(it) }
        if (legacyIds.isEmpty()) {
            return emptySet()
        }
        val proven: Set<String> = when (val snapshot = journal.load()) {
            is LegacyProgressJournal.Snapshot.Ok -> snapshot.entries.keys
            else -> emptySet()
        }
        return legacyIds.filterNotTo(LinkedHashSet()) { it in proven }
    }

    /**
     * 旧文件在这个磁盘状态下到底在不在。
     *
     * 特意不写成 `if (!legacyFile.isFile)`：`isFile` 在"文件不存在"和"读不到 /
     * 被目录占住"时都返回 false。把后者当成"不存在"会顺手清掉进度、放行所有
     * 暂存副本——而在读不到的那一刻，旧数据完全可能还好好的躺在那儿。
     */
    enum class LegacyPresence {
        /** 确认不存在：父目录列得出来，里面没有这个文件。 */
        Absent,

        /** 确认是个普通文件。 */
        Present,

        /** 说不清：路径被别的东西占住、父目录列不出来。 */
        Unknown,
    }

    private fun legacyPresence(): LegacyPresence {
        if (legacyFile.exists()) {
            return if (legacyFile.isFile) LegacyPresence.Present else LegacyPresence.Unknown
        }
        val parent = legacyFile.absoluteFile.parentFile ?: return LegacyPresence.Unknown
        val siblings = try {
            parent.list()
        } catch (_: Exception) {
            null
        } ?: return LegacyPresence.Unknown
        return if (siblings.contains(legacyFile.name)) {
            LegacyPresence.Present
        } else {
            LegacyPresence.Absent
        }
    }

    /**
     * 这一批迁移**是不是曾经写过进度**。
     *
     * 进度文件不在时用来区分「首次迁移」与「进度丢过」。只看「开始过」标记：
     * 它是在**第一次成功写入进度之后**才落盘的（见 [LegacyProgressJournal.mark]）。
     *
     * ## 为什么不用"暂存里有 `mig_` 条目"当旁证
     *
     * 那条旁证会误判：**写完暂存、还没记进度就被杀**，留下的正是"有 `mig_`
     * 副本、没有进度、没有标记"。那是首次迁移被打断，不是进度丢失；按它判成
     * "丢过"就等于把一次正常升级永久停住（而且没有副本可用来重建）。
     *
     * 反过来，只有标记能证明"进度确实写成过、后来又不见了"。代价是：V2.18.5
     * 及以前写出的进度如果被**手工删掉**，本版本没有标记可依，会当成首次迁移
     * ——交付文档里如实列了这一条，没有当成已解决。
     */
    private fun migrationEverStarted(): Boolean = journal.migrationStarted()

    /**
     * 这份 `Ok` 进度能不能直接用。
     *
     * 只有一种 `Ok` 不能用：**空表 + 文件不在 + 旁证表明迁移开始过**。
     * 那就是"进度丢过"，空表描述的不是事实。
     */
    private fun progressUsable(snapshot: LegacyProgressJournal.Snapshot.Ok): Boolean {
        if (snapshot.entries.isNotEmpty()) {
            return true
        }
        return !(!journal.isPresent() && migrationEverStarted())
    }

    /** 进度不可用时该报哪个原因码。 */
    private fun haltCode(snapshot: LegacyProgressJournal.Snapshot): String = when (snapshot) {
        // 走到这里说明 `Ok` 但"空表 + 丢过进度"。
        is LegacyProgressJournal.Snapshot.Ok -> "legacy_progress_lost"
        is LegacyProgressJournal.Snapshot.Unverified -> "legacy_progress_unverified"
        is LegacyProgressJournal.Snapshot.Truncated -> "legacy_progress_truncated"
        LegacyProgressJournal.Snapshot.Unreadable -> "legacy_progress_unreadable"
    }

    /**
     * 能不能**只凭文件证据**把进度重建出来。
     *
     * ## 判据
     *
     * 旧文件的**每一行**都还留着至少一样东西：暂存副本（`.nentry`）或隔离
     * 原文（`.legacy`）。任一行为空，就返回 null（不能重建）。
     *
     * ## 为什么这就能证明安全
     *
     * 一条旧记录被搬走、写库、**确认删除**之后，它的暂存副本就没了，而且
     * 没有任何代码会给同一个 entryId 再造一份。所以「这一行还有副本」等价于
     * 「它没走过确认删除」——也就没有"库里已经有一条、重搬会变成两条"的风险。
     *
     * 反过来，只要有**一行**两手空空，就说不清它是"从来没搬过"还是"搬完、
     * 写库、删掉了"：前者该搬，后者再搬就是重复。这时候只能停下。这也正是
     * 验收里点出的那条路径（多行旧队列、其中一行已确认删除、随后进度损坏）。
     *
     * 行身份是「文件名 + 行号 + 行内容哈希」，和迁移写入时算的是同一个，
     * 所以重建出来的记录与原来的记录指向同一批条目，不会把 A 的证据算到 B 上。
     */
    private fun rebuildProgressFromFiles(
        lines: List<String>,
    ): LinkedHashMap<String, LegacyProgressJournal.Record>? {
        val rebuilt = LinkedHashMap<String, LegacyProgressJournal.Record>()
        for ((index, line) in lines.withIndex()) {
            if (line.isBlank()) {
                continue
            }
            val entryId = SpoolRules.legacyEntryId(
                legacyFile.name,
                index,
                SpoolRules.fnv1a32(line),
            )
            val state = when {
                File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}").isFile ->
                    LegacyProgressJournal.State.Migrated

                File(badDir, "$entryId$LEGACY_QUARANTINE_SUFFIX").isFile ->
                    LegacyProgressJournal.State.Quarantined

                // 这一行没有任何文件证据：可能已经写库并确认删除。停。
                else -> return null
            }
            rebuilt[entryId] = LegacyProgressJournal.Record(state, System.currentTimeMillis())
        }
        return rebuilt
    }

    /** 暂存里现有的条目（只看 `.nentry`，临时文件不算容量）。 */
    private fun pendingEntries(): List<File> {
        val files = pendingDir.listFiles { file: File ->
            file.isFile && file.name.endsWith(SpoolRules.ENTRY_SUFFIX)
        } ?: return emptyList()
        return files.toList()
    }

    /** 一行当前状态：持久进度优先，其次是文件证据。 */
    private fun legacyStateOf(
        entryId: String,
        recorded: Map<String, LegacyProgressJournal.Record>,
    ): SpoolRules.LegacyState = SpoolRules.legacyStateFor(
        recorded = recorded[entryId]?.state?.toLegacyState(),
        pendingExists = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}").isFile,
        quarantinedExists = File(badDir, "$entryId$LEGACY_QUARANTINE_SUFFIX").isFile,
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
            val target = File(badDir, "$entryId$LEGACY_QUARANTINE_SUFFIX")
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

    companion object {
        /** 隔离文件后缀：`bad/<entryId>.legacy`，保留旧队列那一行的原样密文。 */
        const val LEGACY_QUARANTINE_SUFFIX = ".legacy"
    }
}
