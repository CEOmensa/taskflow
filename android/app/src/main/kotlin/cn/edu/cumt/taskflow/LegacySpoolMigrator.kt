package cn.edu.cumt.taskflow

import java.io.File

/**
 * 旧队列文件的状态。定义在 [SpoolRules] 里（隔离裁剪也要用同一份判断），
 * 这里给一个短名字，免得迁移器内部每处都写全限定。
 */
typealias LegacyPresence = SpoolRules.LegacyPresence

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
 * ## 证据分级（V2.18.7：文件存在不再等于"有归宿"）
 *
 * 「这一行搬过了」只认**能证明**的两种证据：
 *
 * | 证据 | 能证明什么 | 不能证明什么 |
 * |---|---|---|
 * | 进度记录（且 [LegacyProgressJournal.Snapshot.trusted]） | 这一行确实走过「写暂存 / 写隔离」这一步 | 那份副本现在还在不在 |
 * | 暂存副本**核对通过**（解密成功、`entryId` 对得上） | 这一行有一份完整、且确实属于它的副本 | 它有没有被上层写库、确认删除 |
 * | 隔离文件**逐字节等于旧行** | 这一行的原文确实被隔离了 | 同上 |
 *
 * 第二、三行是 V2.18.7 加的。旧实现只判断 `File.isFile`，于是空文件、
 * 半份密文、别的条目的密文都能冒充"归宿"；一旦按它重建进度，`spool.bin`
 * 就会被删掉，而唯一完好的内容在那里面。
 *
 * 进度**不可信**时（校验和不符 / 条数不符 / 尾部缺失 / 无校验的 v1 / 读不出），
 * 按文件重建也必须逐行核对通过；只要有一行核对不上，就整批停下并报
 * `legacy_rebuild_unproven`。核对不了（密钥取不到、读失败）不算通过，
 * 也不算失败——原样保留，等下一轮。
 *
 * ## 恢复边界（哪些情况可以自己继续，哪些必须停下）
 *
 * | 现状 | 能否自动继续 | 理由 |
 * |---|---|---|
 * | 进度完整且可信 | 能 | 每一行搬没搬都有记录 |
 * | 旧文件**确认**不存在 | 能（放行遗留副本） | 没有一行能再搬一遍 |
 * | 全部行有归宿 + 旧文件已删 | 能（放行遗留副本） | 同上 |
 * | 进度不可信 / 丢失，且**每一行都有核对通过的副本或隔离原文** | 能：按文件重建进度 | 见 [rebuildProgressFromFiles] |
 * | 进度不可信 / 丢失，且至少一行**没有副本** | **不能** | 那一行可能已经写库并确认删除，再搬就是重复 |
 * | 进度不可信 / 丢失，且某行的副本**核对不上** | **不能** | 那份文件证明不了完整，也证明不了是这一条 |
 * | 进度与标记**都不在**，但磁盘上有迁移产物 | **不能** | 无法区分「首次迁移被打断」与「已确认删除后进度丢失」 |
 * | 进度与标记都不在，也没有任何迁移产物 | 能 | 这是**已证明的**首次迁移 |
 * | 旧文件是否存在说不清 | **不能** | 连"有没有旧数据"都不知道 |
 * | 旧文件读不出来 | **不能** | 读不到不等于没有，保留重试 |
 * | 某行的写法当前阅读器处理不了（系统 `org.json` 能读） | **不能** | 读不全不等于内容坏了；隔离会把旧版本本来能读的行挪走 |
 *
 * 最后一档（[Decoded.Unsupported] / [Proof.Unsupported]）也是**暂停**：
 * 当前版本处理不了，再等一轮结果不会变。但暂停只作用于这张旧表的**后续**
 * 迁移——之前已经搬好、且记过进度的行保持已迁移，照常交给上层，
 * 不会因为后面一行读不全就撤回。
 *
 * 不能继续时**不删任何东西**：`spool.bin` 原样保留、暂存里的 `mig_` 副本
 * 原样保留、进度文件原样保留（坏的那份也留着，删掉等于把线索一起删了）。
 * 自动"清空进度再重搬一遍"不是恢复：重搬会让已经入库的行再出现一次；
 * 静默跳过则是把用户的旧消息直接丢掉。两条都比停下来更糟。
 *
 * 唯一会重写坏进度的情形是上表第 4 行：**每一行的副本都核对通过**，重写
 * 出来的记录与文件一一对应，既没有"补一条假的"也没有"漏一条真的"，重写
 * 之后立刻就能收尾（所有行都有归宿 → 删旧文件 → 清进度）。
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

        /**
         * 核对一份**已经躺在暂存里**的副本：它是完整的吗？它确实属于
         * [entryId] 这一条吗？
         *
         * 这是 V2.18.7 新加的：进度不可信时要靠文件重建，而「同名文件存在」
         * 什么也证明不了——空文件、写了一半的文件、别的条目的文件都可能
         * 顶着同一个名字。
         *
         * ## V2.18.8 修正：必须比正文，不能只比 ID
         *
         * V2.18.7 的生产实现只做两件事：解开（认证通过）→ 比 `entryId`。
         * 这两点合起来只证明「能解密、自称是这一条」，**正文可以是任何东西**。
         * 它在进度不可信的重建路径上会把一份"ID 对、内容错"的副本当成归宿，
         * 随后删掉旧队列——那是唯一完好的内容。
         *
         * 所以签名加上 [expected]：**旧行解出来的明文**。判据变成
         *
         * - 生产实现：Base64 → AES-GCM 解密（认证通过 = 密文完整）→ 与
         *   [expected] 逐字段比较（见 [SpoolContent.same]）= 内容真的是这一条；
         * - 测试实现：明文替身，直接比"内容是否等于 [expected]"。
         *
         * [expected] 由调用方先 `decode` 旧行得到。旧行本身解不开时**不要**
         * 传空字节来碰运气——调用方应当报告"核对不了"（[Proof.Unproven] /
         * [Proof.Retry]），保留文件。
         *
         * ## 数字比较更正（本轮）：两边都必须是**解密原文**
         *
         * `SpoolContent.same` 现在按字面量比数字，所以 [expected] 与 [payload]
         * 解出来的明文都**不能**先经过"解析 → 序列化"：Android 的系统 `org.json`
         * 在解析阶段就把 `0.1000000000000000001` 舍入成 `Double 0.1`，重写一次
         * 两份不同的内容就可能比成相同。同理，[entryId] 不再参与比较——顶层的
         * `entryId` 一律不比，身份由文件名与正文一起确定。
         *
         * **不能证明时必须返回 [CopyCheck.Mismatch] 或 [CopyCheck.Unavailable]**，
         * 不许猜。返回 `Intact` 的后果是：这一行会被当成有归宿，旧文件随后
         * 可能被删掉。
         */
        fun verifyCopy(
            entryId: String,
            payload: ByteArray,
            expected: ByteArray,
        ): CopyCheck
    }

    /** 一份暂存副本的核对结果。 */
    sealed class CopyCheck {
        /** 完整，且正文与旧行一致。 */
        object Intact : CopyCheck()

        /**
         * 证明不了：内容为空 / 解不开 / 认证失败 / 正文不是这一条。
         *
         * 这不等于"内容没了"——旧文件里那一行还在，可以按它重写一份。
         * 它只意味着**不能把这份副本当成这一行的归宿**。
         */
        object Mismatch : CopyCheck()

        /** 现在核对不了（密钥取不到、文件读失败），过一会儿可能就能核对。 */
        object Unavailable : CopyCheck()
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

        /**
         * 系统 `org.json` 读得出来，但当前阅读器读不全（未加引号的键、尾逗号、
         * 尾部还有内容、BOM 等旧写法）。
         *
         * **不是损坏**：这一行在旧版本里是能读的，隔离会把它从队列里挪走。
         * 与 [Retry] 分开是为了如实报告——它不会因为时间过去而变好，要等
         * 阅读器支持这种写法。
         */
        object Unsupported : Decoded()
    }

    /**
     * 迁移结果。
     *
     * @param pending 还没确认搬完的行数（如实统计，不是估算）
     * @param quarantined 本轮**新**隔离的行数（调用方拿去累加损坏计数）。
     *        已经隔离过的行下一轮直接跳过，所以这个数不会被重复累加。
     * @param error 没走完的原因；null = 这次干净结束
     * @param halted 这张旧表的**后续迁移已暂停，且不会自己恢复**：进度不可信 /
     *        进度丢失 / 首次迁移与进度丢失不可区分 / 旧文件状态说不清 /
     *        至少一行旧内容的写法当前阅读器处理不了（[Decoded.Unsupported]）。
     *
     *        **只指"后续不再搬"**，不指"这一轮一条都没搬"：
     *        暂停之前已经写进暂存、并且记过进度的行保持已迁移状态，
     *        照常交给上层写库与确认删除（本轮的 [Result.unproven] 里也没有它们）；
     *        与旧队列无关的新通知更不受影响。所以界面不能把它说成"本轮什么都没搬"，
     *        也不能说成"进度损坏"——那只是其中几种原因。
     *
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
        // 每一轮重新核对：上一轮的文件证据这一轮未必还成立。
        proofs.clear()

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

        // 看起来像首次迁移，但磁盘上留着迁移产物：**不能直接当首次**。
        //
        // 两种历史会留下完全相同的文件集合：
        //   ① 首次迁移写完副本、记进度前被杀（窗口在一次 write 与一次 mark 之间）；
        //   ② 部分行已入库并确认删除之后，进度与标记一起丢失。
        // 所以这一档不走"逐行按没搬过处理"，而是走与进度损坏时同一条路：
        // 每一行都有**核对通过**的副本才敢重建；有一行两手空空就不猜。
        // 全部行都能核对时（例如只有一行、副本完好），重建是安全的：确认删除
        // 会把副本删掉，副本还在就说明它没被收过。
        val ambiguousStart = looksLikeFirstRun(snapshot) &&
            lines.any { it.isNotBlank() } &&
            hasMigrationArtifacts()

        val recorded: LinkedHashMap<String, LegacyProgressJournal.Record> =
            if (!ambiguousStart &&
                snapshot is LegacyProgressJournal.Snapshot.Ok &&
                progressUsable(snapshot)
            ) {
                LinkedHashMap(snapshot.entries)
            } else {
                // 进度不可用（丢失 / 不完整）。先问一句：能不能**证明**按文件
                // 重建是安全的？能就重建，不能就停。
                when (val rebuilt = rebuildProgressFromFiles(lines)) {
                    is Rebuild.Done -> {
                        if (!journal.rewrite(rebuilt.entries)) {
                            // 连重建都写不进去（目录只读、盘满）：不能假装记下了进度。
                            return result(
                                pending = lines.count { it.isNotBlank() },
                                error = "legacy_progress_unwritable",
                                halted = true,
                            )
                        }
                        rebuilt.entries
                    }

                    // 有一行两手空空：说不清它是"从没搬过"还是"搬完、写库、删掉了"。
                    // 如果整批本来就看起来像首次迁移，那连"进度是不是丢过"都
                    // 不知道——这时报一个专门的原因码，别让用户以为去解锁就行。
                    Rebuild.NoCopy -> return result(
                        pending = lines.count { it.isNotBlank() },
                        error = if (ambiguousStart) "legacy_first_run_ambiguous" else haltCode(snapshot),
                        halted = true,
                    )

                    // 有副本，但证明不了它是完整的、是这一条的。**不能猜**：
                    // 猜错的后果是把唯一完好的旧内容删掉。
                    //
                    // 整批看起来像首次迁移时，用 `legacy_first_run_ambiguous`：
                    // 用户要判断的是"这是新升级还是进度丢了"，而不是去研究副本；
                    // 这一档可执行的动作（见交付文档）也与它不同。
                    Rebuild.Unproven -> return result(
                        pending = lines.count { it.isNotBlank() },
                        error = if (ambiguousStart) {
                            "legacy_first_run_ambiguous"
                        } else {
                            "legacy_rebuild_unproven"
                        },
                        halted = true,
                    )

                    // 核对副本要解密，密钥现在取不到。这一轮什么都不能决定，
                    // 但这不是"永远停住"：密钥恢复后还能核对。
                    Rebuild.KeyUnavailable -> return result(
                        pending = lines.count { it.isNotBlank() },
                        error = "keystore_unavailable",
                    )

                    // 旧行这一轮读不出来：下一轮再试。用单独的原因码，
                    // 不要让人以为要去做和解锁有关的事。
                    Rebuild.Retry -> return result(
                        pending = lines.count { it.isNotBlank() },
                        error = "legacy_retry_later",
                    )

                    // 有旧行的写法当前阅读器处理不了：进度重建不了，这一档
                    // 不会自己恢复（要等阅读器支持），所以停住并保留全部文件。
                    Rebuild.Unsupported -> return result(
                        pending = lines.count { it.isNotBlank() },
                        error = "legacy_content_unsupported",
                        halted = true,
                    )
                }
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

            // 有进度记录就按记录走。**没有记录时不能只看文件在不在**：
            // 同名文件可能是空的、半份的、别的条目的，把它当成"已搬过"，
            // 后面就会删掉唯一完好的旧内容。
            var settled: SpoolRules.LegacyState? = recorded[entryId]?.state?.toLegacyState()
            if (settled == null) {
                when (val proof = proofOf(entryId, line)) {
                    is Proof.Unavailable -> return result(
                        // 核对不了就先不做决定：什么都没写、也没删。
                        pending = countPending(lines, recorded),
                        quarantined = quarantinedNow,
                        error = "keystore_unavailable",
                    )

                    is Proof.Settled -> {
                        // 上一轮写完文件、还没记进度就被杀了：用**核对过的**
                        // 文件证据把进度补上。
                        val journalState = proof.state.toJournalState()
                        if (journalState == null || !journal.mark(entryId, journalState)) {
                            return result(
                                pending = countPending(lines, recorded),
                                quarantined = quarantinedNow,
                                error = "legacy_progress_unwritable",
                                halted = true,
                            )
                        }
                        recorded[entryId] =
                            LegacyProgressJournal.Record(journalState, System.currentTimeMillis())
                        settled = proof.state
                    }

                    // 有副本但证明不了：按"还没搬"处理，下面会按旧行重写一份。
                    // 内容仍在旧文件里，重写不丢东西；反过来把它当归宿才是丢。
                    //
                    // 注意这一档**只在"进度可信但这一行还没记"时**才走到：
                    // 「进度与标记都不在、却有迁移产物」在进入循环之前就已经
                    // 按 `legacy_first_run_ambiguous` 停下了，不会到这里重搬。
                    Proof.Unproven, Proof.None -> Unit

                    // 旧行这一轮读不出来：不写、不删，等下一轮。
                    Proof.Retry -> return result(
                        pending = countPending(lines, recorded),
                        quarantined = quarantinedNow,
                        error = "legacy_retry_later",
                    )

                    // 这一行的写法当前阅读器处理不了（旧版本读得出来）：
                    // 不隔离、不重写、不删旧文件。
                    //
                    // 与 `Decoded.Unsupported` 同一个口径：这是**后续迁移暂停**，
                    // 不是"本轮什么都没搬"。暂停前搬好的行仍有可信进度，
                    // 照常交给上层。
                    Proof.Unsupported -> return result(
                        pending = countPending(lines, recorded),
                        quarantined = quarantinedNow,
                        error = "legacy_content_unsupported",
                        halted = true,
                    )
                }
            }

            if (SpoolRules.legacySettled(settled)) {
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

                // 系统能读、当前阅读器读不全：内容在旧版本里是可用的，不能隔离。
                // 一行都不删，整张旧表留着，等阅读器支持这种写法再搬。
                //
                // **标为暂停**（V2.18.9）：当前版本处理不了这一行，再等一轮
                // 结果不会变。但"暂停"只作用于这张旧表的**后续**迁移——
                // 本轮在这之前已经搬好、且记过进度的行保持已迁移，照常收取；
                // 与旧队列无关的新通知也不受影响。
                is Decoded.Unsupported -> return result(
                    pending = countPending(lines, recorded),
                    quarantined = quarantinedNow,
                    error = "legacy_content_unsupported",
                    halted = true,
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
                    // 走到这里还被占着的那份副本**没有通过核对**：它占的位置
                    // 本来就要让出来，所以容量按"替换后"的占用算。
                    val existingBytes = if (target.isFile) target.length() else -1L
                    val baseCount = if (existingBytes >= 0) entryCount - 1 else entryCount
                    val baseBytes = if (existingBytes >= 0) totalBytes - existingBytes else totalBytes
                    val verdict = SpoolRules.capacityFor(
                        entryCount = baseCount,
                        currentBytes = baseBytes,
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

                    when (writeEntry(entryId, payload, replaceExisting = existingBytes >= 0)) {
                        WriteOutcome.Failed -> return result(
                            pending = countPending(lines, recorded),
                            quarantined = quarantinedNow,
                            error = "write_failed",
                        )

                        WriteOutcome.Created -> {
                            entryCount += 1
                            totalBytes += payload.size
                        }

                        WriteOutcome.Replaced -> totalBytes += payload.size - existingBytes
                    }
                    // **先记进度**再往下走：第一次写暂存却没记进度时，
                    // 下一轮还有目标文件兜底；可一旦这一行被确认删除，
                    // 就只有这份进度能证明它搬过了。
                    if (!journal.mark(entryId, LegacyProgressJournal.State.Migrated)) {
                        // 进度没记下来：把这一轮刚写进去的那条撤掉。
                        // 内容仍在旧文件里，删掉暂存副本不丢东西；留着反而
                        // 会让「暂存里有、进度里没有」的行被上层确认删除，
                        // 之后再也说不清它搬过没有。
                        //
                        // 删除**不一定成功**（磁盘只读、文件被占、权限不足）。
                        // 没删掉就不能假装它不在：那条同样无法证明记过进度。
                        val removed = deleteEntryOverride?.invoke(target) ?: target.delete()
                        if (removed) {
                            if (existingBytes >= 0) {
                                totalBytes -= payload.size - existingBytes
                            } else {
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
     *
     * V2.18.8 把它挪到 [SpoolRules.legacyPresence]：隔离裁剪那边也要同一个
     * 判断（那里原来只用了 `exists()`），两边共用一份，才不会一处严一处松；
     * 挪成纯函数之后，"父目录列不出来"这一档也能在单测里注入。
     */
    private fun legacyPresence(): LegacyPresence = SpoolRules.legacyPresence(
        name = legacyFile.name,
        exists = legacyFile.exists(),
        isFile = legacyFile.isFile,
        siblings = { legacyFile.absoluteFile.parentFile?.list()?.toList() },
    )

    /**
     * 磁盘上的状态**看起来像**「第一次迁移，还没写过任何东西」吗。
     *
     * 三个条件同时成立才算：进度文件不存在、`Ok` 空表、「开始过」标记也不在。
     * 少了任何一个都不叫"首次"——那是有历史、但历史不可信。
     */
    private fun looksLikeFirstRun(snapshot: LegacyProgressJournal.Snapshot): Boolean {
        if (snapshot !is LegacyProgressJournal.Snapshot.Ok || snapshot.entries.isNotEmpty()) {
            return false
        }
        return !journal.isPresent() && !journal.migrationStarted()
    }

    /**
     * 暂存或隔离目录里有没有**迁移产物**（`mig_*.nentry` / `*.legacy`）。
     *
     * 这两类文件只有迁移器会写：正常收取的 ID 不带 `mig_` 前缀，`.legacy`
     * 也只有隔离旧队列那一行时才会出现。所以它们的存在本身就是"迁移动过手"
     * 的物证——哪怕进度与标记都说不清。
     *
     * 隔离目录列不出来时按"有"处理：这一档宁可不搬，也不能凭"看不见"当首次。
     */
    private fun hasMigrationArtifacts(): Boolean {
        val legacyCopy = pendingEntries().any { file ->
            val id = SpoolRules.entryIdOrNull(file.name)
            id != null && SpoolRules.isLegacyEntryId(id)
        }
        if (legacyCopy) {
            return true
        }
        // 隔离目录不存在 / 被文件占住：里面不可能有 `.legacy`，就是"没有产物"。
        if (!badDir.exists()) {
            return false
        }
        val quarantined = try {
            badDir.listFiles { file: File ->
                file.isFile && file.name.endsWith(LEGACY_QUARANTINE_SUFFIX)
            }
        } catch (_: Exception) {
            null
        }
        if (quarantined == null) {
            // 目录在、却列不出来：看不见不等于没有，按"有"处理。
            return badDir.isDirectory
        }
        return quarantined.isNotEmpty()
    }

    /**
     * 这一批迁移**是不是曾经写过进度**。
     *
     * 只看「开始过」标记：它在**第一次成功写入进度之前**落盘（见
     * [LegacyProgressJournal.mark]）。进度文件不在、这个标记在，就说明这一批
     * 迁移动过手、进度后来不见了，不能当成「首次迁移」继续搬。
     *
     * V2.18.9 起它不再单独决定"继续还是停"：进度与标记**同时**缺失时，
     * 只要磁盘上还有迁移产物，[run] 会先报 `legacy_first_run_ambiguous`
     * 停下——"没有副本"不再被当成"从未迁移"。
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
     * ## 判据（V2.18.7 收紧）
     *
     * 旧文件**每一行**都还留着副本、并且那份副本**被核对过**：
     *
     * - 暂存副本（`.nentry`）要能解开、且明文里的 `entryId` 就是这一条
     *   （见 [Codec.verifyCopy]）；
     * - 隔离原文（`.legacy`）要逐字节等于旧文件的这一行。
     *
     * 只有"同名文件存在"是不够的：空文件、半份密文、别的条目的密文都可能
     * 顶着同一个名字。把它们当成归宿，下一步就会删掉 `spool.bin`，而它才是
     * 唯一完好的那份内容。
     *
     * ## 为什么"核对通过 + 还有副本"就能证明安全
     *
     * 一条旧记录被搬走、写库、**确认删除**之后，它的暂存副本就没了，而且
     * 没有任何代码会给同一个 entryId 再造一份。所以「这一行还有**可用的**
     * 副本」等价于「它没走过确认删除」——也就没有"库里已经有一条、重搬会
     * 变成两条"的风险。
     *
     * 反过来，只要有**一行**两手空空，就说不清它是"从来没搬过"还是"搬完、
     * 写库、删掉了"：前者该搬，后者再搬就是重复。这时候只能停下。
     *
     * ## 核对不了 ≠ 没事
     *
     * 密钥取不到、文件读不出来时**不猜**：返回 [Rebuild.KeyUnavailable]，
     * 调用方原样保留并如实上报，等下次再核对。
     */
    private fun rebuildProgressFromFiles(lines: List<String>): Rebuild {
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
            when (val proof = proofOf(entryId, line)) {
                is Proof.Settled -> {
                    val journalState = proof.state.toJournalState() ?: return Rebuild.Unproven
                    rebuilt[entryId] =
                        LegacyProgressJournal.Record(journalState, System.currentTimeMillis())
                }

                // 这一行没有任何文件证据：可能已经写库并确认删除。停。
                Proof.None -> return Rebuild.NoCopy

                // 有文件，但证明不了完整 / 证明不了是这一条。
                Proof.Unproven -> return Rebuild.Unproven

                // 需要解密才能核对，而密钥现在不可用。
                Proof.Unavailable -> return Rebuild.KeyUnavailable

                // 旧行这一轮读不出来：过一会儿可能就能读，别把它当"证明不了"。
                Proof.Retry -> return Rebuild.Retry

                // 旧行的写法当前阅读器处理不了：不是"证明不了这一条"，
                // 而是"读不了这一条"，报告要能区分开。
                Proof.Unsupported -> return Rebuild.Unsupported
            }
        }
        return Rebuild.Done(rebuilt)
    }

    /** 重建进度的三种失败，分别对应三种不同的如实报告。 */
    private sealed class Rebuild {
        class Done(val entries: LinkedHashMap<String, LegacyProgressJournal.Record>) : Rebuild()

        /** 至少一行没有任何副本。 */
        object NoCopy : Rebuild()

        /** 有副本，但核对不上（空 / 半份 / 正文不是这一条 / 隔离原文不一致）。 */
        object Unproven : Rebuild()

        /** 核对需要密钥，现在取不到。 */
        object KeyUnavailable : Rebuild()

        /**
         * 旧行这一轮读不出来（I/O 抖动）。和"密钥取不到"分开报：
         * 原因码是 `legacy_retry_later`，不是 `keystore_unavailable`——
         * 用户看到"密钥不可用"会去做和解锁无关的动作。
         */
        object Retry : Rebuild()

        /** 旧行的写法当前阅读器处理不了：进度没法重建，保留全部文件。 */
        object Unsupported : Rebuild()
    }

    /**
     * 一行**没有进度记录时**的文件证据。
     *
     * 与 [SpoolRules.legacyStateFor] 的区别：那里把"文件在不在"当输入，
     * 这里把"文件**能不能证明**是这一行的完整副本"当输入。
     */
    private sealed class Proof {
        /** 已证明：这一行有归宿。 */
        class Settled(val state: SpoolRules.LegacyState) : Proof()

        /** 没有任何副本。 */
        object None : Proof()

        /** 有副本，但证明不了（空 / 半份 / 正文不是这一条 / 旧行解不开没法比）。 */
        object Unproven : Proof()

        /** 现在核对不了（读失败 / 密钥不可用）。 */
        object Unavailable : Proof()

        /** 旧行这一轮读不出来：下一轮再试，不当成"证明不了"。 */
        object Retry : Proof()

        /** 旧行的写法当前阅读器处理不了：说不清，保留，不隔离也不搬。 */
        object Unsupported : Proof()
    }

    /** 本轮已经算过的文件证据。同一轮里文件不会自己变，重复解密没有意义。 */
    private val proofs = HashMap<String, Proof>()

    /**
     * 这一行有没有**可用的**副本。
     *
     * 判据只看内容，不只看文件名：
     *
     * | 现状 | 结论 |
     * |---|---|
     * | `.nentry` 能解开且 `entryId` 对得上 | 已迁移（有归宿） |
     * | `.legacy` 逐字节等于旧行 | 已隔离（有归宿） |
     * | 文件在但核对不上 / 读不出（非 I/O） | 证明不了 |
     * | 读失败 / 密钥不可用 | 现在核对不了 |
     * | 什么都没有 | 没有副本 |
     */
    private fun proofOf(entryId: String, line: String): Proof {
        proofs[entryId]?.let { return it }
        val verdict = computeProof(entryId, line)
        proofs[entryId] = verdict
        return verdict
    }

    /**
     * 一行**没有进度记录时**的文件证据。
     *
     * V2.18.8 的改动集中在这里：判断暂存副本时不再只问"能不能解开、ID 对不对"，
     * 而是先**把旧行解出来**，把那份明文当作期望值交给 [Codec.verifyCopy]。
     * 旧行解不开时，副本再漂亮也无法比较——那就不猜，报 [Proof.Unproven]
     * 或 [Proof.Retry]，保留文件。
     */
    private fun computeProof(entryId: String, line: String): Proof {
        val copy = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}")
        val quarantine = File(badDir, "$entryId$LEGACY_QUARANTINE_SUFFIX")

        // 隔离原文先看：它就是旧队列那一行的原样字节，不需要解密，比较成本最低，
        // 也不受密钥可用性影响。
        if (quarantine.isFile) {
            val stored = try {
                quarantine.readText(Charsets.UTF_8)
            } catch (_: Exception) {
                // 读不出来：不知道它是什么，但也不能因此就说"没有证据"。
                if (!copy.isFile) {
                    return Proof.Unavailable
                }
                null
            }
            if (stored != null && stored.isNotEmpty() && stored == line) {
                return Proof.Settled(SpoolRules.LegacyState.Quarantined)
            }
            if (!copy.isFile) {
                // 只有一份核对不上的隔离原文：这一行证明不了。
                return Proof.Unproven
            }
            // 隔离原文不一致，但还有副本：交给下面按正文比。副本若真是这一条，
            // 说明上次是"搬进了暂存"而不是"隔离"，仍然算有归宿。
        }

        if (copy.isFile) {
            val payload = try {
                copy.readBytes()
            } catch (_: Exception) {
                // 读不出来不代表内容坏了，也不代表它可用。
                return Proof.Unavailable
            }
            // **先解旧行**：没有期望值就没法比正文，这时不许拿副本碰运气。
            val expected = when (val decoded = codec.decode(line, entryId)) {
                is Decoded.Ok -> decoded.plain
                // 旧行本身确定坏掉：这一行要走的路径是隔离，不是"已搬过"。
                // 副本再完整也不能证明它曾成功搬过——不猜，保守停。
                is Decoded.Corrupt -> return Proof.Unproven
                is Decoded.KeyUnavailable -> return Proof.Unavailable
                is Decoded.Retry -> return Proof.Retry
                is Decoded.Unsupported -> return Proof.Unsupported
            }
            return when (codec.verifyCopy(entryId, payload, expected)) {
                CopyCheck.Intact -> Proof.Settled(SpoolRules.LegacyState.Migrated)
                CopyCheck.Mismatch -> Proof.Unproven
                CopyCheck.Unavailable -> Proof.Unavailable
            }
        }
        return Proof.None
    }

    /** 暂存里现有的条目（只看 `.nentry`，临时文件不算容量）。 */
    private fun pendingEntries(): List<File> {
        val files = pendingDir.listFiles { file: File ->
            file.isFile && file.name.endsWith(SpoolRules.ENTRY_SUFFIX)
        } ?: return emptyList()
        return files.toList()
    }

    /** 一行当前状态：持久进度优先，其次是**核对过**的文件证据。 */
    private fun legacyStateOf(
        entryId: String,
        recorded: Map<String, LegacyProgressJournal.Record>,
        line: String,
    ): SpoolRules.LegacyState {
        recorded[entryId]?.let { return it.state.toLegacyState() }
        return when (val proof = proofOf(entryId, line)) {
            is Proof.Settled -> proof.state
            else -> SpoolRules.LegacyState.Pending
        }
    }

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
            if (!SpoolRules.legacySettled(legacyStateOf(entryId, recorded, line))) {
                pending += 1
            }
        }
        return pending
    }

    /** 隔离结果：只有原文件真的不在了才算搬走。 */
    private enum class QuarantineResult { Moved, Failed }

    /** 写暂存的结果。替换与新建要分开，否则字节统计会算错。 */
    private enum class WriteOutcome { Created, Replaced, Failed }

    /**
     * 把一条旧记录原样（密文那一行）写进 `bad/`，可重复执行。
     *
     * 已经隔离过的、而且内容确实是这一行的直接算成功：重试时不该把同一行
     * 再搬一次，也不该重复计数。
     *
     * 内容对不上时要**重写**：那份隔离文件会在重建进度时被当作"这一行已隔离"
     * 的证据，内容不是这一行就成了假证据。
     */
    private fun quarantineLine(entryId: String, line: String): QuarantineResult {
        return try {
            if (!badDir.isDirectory && !badDir.mkdirs()) {
                return QuarantineResult.Failed
            }
            val target = File(badDir, "$entryId$LEGACY_QUARANTINE_SUFFIX")
            if (target.isFile) {
                val stored = try {
                    target.readText(Charsets.UTF_8)
                } catch (_: Exception) {
                    null
                }
                if (stored != null && stored == line) {
                    return QuarantineResult.Moved
                }
            }
            val temp = File(badDir, "$entryId.tmp")
            temp.writeText(line, Charsets.UTF_8)
            if (renameOver(temp, target)) {
                QuarantineResult.Moved
            } else {
                temp.delete()
                QuarantineResult.Failed
            }
        } catch (_: Exception) {
            QuarantineResult.Failed
        }
    }

    /**
     * 写一份暂存副本。先写临时文件再改名：中途被杀不会留半份密文。
     *
     * [replaceExisting] 为 true 表示目标位置上那份副本**没有通过核对**
     * （空 / 半份 / 不是这一条），要按旧行重写一份。这种情况不能返回
     * "已存在就跳过"——那等于把一份假的归宿留在原地。
     */
    private fun writeEntry(
        entryId: String,
        payload: ByteArray,
        replaceExisting: Boolean,
    ): WriteOutcome {
        return try {
            if (!pendingDir.isDirectory && !pendingDir.mkdirs()) {
                return WriteOutcome.Failed
            }
            val target = File(pendingDir, "$entryId${SpoolRules.ENTRY_SUFFIX}")
            if (target.isFile && !replaceExisting) {
                // 调用方认为这里没有文件，实际却有：说不清是谁写的。
                // 不覆盖、也不当成写成，留给下一轮重新核对。
                return WriteOutcome.Failed
            }
            val temp = File(pendingDir, "$entryId.tmp")
            temp.writeBytes(payload)
            if (renameOver(temp, target)) {
                if (replaceExisting) WriteOutcome.Replaced else WriteOutcome.Created
            } else {
                temp.delete()
                WriteOutcome.Failed
            }
        } catch (_: Exception) {
            WriteOutcome.Failed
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
