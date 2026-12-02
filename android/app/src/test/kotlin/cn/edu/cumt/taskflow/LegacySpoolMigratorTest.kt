package cn.edu.cumt.taskflow

import java.io.File
import java.io.IOException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * 迁移编排的**真实文件**测试。
 *
 * 上一轮只测了纯函数（ID 怎么算、状态怎么判）。但这一轮要证明的是顺序：
 * 写暂存 → 记进度 → 删旧文件，中途断在哪一步，重试时会不会重搬 / 丢内容。
 * 这些只有真的在磁盘上跑一遍才算数，所以这里用临时目录、真的旧格式文件、
 * 真的进度文件，加解密换成明文实现（[FakeCodec]），编排代码是生产那一份。
 *
 * **没有被这组测试覆盖的**：Android Keystore 的实际加解密、`Context` 给的
 * 目录、真机上的掉电时机。那些在交付报告里单列为未验证。
 */
class LegacySpoolMigratorTest {

    @get:Rule
    val temp = TemporaryFolder()

    private lateinit var root: File
    private lateinit var pendingDir: File
    private lateinit var badDir: File
    private lateinit var legacyFile: File
    private lateinit var journal: LegacyProgressJournal

    /**
     * 每一行**正确的**副本内容（entryId → 明文）。
     *
     * 明文替身靠它回答 [LegacySpoolMigrator.Codec.verifyCopy]：内容等于
     * 这一行的明文才算"完整且是这一条"。生产实现用 AES-GCM 认证 + JSON 里的
     * `entryId` 回答同一个问题。
     */
    private var expectedCopies: Map<String, String> = emptyMap()

    private fun prepare(vararg lines: String) {
        root = temp.newFolder("spool")
        pendingDir = File(root, "pending").apply { mkdirs() }
        badDir = File(root, "bad").apply { mkdirs() }
        legacyFile = File(root, "spool.bin")
        legacyFile.writeText(lines.joinToString("\n"), Charsets.UTF_8)
        journal = LegacyProgressJournal(File(root, LegacyProgressJournal.FILE_NAME))
        expectedCopies = lines.withIndex()
            .filter { it.value.isNotBlank() }
            .associate { (index, line) ->
                SpoolRules.legacyEntryId(legacyFile.name, index, SpoolRules.fnv1a32(line)) to line
            }
    }

    private fun migrator(
        codec: LegacySpoolMigrator.Codec = FakeCodec(),
        maxLineBytes: Int = SpoolRules.MAX_LINE_BYTES,
        maxEntries: Int = SpoolRules.MAX_ENTRIES,
        maxSpoolBytes: Long = SpoolRules.MAX_SPOOL_BYTES,
        deleteOverride: (() -> Boolean)? = null,
        deleteEntryOverride: ((File) -> Boolean)? = null,
        readLegacyOverride: (() -> List<String>)? = null,
    ): LegacySpoolMigrator = LegacySpoolMigrator(
        legacyFile = legacyFile,
        pendingDir = pendingDir,
        badDir = badDir,
        journal = journal,
        codec = codec,
        maxLineBytes = maxLineBytes,
        maxEntries = maxEntries,
        maxSpoolBytes = maxSpoolBytes,
        deleteLegacyOverride = deleteOverride,
        deleteEntryOverride = deleteEntryOverride,
        readLegacyOverride = readLegacyOverride,
    )

    /// 把进度文件的尾部删掉：模拟「在完整记录边界被截断」。
    private fun truncateJournalFooter() {
        val file = File(root, LegacyProgressJournal.FILE_NAME)
        val kept = file.readText(Charsets.UTF_8).lines()
            .filterNot { it.startsWith(LegacyProgressJournal.FOOTER_PREFIX) }
            .joinToString("\n")
        file.writeText(kept, Charsets.UTF_8)
    }

    /// 模拟 Dart 侧写库成功、逐条确认删除：暂存里的条目全部消失。
    private fun ackEverything() {
        pendingDir.listFiles()?.forEach { it.delete() }
    }

    private fun pendingNames(): List<String> =
        pendingDir.listFiles()!!.filter { it.isFile && it.name.endsWith(".nentry") }
            .map { it.name.removeSuffix(".nentry") }
            .sorted()

    /// 条目正文按字典序：文件名的哈希前缀与行号无关，排序结果不能当到达顺序用。
    private fun pendingTexts(): List<String> = pendingDir.listFiles()!!
        .filter { it.isFile && it.name.endsWith(".nentry") }
        .map { it.readText(Charsets.UTF_8) }
        .sorted()

    private fun journalEntries(): Map<String, LegacyProgressJournal.Record> =
        (journal.load() as LegacyProgressJournal.Snapshot.Ok).entries

    private fun entryIdOf(index: Int, line: String): String =
        SpoolRules.legacyEntryId(legacyFile.name, index, SpoolRules.fnv1a32(line))

    // ------------------------------------------------------------ 正常路径

    @Test
    fun `多行旧文件全部迁移后旧文件与进度一起清掉`() {
        prepare("A", "B", "C")

        val result = migrator().run()

        assertEquals(0, result.pending)
        assertNull(result.error)
        assertFalse("旧文件应当在每行都有归宿后删掉", legacyFile.exists())
        assertFalse("进度文件应当一起清掉", journal.isPresent())
        assertEquals(3, pendingNames().size)
        assertEquals(listOf("A", "B", "C"), pendingTexts())
    }

    @Test
    fun `两行内容完全相同的旧记录迁移成两条不同条目`() {
        prepare("同样的一句话", "同样的一句话")

        val result = migrator().run()

        assertEquals(0, result.pending)
        assertEquals("两行相同内容不能合并成一条", 2, pendingNames().size)
        assertEquals(2, pendingNames().distinct().size)
    }

    @Test
    fun `空行不算记录，也不影响其他行迁移`() {
        prepare("A", "", "B")

        migrator().run()

        assertEquals(2, pendingNames().size)
        assertFalse(legacyFile.exists())
    }

    // -------------------------------------------------- 中断 / 失败 / 重试

    @Test
    fun `前几行已确认删除、后续行写失败：重试不会重搬前几行`() {
        prepare("A", "B", "C")
        val codec = FakeCodec()
        // 第二轮 B 的目标路径被一个同名目录占住：rename 一定失败，等价于写盘失败。
        File(pendingDir, "${entryIdOf(1, "B")}.nentry").mkdirs()

        val first = migrator(codec = codec).run()

        assertEquals("B 没写进去，C 还没轮到", 2, first.pending)
        assertEquals("write_failed", first.error)
        assertTrue("旧文件必须保留", legacyFile.exists())

        // 模拟 Dart 侧把 A 写库并确认删除（正常流程）。
        File(pendingDir, "${entryIdOf(0, "A")}.nentry").delete()
        assertTrue(pendingNames().isEmpty())

        // 修好之后重试。
        File(pendingDir, "${entryIdOf(1, "B")}.nentry").delete()
        val second = migrator(codec = codec).run()

        assertEquals(0, second.pending)
        assertNull(second.error)
        // A 已经被确认删除，但它在进度里是「已迁移」——不能被再搬一次。
        assertEquals("只应剩下 B 与 C", listOf("B", "C"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    @Test
    fun `写到一半中断后再跑：只补没搬的行`() {
        prepare("A", "B", "C")
        val codec = FakeCodec(retryLines = setOf("B"))

        val first = migrator(codec = codec).run()

        assertEquals(2, first.pending)
        assertEquals("legacy_retry_later", first.error)
        assertTrue(legacyFile.exists())
        assertEquals("只有 A 搬进去了", listOf("A"), pendingTexts())

        codec.retryLines = emptySet()
        val second = migrator(codec = codec).run()

        assertEquals(0, second.pending)
        assertEquals(listOf("A", "B", "C"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    @Test
    fun `暂存已写入但进度没记：靠核对过的文件证据补进度，不重复搬`() {
        prepare("A", "B")
        // 模拟「A 已经搬好并记过进度、B 写成功了却还没记」。
        val aId = seedUnrecordedPending(0, "A")
        assertTrue(journal.mark(aId, LegacyProgressJournal.State.Migrated))
        val bId = entryIdOf(1, "B")
        File(pendingDir, "$bId.nentry").writeText("B", Charsets.UTF_8)

        // 先让旧文件删不掉，这样进度文件会留下来，能直接看它补了什么。
        val first = migrator(deleteOverride = { false }).run()

        assertEquals(0, first.pending)
        assertEquals("legacy_delete_failed", first.error)
        assertEquals("B 只该有一份副本", "B", File(pendingDir, "$bId.nentry").readText())
        assertEquals(2, pendingNames().size)
        assertEquals(
            "文件就是证据：这一行必须补记为已迁移",
            LegacyProgressJournal.State.Migrated,
            journalEntries()[bId]?.state,
        )

        // 再来一次仍然不该重搬（此时进度与文件都在）。
        val second = migrator().run()
        assertEquals(0, second.pending)
        assertEquals(2, pendingNames().size)
        assertFalse(legacyFile.exists())
    }

    // ------------------------------------------ 首次迁移 vs 进度丢失：不可区分

    /**
     * 进度与「开始过」标记**一起**没了，而且有一行已经确认删除（副本不在了）。
     *
     * 这种文件集合有两种历史，代码无法区分：
     * ① 首次迁移还没轮到现在这行，之前写的副本还在；
     * ② 这行早已入库并确认删除，随后进度与标记一起丢失。
     * 按①重搬会把②里的消息再收一遍。所以整批停下、一个字节不删。
     */
    @Test
    fun `进度与标记一起丢失、有行已确认删除：不按首次迁移，整批停下`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        val bId = entryIdOf(1, "B")
        // B 被上层写库并确认删除；A 的副本还在。随后进度与标记一起没了。
        File(pendingDir, "$bId.nentry").delete()
        File(root, LegacyProgressJournal.FILE_NAME).delete()
        File(root, LegacyProgressJournal.MARKER_FILE_NAME).delete()

        val result = migrator().run()

        assertEquals("legacy_first_run_ambiguous", result.error)
        assertTrue("不会自己恢复，必须标成停住", result.halted)
        assertEquals("A 的副本原样留着", 1, pendingNames().size)
        assertTrue("旧队列是唯一完好的那份，不许删", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
        assertEquals("这份副本证明不了进度，这一轮不交出去", 1, result.unproven.size)
        assertFalse("B 的副本已经不在，也没有被凭空造出来", File(pendingDir, "$bId.nentry").exists())
    }

    @Test
    fun `进度与标记一起丢失、每行副本都核对得上：重建后继续，不重搬`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        val before = pendingTexts()
        File(root, LegacyProgressJournal.FILE_NAME).delete()
        File(root, LegacyProgressJournal.MARKER_FILE_NAME).delete()

        val result = migrator().run()

        // 每一行都有核对通过的副本 ⇒ 没有一行走过"确认删除" ⇒ 重建是安全的。
        assertNull(result.error)
        assertEquals("没有多出一份副本", before, pendingTexts())
        assertFalse("全行有归宿，旧文件可以删", legacyFile.exists())
    }

    @Test
    fun `连副本都是空的：只要还有迁移产物，也不能当成首次迁移`() {
        prepare("A")
        // 上一轮写到一半内容就空了，随后进度与标记一起丢失。
        copyFile(0, "A").writeText("", Charsets.UTF_8)

        val result = migrator().run()

        assertEquals("legacy_first_run_ambiguous", result.error)
        assertTrue(result.halted)
        assertTrue("空副本也不能当成不存在的证据", legacyFile.exists())
        assertEquals("", File(pendingDir, "${entryIdOf(0, "A")}.nentry").readText())
    }

    @Test
    fun `隔离原文逐字节相符：算核对通过，按文件重建后继续`() {
        prepare("A")
        // 只有隔离原文、没有暂存副本，也没有进度与标记。
        File(badDir, "${entryIdOf(0, "A")}${LegacySpoolMigrator.LEGACY_QUARANTINE_SUFFIX}")
            .writeText("A", Charsets.UTF_8)

        val result = migrator().run()

        assertNull("原文逐字节等于旧行，这就是证据", result.error)
        assertFalse("这一行有归宿，旧文件可以删", legacyFile.exists())
    }

    @Test
    fun `隔离原文与旧行不符：不可区分，停下`() {
        prepare("A")
        File(badDir, "${entryIdOf(0, "A")}${LegacySpoolMigrator.LEGACY_QUARANTINE_SUFFIX}")
            .writeText("别的内容", Charsets.UTF_8)

        val result = migrator().run()

        assertEquals("legacy_first_run_ambiguous", result.error)
        assertTrue(result.halted)
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `有标记但没进度、每行副本都在：仍然按文件重建，不因为收紧判据而停住`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        // 只丢进度，标记留着（这正是「两步之间被中断」或「写完又丢」的形态）。
        File(root, LegacyProgressJournal.FILE_NAME).delete()

        val result = migrator().run()

        assertNull("全行都有核对通过的副本，可以安全重建", result.error)
        assertEquals(2, pendingNames().size)
        // 重建后立即收尾：全部有归宿 → 删旧文件 → 进度与标记一起清掉。
        assertFalse("旧文件已删，进度不该留下", journal.isPresent())
        assertFalse("整批结束，标记也该清掉", journal.migrationStarted())
    }

    @Test
    fun `旧文件删不掉时保留进度，下次只重试删除`() {
        prepare("A", "B")

        val first = migrator(deleteOverride = { false }).run()

        assertEquals(0, first.pending)
        assertEquals("legacy_delete_failed", first.error)
        assertFalse(first.halted)
        assertTrue("旧文件还在", legacyFile.exists())
        assertEquals("两行都要有归宿", 2, journalEntries().size)

        // 第二次：旧文件还在，但两行都已迁移，一条都不该重搬。
        val second = migrator().run()

        assertEquals(0, second.pending)
        assertNull(second.error)
        assertFalse(legacyFile.exists())
        assertEquals(2, pendingNames().size)
    }

    @Test
    fun `多次重试后数据库侧看到的条目数不增不减`() {
        prepare("A", "B", "C")
        val codec = FakeCodec(retryLines = setOf("C"))

        repeat(3) { migrator(codec = codec).run() }
        assertEquals("反复重试不能多出副本", 2, pendingNames().size)

        codec.retryLines = emptySet()
        repeat(3) { migrator(codec = codec).run() }

        assertEquals(3, pendingNames().size)
        assertEquals(listOf("A", "B", "C"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    // ------------------------------------------------------ 损坏与隔离

    @Test
    fun `确定损坏的行被隔离，其他行照常迁移`() {
        prepare("A", "坏的", "C")

        val result = migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run()

        assertEquals(0, result.pending)
        assertEquals(1, result.quarantined)
        assertEquals(listOf("A", "C"), pendingTexts())
        val badFiles = badDir.listFiles()!!.map { it.name }
        assertEquals(1, badFiles.size)
        assertTrue("隔离文件要保留原始那一行", File(badDir, badFiles[0]).readText() == "坏的")
        assertFalse(legacyFile.exists())
    }

    @Test
    fun `隔离目录不可写时不删旧文件、也不把坏行当成已处理`() {
        prepare("A", "坏的")
        badDir.delete()
        // 用同名文件占住 bad 目录的位置：mkdirs 与写入都会失败。
        badDir.writeText("not a directory", Charsets.UTF_8)

        val result = migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run()

        assertEquals("坏行还压着，A 也不能算全部搬完", 1, result.pending)
        assertEquals("legacy_quarantine_failed", result.error)
        assertTrue("旧文件必须原样保留", legacyFile.exists())
        assertEquals(listOf("A"), pendingTexts())
    }

    @Test
    fun `单条超过上限的行被隔离，不阻塞其他行`() {
        prepare("A", "很长的一行", "C")

        val result = migrator(maxLineBytes = 4).run()

        assertEquals(0, result.pending)
        assertEquals(1, result.quarantined)
        assertEquals(listOf("A", "C"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    // -------------------------------------------------- 密钥与进度不可用

    @Test
    fun `密钥不可用时不搬任何行，恢复后重试成功`() {
        prepare("A", "B")
        val codec = FakeCodec(keyAvailable = false)

        val first = migrator(codec = codec).run()

        assertEquals(2, first.pending)
        assertEquals("keystore_unavailable", first.error)
        assertTrue("旧文件必须原样保留", legacyFile.exists())
        assertTrue("一条都不该搬", pendingNames().isEmpty())

        codec.keyAvailable = true
        val second = migrator(codec = codec).run()

        assertEquals(0, second.pending)
        assertEquals(listOf("A", "B"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    @Test
    fun `进度文件坏了就整批停下，不搬也不删`() {
        prepare("A", "B")
        File(root, LegacyProgressJournal.FILE_NAME)
            .writeText("这不是一份能读的进度\nmig_xx\tmigrated\tlater", Charsets.UTF_8)

        val result = migrator().run()

        assertEquals(2, result.pending)
        assertEquals("legacy_progress_unreadable", result.error)
        assertTrue("进度不可信时必须整批停下", result.halted)
        assertTrue(legacyFile.exists())
        assertTrue(pendingNames().isEmpty())
    }

    // ------------------------------------------------------ 并发与新通知

    @Test
    fun `迁移期间新到的通知不会被删掉`() {
        prepare("A", "B")
        val fresh = File(pendingDir, "1700000000000_abc.nentry")
        fresh.writeText("新到的通知", Charsets.UTF_8)

        migrator().run()

        assertTrue("不属于旧队列的条目必须留着", fresh.isFile)
        assertEquals("新到的通知", fresh.readText())
        assertEquals(3, pendingNames().size)
    }

    @Test
    fun `没有旧文件时顺手清掉悬空进度`() {
        prepare()
        legacyFile.delete()
        journal.mark(SpoolRules.legacyEntryId("spool.bin", 0, "deadbeef"), LegacyProgressJournal.State.Migrated)

        val result = migrator().run()

        assertEquals(0, result.pending)
        assertNull(result.error)
        assertFalse("没有旧文件，进度也没有意义", journal.isPresent())
    }


    // ------------------------------------------------ 进度不可信（V2.18.3）

    /**
     * 验收意见里的那条路径，用真实文件复现：
     *
     * ```
     * 旧文件 3 行 → 三行都迁走并确认删除 → 进度文件在记录边界被截断
     * → 再次迁移：一行都不能再搬
     * ```
     *
     * 截断点落在记录末尾时读出来语法完全合法，只是少了一条记录；如果把它
     * 当成有效进度，少的那一行就会被重新搬一遍——而它早就写库并被确认删除了。
     */
    @Test
    fun `前几行已迁移并被确认删除、进度随后被截断：再迁移一行都不搬`() {
        prepare("A", "B", "C")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        assertEquals(3, pendingNames().size)

        ackEverything()
        assertTrue(pendingNames().isEmpty())
        truncateJournalFooter()

        val retry = migrator().run()

        assertEquals("一行都不许再搬", 0, pendingNames().size)
        assertEquals("三行都还压着", 3, retry.pending)
        assertEquals("legacy_progress_truncated", retry.error)
        assertTrue("进度不可信时必须停下", retry.halted)
        assertTrue("旧文件必须原样保留", legacyFile.exists())
        assertEquals("旧文件内容不能动", "A\nB\nC", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `尾部条数被改坏也算不可信，同样不搬`() {
        prepare("A", "B")
        migrator(deleteOverride = { false }).run()
        ackEverything()
        val file = File(root, LegacyProgressJournal.FILE_NAME)
        file.writeText(
            file.readText(Charsets.UTF_8).replace("\t2\t", "\t5\t"),
            Charsets.UTF_8,
        )

        val retry = migrator().run()

        assertEquals(0, pendingNames().size)
        assertEquals("legacy_progress_truncated", retry.error)
        assertTrue(retry.halted)
    }

    @Test
    fun `v1 进度文件（无校验）也停下，不把无法证明的进度当成有效`() {
        prepare("A", "B")
        File(root, LegacyProgressJournal.FILE_NAME).writeText(
            LegacyProgressJournal.HEADER_V1 + "\n" +
                entryIdOf(0, "A") + "\tmigrated\t1000\n",
            Charsets.UTF_8,
        )

        val result = migrator().run()

        assertEquals(2, result.pending)
        assertEquals("legacy_progress_unverified", result.error)
        assertTrue(result.halted)
        assertTrue("一行都不搬", pendingNames().isEmpty())
        assertTrue(legacyFile.exists())
    }

    // ------------------------------------------------------ 容量（V2.18.3）

    @Test
    fun `容量判定包含已有暂存：满了就一条都不写`() {
        prepare("A", "B", "C")
        // 已有的两条（上一轮留下、还没被确认删除）。
        File(pendingDir, "1700000000001_old.nentry").writeText("old-1", Charsets.UTF_8)
        File(pendingDir, "1700000000002_old.nentry").writeText("old-2", Charsets.UTF_8)

        val result = migrator(maxEntries = 2).run()

        assertEquals("三行都还在旧文件里", 3, result.pending)
        assertEquals("spool_full", result.error)
        assertEquals("不能再往暂存里塞", 2, pendingNames().size)
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `接近上限时只搬装得下的部分，剩下的行原样留着`() {
        prepare("A", "B", "C")

        val first = migrator(maxEntries = 2).run()

        assertEquals(1, first.pending)
        assertEquals("spool_full", first.error)
        assertEquals("只搬得进两条", 2, pendingNames().size)
        assertTrue(legacyFile.exists())

        // 上一批被确认删除，腾出空间。
        ackEverything()
        val second = migrator(maxEntries = 2).run()

        assertEquals(0, second.pending)
        assertNull(second.error)
        // 已经搬过的那两条不能再出现一次：只有 C 是新的。
        assertEquals("只补第三行", listOf("C"), pendingTexts())
        assertFalse(legacyFile.exists())
    }

    @Test
    fun `字节上限同样生效：单条能过、加上去就超限时要停下`() {
        prepare("A", "B")
        // 每条明文 1 字节，encode 后同样是 1 字节：上限 1 字节只够一条。
        val result = migrator(maxSpoolBytes = 1L).run()

        assertEquals(1, result.pending)
        assertEquals("spool_full", result.error)
        assertEquals(1, pendingNames().size)
        assertTrue(legacyFile.exists())
    }

    // ------------------------------------------------ 隔离计数（V2.18.3）

    @Test
    fun `先隔离成功、后续行写失败：已隔离的数量要保住`() {
        prepare("坏的", "A")
        // A 的目标路径被同名目录占住：写到 A 时失败。
        File(pendingDir, "${entryIdOf(1, "A")}.nentry").mkdirs()

        val result = migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run()

        assertEquals("write_failed", result.error)
        assertEquals("这一轮确实隔离了一条，必须报出来", 1, result.quarantined)
        assertEquals(1, result.pending)
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `重试不会把已隔离的条数再算一遍`() {
        prepare("坏的", "A")
        File(pendingDir, "${entryIdOf(1, "A")}.nentry").mkdirs()
        val codec = FakeCodec(corruptLines = setOf("坏的"))

        assertEquals(1, migrator(codec = codec).run().quarantined)

        File(pendingDir, "${entryIdOf(1, "A")}.nentry").delete()
        val second = migrator(codec = codec).run()

        assertEquals(0, second.pending)
        assertEquals("上一轮已经隔离过的行这轮不再计", 0, second.quarantined)
        assertFalse(legacyFile.exists())
    }

    // ------------------------------------- V2.18.4：未记进度的迁移条目

    /**
     * 让进度**写入**失败：目标临时文件路径上放一个非空目录。
     *
     * `FileOutputStream` 打不开目录，`write()` 的兜底 `temp.delete()` 也删不掉
     * 非空目录，于是 `mark()` 稳定返回 false。比改文件只读位可靠——只读位在
     * root 用户下不成立，而 CI / 模拟器的 adb 都是 root。
     */
    private fun blockJournalWrites() {
        val temp = File(root, "${LegacyProgressJournal.FILE_NAME}.tmp")
        temp.mkdirs()
        File(temp, "keep").writeText("x", Charsets.UTF_8)
    }

    private fun unblockJournalWrites() {
        File(root, "${LegacyProgressJournal.FILE_NAME}.tmp").deleteRecursively()
    }

    /** 模拟「上一轮写完暂存、还没记进度就被杀了」：暂存里有条目，进度里没有。 */
    private fun seedUnrecordedPending(
        index: Int,
        line: String,
        content: String = line,
    ): String {
        val id = entryIdOf(index, line)
        File(pendingDir, "$id.nentry").writeText(content, Charsets.UTF_8)
        return id
    }

    @Test
    fun `写完暂存后进度补记失败：该条目不得交给上层确认删除`() {
        prepare("A")
        val id = seedUnrecordedPending(0, "A")
        blockJournalWrites()

        val result = migrator().run()

        assertEquals("legacy_progress_unwritable", result.error)
        assertTrue(result.halted)
        assertEquals(
            "无法证明记过进度的条目必须被单独交出来挡住",
            setOf(id),
            result.unproven,
        )
        assertTrue(
            "暂存里那条要留着（等进度可写再补记），不能删",
            File(pendingDir, "$id.nentry").exists(),
        )
        assertTrue("旧文件一行都没搬完，必须保留", legacyFile.exists())
    }

    @Test
    fun `新写暂存后进度失败且撤销也失败：条目仍不得交给上层`() {
        prepare("A")
        blockJournalWrites()

        val result = migrator(deleteEntryOverride = { false }).run()

        assertEquals("legacy_progress_unwritable", result.error)
        assertTrue(result.halted)
        assertEquals("撤销失败时那条还在暂存里，必须挡住", 1, result.unproven.size)
        assertTrue(
            File(pendingDir, "${result.unproven.first()}.nentry").exists(),
        )
        assertTrue("内容还在旧文件里，不能丢", legacyFile.exists())
    }

    @Test
    fun `撤销成功后不留悬空条目`() {
        prepare("A")
        blockJournalWrites()

        val result = migrator().run()

        assertEquals("legacy_progress_unwritable", result.error)
        assertEquals("撤销成功就没有需要挡的条目", emptySet<String>(), result.unproven)
        assertTrue("暂存里不该留半条", pendingNames().isEmpty())
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `进度恢复可写后继续迁移：补记成功、不重写也不丢内容`() {
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        val idB = seedUnrecordedPending(1, "B")
        blockJournalWrites()
        // 两行都有核对通过的副本、都能证明"没被收过"，所以可以重建进度；
        // 只是重建写不进去。缺任何一行的副本时这里会整批停下（见首次迁移那组）。
        assertEquals(setOf(idA, idB), migrator().run().unproven)

        unblockJournalWrites()
        val resumed = migrator().run()

        assertNull(resumed.error)
        assertTrue("补记成功后没有需要挡的条目", resumed.unproven.isEmpty())
        assertEquals("A 只有一条、B 也搬到了，没有重复", listOf("A", "B"), pendingTexts())
        assertFalse("两行都有归宿，旧文件删掉", legacyFile.exists())
        assertFalse("进度一起清掉", journal.isPresent())
    }

    @Test
    fun `被挡住的条目跨多次收取仍然只挡不删`() {
        prepare("A")
        val id = seedUnrecordedPending(0, "A")
        blockJournalWrites()

        repeat(3) {
            val round = migrator().run()
            assertEquals(setOf(id), round.unproven)
            assertTrue(File(pendingDir, "$id.nentry").exists())
        }
        assertEquals("三轮之后还是一条，没有被写重", 1, pendingNames().size)
    }

    @Test
    fun `旧条目隔离成功但进度写不进去：这一条仍计入本轮`() {
        prepare("坏的")
        blockJournalWrites()

        val result = migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run()

        assertEquals("legacy_progress_unwritable", result.error)
        assertEquals("隔离已经发生了，必须报出去", 1, result.quarantined)
        assertEquals("密文确实进了隔离目录", 1, badDir.listFiles()!!.size)
    }

    @Test
    fun `隔离计数跨重试不重复`() {
        prepare("坏的")
        blockJournalWrites()
        assertEquals(
            1,
            migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run().quarantined,
        )

        unblockJournalWrites()
        val retry = migrator(codec = FakeCodec(corruptLines = setOf("坏的"))).run()

        assertEquals("已经隔离过的这轮不再计", 0, retry.quarantined)
        assertEquals("隔离目录里只有那一份", 1, badDir.listFiles()!!.size)
        assertFalse("补记成功后旧文件应能删掉", legacyFile.exists())
    }

    @Test
    fun `隔离成功后遇到密钥不可用：已隔离的仍要计数`() {
        prepare("坏的", "好的")
        val codec = FakeCodec(
            corruptLines = setOf("坏的"),
            keyUnavailableLines = setOf("好的"),
        )

        val result = migrator(codec = codec).run()

        assertEquals("keystore_unavailable", result.error)
        assertEquals("前面已经隔离的那一条不能因为后面失败就漏报", 1, result.quarantined)
        assertEquals(1, badDir.listFiles()!!.size)
        assertTrue(legacyFile.exists())
    }

    // ------------------------ V2.18.5：所有提前返回都要挡住"证明不了"的副本

    /**
     * 这一组测的是**同一个盲区**：V2.18.4 只在「进度写不进去」那一条路径上
     * 交出了 `unproven`，其余提前返回全部空手而归。
     *
     * 共同的前提都是「上一轮写完暂存、还没记进度就被杀了」：暂存里有文件、
     * 进度里没有记录。区别只在于这一轮**因为什么原因**提前返回。不管是哪一种，
     * 只要那行还在旧文件里，暂存副本被上层确认删除之后就会再搬一遍。
     */

    /** 把进度文件写成一份「认不出来」的东西：读出来是 Unreadable。 */
    private fun corruptJournal() {
        File(root, LegacyProgressJournal.FILE_NAME)
            .writeText("这不是进度文件\n随便一行\tx\n", Charsets.UTF_8)
    }

    /** 把进度文件写成 V2.18.2 的 v1 格式（没有尾部校验）。 */
    private fun writeV1Journal(vararg records: Pair<String, LegacyProgressJournal.State>) {
        val body = buildString {
            append(LegacyProgressJournal.HEADER_V1).append('\n')
            for ((id, state) in records) {
                append(id).append('\t').append(state.token).append("\t1764490000000\n")
            }
        }
        File(root, LegacyProgressJournal.FILE_NAME).writeText(body, Charsets.UTF_8)
    }

    @Test
    fun `进度文件不可读：暂存里的旧迁移副本不得交给上层`() {
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_progress_unreadable", result.error)
        assertTrue(result.halted)
        assertEquals(
            "进度说不清，就证明不了 A 记过进度；它还在旧文件里，交出去就会被再搬一遍",
            setOf(idA),
            result.unproven,
        )
        assertTrue("副本必须留在暂存里", File(pendingDir, "$idA.nentry").exists())
        assertTrue("旧文件一个字节都不动", legacyFile.exists())
    }

    @Test
    fun `进度被截断且有一行没有文件证据：整批停下，有证据的那条也不放行`() {
        prepare("A", "B")
        // A：上一轮写进暂存**并且**记了进度（正常的待收取状态）。
        // B：**没有**任何文件证据——可能从没搬过，也可能搬完、写库、确认删除了。
        val idA = seedUnrecordedPending(0, "A")
        journal.mark(idA, LegacyProgressJournal.State.Migrated)
        truncateJournalFooter()

        val result = migrator().run()

        assertEquals("legacy_progress_truncated", result.error)
        assertTrue("B 说不清，整批都不能继续", result.halted)
        assertEquals(
            "截断之后「读出来的 ID」不再是证据：A 的记录同样不能放行它的副本",
            setOf(idA),
            result.unproven,
        )
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `v1 进度里读到的记录不能当证据：副本仍要挡住`() {
        // A 有副本；B 一行文件证据都没有（可能已经写库并确认删除）。
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        // v1 没有尾部，结构上无法证明没被动过；里面写着 A 也不算证据。
        writeV1Journal(idA to LegacyProgressJournal.State.Migrated)

        val result = migrator().run()

        assertEquals("legacy_progress_unverified", result.error)
        assertTrue(result.halted)
        assertEquals(
            "v1 里写着的那条同样不能当证据",
            setOf(idA),
            result.unproven,
        )
    }

    @Test
    fun `旧文件读不出来：保守挡住暂存里的旧迁移副本`() {
        prepare("A")
        val idA = seedUnrecordedPending(0, "A")

        // 读不出来就连「哪一行对应哪个 entryId」都算不了，只能按"凡是旧迁移
        // 留下来的、又没有进度记录的，一律挡住"处理。
        val result = migrator(readLegacyOverride = { throw IOException("读不了") }).run()

        assertEquals("legacy_read_failed", result.error)
        assertEquals(setOf(idA), result.unproven)
        assertTrue(legacyFile.exists())
    }

    @Test
    fun `迁移中途提前返回：还没扫到的旧副本也要挡住`() {
        prepare("A", "B", "C")
        // A 在上一轮已经搬完、被上层写库并确认删除：只有进度记录，没有副本。
        // 这不是"首次迁移"，所以本轮走增量，而不是按文件重建。
        assertTrue(journal.mark(entryIdOf(0, "A"), LegacyProgressJournal.State.Migrated))
        val idA = entryIdOf(0, "A")
        val idC = seedUnrecordedPending(2, "C")
        // B 这一行这次读不出来，迁移停在 B —— C 根本还没扫到。
        val result = migrator(codec = FakeCodec(retryLines = setOf("B"))).run()

        assertEquals("legacy_retry_later", result.error)
        assertEquals(
            "A 本轮已记好进度，C 是上一轮留下的、还没记进度的那条",
            setOf(idC),
            result.unproven,
        )
        assertFalse("A 已经搬好了，不该被误挡", result.unproven.contains(idA))
        assertTrue(File(pendingDir, "$idC.nentry").exists())
    }

    @Test
    fun `暂存满了提前返回：还没扫到的旧副本也要挡住`() {
        prepare("A", "B", "C")
        // B 上一轮已迁移并确认删除，进度里留着记录：这一批不是首次迁移。
        assertTrue(journal.mark(entryIdOf(1, "B"), LegacyProgressJournal.State.Migrated))
        val idC = seedUnrecordedPending(2, "C")

        // 上限 1 条、已经占着 C 那一条：第一行就写不进去。
        val result = migrator(maxEntries = 1).run()

        assertEquals("spool_full", result.error)
        assertEquals(setOf(idC), result.unproven)
    }

    @Test
    fun `与旧迁移无关的新条目不受影响`() {
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        // 正常收取写进来的条目：ID 是「毫秒_序」，不带 mig_ 前缀。
        val fresh = "0000000000001_000001"
        File(pendingDir, "$fresh.nentry").writeText("新通知", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("只挡旧迁移留下的那条", setOf(idA), result.unproven)
        assertFalse(
            "新条目跟旧队列的进度无关，不许被牵连",
            result.unproven.contains(fresh),
        )
    }

    @Test
    fun `旧文件已经不在：不该挡住任何条目`() {
        prepare("A")
        val idA = seedUnrecordedPending(0, "A")
        // 全部搬完、旧文件删掉之后，进度也会被清掉；此时暂存里剩下的 mig_ 条目
        // 已经没有「再搬一遍」的可能，再挡就是白白不给用户。
        legacyFile.delete()

        val result = migrator().run()

        assertNull(result.error)
        assertTrue("没有旧文件就没有重复风险", result.unproven.isEmpty())
        assertTrue(File(pendingDir, "$idA.nentry").exists())
    }

    @Test
    fun `进度长期不可读：多轮都挡住，删掉坏进度也不等于恢复`() {
        prepare("A", "B")
        // 先让这一批正常搬完并写出进度（同时留下「开始过」标记）。
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        // A 被写库并确认删除；B 的副本还在暂存里。
        File(pendingDir, "${entryIdOf(0, "A")}.nentry").delete()
        assertEquals("B 还在", 1, pendingNames().size)
        // 随后进度坏掉：认不出这是什么文件。
        corruptJournal()

        repeat(3) {
            val round = migrator().run()
            assertEquals("legacy_progress_unreadable", round.error)
            assertTrue("每一轮都要如实报「已停住」", round.halted)
            assertEquals(
                "B 的副本证明不了记过进度，只能挡着",
                setOf(entryIdOf(1, "B")),
                round.unproven,
            )
            assertTrue(File(pendingDir, "${entryIdOf(1, "B")}.nentry").exists())
        }
        assertEquals("旧文件一直没动", "A\nB", legacyFile.readText(Charsets.UTF_8))

        // 把坏进度删掉：从文件层面看，这跟"首次迁移"一模一样。
        // 但 A 一行文件证据都没有——它早就写库并确认删除了。
        // 所以这不是恢复，是回到同一处不确定：仍然停、仍然一条都不搬。
        deleteJournal()
        val afterDelete = migrator().run()

        assertEquals("legacy_progress_lost", afterDelete.error)
        assertTrue("证据不足时必须保持暂停", afterDelete.halted)
        assertEquals("不能借「清进度」把 A 重搬一遍", 1, pendingNames().size)
        assertEquals("暂存里那一条原样不动", listOf("B"), pendingTexts())
        assertTrue("旧文件原样保留", legacyFile.exists())
    }

    // ------------------------------------- V2.18.6：进度记录的可信性

    private fun journalFile(): File = File(root, LegacyProgressJournal.FILE_NAME)

    private fun deleteJournal() {
        journalFile().delete()
    }

    /** 手写一份**合法**的 v2 进度：尾部条数与校验和都算对。 */
    private fun writeV2Journal(vararg records: Pair<String, LegacyProgressJournal.State>) {
        val body = StringBuilder()
        for ((id, state) in records) {
            body.append(id).append('\t').append(state.token).append("\t1764490000000\n")
        }
        val text = StringBuilder()
            .append(LegacyProgressJournal.HEADER_V2).append('\n')
            .append(body)
            .append(LegacyProgressJournal.FOOTER_PREFIX).append('\t')
            .append(records.size).append('\t')
            .append(SpoolRules.fnv1a32(body.toString())).append('\n')
            .toString()
        journalFile().writeText(text, Charsets.UTF_8)
    }

    /** 把记录里的某个 ID 换成另一个**合法** ID，保留旧尾部（模拟"内容被动过"）。 */
    private fun swapJournalId(from: String, to: String) {
        val file = journalFile()
        val text = file.readText(Charsets.UTF_8)
        require(text.contains(from)) { "进度里没有 $from" }
        file.writeText(text.replace(from, to), Charsets.UTF_8)
    }

    /**
     * 验收意见里的第一条：**把记录里的 ID 换成另一条真实存在的合法 `mig_` ID**，
     * 保留旧校验和。
     *
     * 这时文件仍然"能解析"、条数也仍然对得上，只有校验和能发现内容变了。
     * 旧实现正是拿"解析出来的 ID"当证据，于是会放行一条其实没记过进度的副本。
     */
    @Test
    fun `进度里的 ID 被换成另一条合法 ID：该副本不得被放行`() {
        prepare("A", "B")
        val idA = entryIdOf(0, "A")
        // B 是上一轮"写完暂存、还没记进度就被杀"留下的副本。
        val idB = seedUnrecordedPending(1, "B")
        // A 已经迁移并记了进度：这份进度本身合法、可信。
        writeV2Journal(idA to LegacyProgressJournal.State.Migrated)
        // 把记录里的 A 换成 B —— B 确实是一条合法且真实存在的 mig_ ID。
        swapJournalId(idA, idB)

        val result = migrator().run()

        assertEquals("legacy_progress_truncated", result.error)
        assertTrue("校验和对不上就是证明不了", result.halted)
        assertEquals(
            "记录内容被动过，解析出来的 ID 不代表当初写下的事实",
            setOf(idB),
            result.unproven,
        )
        assertTrue("副本必须留在暂存里", File(pendingDir, "$idB.nentry").exists())
        assertTrue("旧文件一个字节都不动", legacyFile.exists())
    }

    @Test
    fun `空进度文件：不放行任何旧副本`() {
        // B 一行文件证据都没有：它可能已经写库并被确认删除，所以整批不能继续。
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        journalFile().writeText("", Charsets.UTF_8)

        val result = migrator().run()

        assertEquals("legacy_progress_unreadable", result.error)
        assertTrue(result.halted)
        assertEquals(setOf(idA), result.unproven)
    }

    @Test
    fun `尾部条数不符：不放行任何旧副本`() {
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        // 写一份条数对不上的进度：记录 1 条，尾部却写 2。
        val body = idA + "\tmigrated\t1764490000000\n"
        journalFile().writeText(
            LegacyProgressJournal.HEADER_V2 + "\n" + body +
                LegacyProgressJournal.FOOTER_PREFIX + "\t2\t" +
                SpoolRules.fnv1a32(body) + "\n",
            Charsets.UTF_8,
        )

        val result = migrator().run()

        assertEquals("legacy_progress_truncated", result.error)
        assertEquals(setOf(idA), result.unproven)
    }

    @Test
    fun `尾部缺失：不放行任何旧副本`() {
        prepare("A", "B")
        val idA = seedUnrecordedPending(0, "A")
        journalFile().writeText(
            LegacyProgressJournal.HEADER_V2 + "\n" +
                idA + "\tmigrated\t1764490000000\n",
            Charsets.UTF_8,
        )

        val result = migrator().run()

        assertEquals("legacy_progress_truncated", result.error)
        assertEquals(setOf(idA), result.unproven)
    }

    @Test
    fun `提前返回时多个未证明副本都要挡住，新通知不受影响`() {
        prepare("A", "B", "C", "D")
        // 三份副本内容都核对不上：它们是真的"证明不了"，不是"还没核对"。
        val idB = seedUnrecordedPending(1, "B", "半份")
        val idC = seedUnrecordedPending(2, "C", "别的内容")
        val idD = seedUnrecordedPending(3, "D", "")
        val fresh = "0000000000002_000001"
        File(pendingDir, "$fresh.nentry").writeText("新通知", Charsets.UTF_8)
        // 进度完整但为空：迁移可以继续（这不是"不可信"那条路径）。
        writeV2Journal()

        // 第一行 A 这次读不出来：迁移在扫到 C、D 之前就返回了。
        val result = migrator(codec = FakeCodec(retryLines = setOf("A"))).run()

        assertEquals("legacy_retry_later", result.error)
        assertEquals(
            "还没扫到的副本同样证明不了，必须一起挡住",
            setOf(idB, idC, idD),
            result.unproven,
        )
        assertFalse("新通知与旧队列的进度无关，不许被牵连", result.unproven.contains(fresh))
    }

    @Test
    fun `部分旧行已确认删除后进度损坏：多轮重试不重搬也不删旧文件`() {
        prepare("A", "B", "C")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        assertEquals(3, pendingNames().size)

        // A 被写库并确认删除；B、C 还在暂存里等着。
        File(pendingDir, "${entryIdOf(0, "A")}.nentry").delete()
        truncateJournalFooter()

        repeat(3) {
            val round = migrator().run()
            assertEquals("legacy_progress_truncated", round.error)
            assertTrue(round.halted)
            assertEquals("A 没有任何文件证据，重搬就会多一条", 2, pendingNames().size)
            assertTrue("旧文件必须原样保留", legacyFile.exists())
            assertEquals("旧文件内容不能动", "A\nB\nC", legacyFile.readText(Charsets.UTF_8))
        }
    }

    @Test
    fun `旧文件路径被目录占住：不能当成不存在，也不放行副本`() {
        prepare("A")
        val idA = seedUnrecordedPending(0, "A")
        legacyFile.delete()
        legacyFile.mkdirs()

        val result = migrator().run()

        assertEquals("legacy_presence_unknown", result.error)
        assertTrue("说不清旧数据在不在，就只能停", result.halted)
        assertEquals(setOf(idA), result.unproven)
        assertTrue("目录不能被当成「旧文件已删」顺手清掉进度", legacyFile.isDirectory)
    }

    @Test
    fun `进度损坏但每行都还留着副本：按文件重建进度，不重搬也不丢内容`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        assertEquals(2, pendingNames().size)
        corruptJournal()

        val result = migrator().run()

        assertNull("每一行都有副本 ⟺ 没有一行走过确认删除，可以安全重建", result.error)
        assertTrue(result.unproven.isEmpty())
        assertEquals("一条都不重搬", 2, pendingNames().size)
        assertEquals(listOf("A", "B"), pendingTexts())
        assertFalse("全部有归宿，旧文件可以删了", legacyFile.exists())
        assertFalse("进度一起清掉", journal.isPresent())
    }

    @Test
    fun `进度可信时正常放行：没有被挡的条目`() {
        prepare("A")
        val idA = seedUnrecordedPending(0, "A")
        writeV2Journal(idA to LegacyProgressJournal.State.Migrated)

        val result = migrator().run()

        assertNull(result.error)
        assertTrue("有可信记录就不该挡", result.unproven.isEmpty())
    }

    // ------------------------------ V2.18.7：副本"存在"不等于"可用"

    /**
     * 这一组针对验收点出的第一条：`rebuildProgressFromFiles` 只判断
     * `File.isFile`，于是**同名文件存在**就被当成"这一行有归宿"。
     *
     * 只要那个文件是空的、半份的、或者根本不是这一行的内容，重建出来的进度
     * 就是假的：它会让 [LegacySpoolMigrator] 认为每一行都搬完了，然后把
     * `spool.bin`——唯一还完好的旧内容——删掉。副本随后被当坏条目隔离，
     * 用户的消息就真的没了。
     *
     * 所以先有这一组"必须停下来"的断言，再去改判据。
     */

    private fun copyFile(index: Int, line: String): File =
        File(pendingDir, "${entryIdOf(index, line)}.nentry")

    private fun quarantineFile(index: Int, line: String): File =
        File(badDir, "${entryIdOf(index, line)}${LegacySpoolMigrator.LEGACY_QUARANTINE_SUFFIX}")

    @Test
    fun `副本是空文件时不得按文件重建进度，更不得删旧文件`() {
        prepare("A", "B")
        // 两行都正常搬过；先让旧文件删不掉，进度与副本都留下来。
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        assertEquals(2, pendingNames().size)
        // 随后 A 的副本被写空，进度也坏了。
        copyFile(0, "A").writeText("", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("空文件证明不了完整，不能当证据", "legacy_rebuild_unproven", result.error)
        assertTrue("证明不了就只能停", result.halted)
        assertTrue("旧文件是唯一完好的内容，一个字节都不能删", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
        assertEquals("空副本仍留在原地，不替它做决定", 2, pendingNames().size)
        assertTrue("副本没有被重写", copyFile(0, "A").readText(Charsets.UTF_8).isEmpty())
    }

    @Test
    fun `副本只有半份内容时同样不算证据`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        copyFile(0, "A").writeText("A".dropLast(1) + "半", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue(result.halted)
        assertTrue("不能因为存在同名文件就删掉唯一完好的旧内容", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `一行副本完好、另一行副本为空：整批都不重建`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        copyFile(1, "B").writeText("", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue(result.halted)
        assertTrue("B 证明不了，整批就不能继续", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `隔离文件内容与对应旧行不一致时不算证据`() {
        prepare("坏的", "B")
        assertEquals(
            0,
            migrator(
                codec = FakeCodec(corruptLines = setOf("坏的")),
                deleteOverride = { false },
            ).run().pending,
        )
        // 隔离文件被换成了别的内容（不是这一行的原文）。
        quarantineFile(0, "坏的").writeText("另一段内容", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue(result.halted)
        assertTrue("旧文件必须留着", legacyFile.exists())
        assertEquals("坏的\nB", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `同名空副本不能当成已搬过，按旧行重写`() {
        prepare("A", "B")
        // A 记过进度；B 的位置上有一份空副本（上次写到一半掉电）。
        // 进度里没有 B，所以这里要走"核对 → 不合格 → 按旧行重写"。
        val idA = seedUnrecordedPending(0, "A")
        assertTrue(journal.mark(idA, LegacyProgressJournal.State.Migrated))
        // B 的位置上有一份空副本（上次写到一半掉电），进度里没有它。
        copyFile(1, "B").writeText("", Charsets.UTF_8)

        val result = migrator().run()

        assertNull(result.error)
        assertEquals("空副本要按旧行重写，而不是当成已搬", listOf("A", "B"), pendingTexts())
        assertFalse(legacyFile.exists())
        assertTrue(result.unproven.isEmpty())
    }

    @Test
    fun `副本内容是另一行的：不算证据`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        // A 的副本被换成了 B 的内容：是一份完整、能解开的东西，但不是这一条。
        copyFile(0, "A").writeText("B", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue(result.halted)
        assertTrue("内容对不上就不是归宿，旧文件不能删", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `能解开、ID 也对得上、正文却是另一版：不能当归宿，旧队列不删`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        // 文件名（= entryId）没动，密文也仍然是完整可解的，只有正文被换掉。
        // 这一档 V2.18.7 的生产实现会判 Intact（它只比 entryId），
        // 于是重建"成功"、旧队列被删——这条用例守的是编排层不能接受这种证明。
        copyFile(0, "A").writeText("A 的另一版正文", Charsets.UTF_8)
        corruptJournal()

        val result = migrator().run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue("正文对不上就证明不了这一行搬过", result.halted)
        assertTrue("旧队列是唯一完好的那份，不许删", legacyFile.exists())
        assertEquals("A\nB", legacyFile.readText(Charsets.UTF_8))
        assertTrue(
            "副本本身也要留着，人工还能拿来比对",
            copyFile(0, "A").exists(),
        )
    }

    /**
     * 旧行明文前面带空白（`"\n  {"`）——合法 JSON，旧版本一直读得出来。
     *
     * 补 `entryId` 用的是文本级插入，空白要原样留着，数字原文也不能动；
     * 这一条如果被当成"读不出来"，正常的旧行就会卡住不搬。
     */
    @Test
    fun `旧行明文前有空白：照样迁移，数字原文一个字不动`() {
        val line = """{"title":"开会","ts":1759400000123}"""
        prepare(line)

        val result = migrator(codec = LiteralCodec(prefix = "\n  ")).run()

        assertNull("能读的旧行不该被挡住", result.error)
        val id = entryIdOf(0, line)
        assertEquals(
            "\n  {\"entryId\":\"$id\",\"title\":\"开会\",\"ts\":1759400000123}",
            File(pendingDir, "$id.nentry").readText(Charsets.UTF_8),
        )
        assertFalse("搬完才删旧文件", legacyFile.exists())
    }

    /**
     * 系统 `org.json` 读得出来、当前阅读器读不全的旧行（尾部还有内容）。
     *
     * 这一档**不是损坏**：旧版本能读，隔离会把内容从队列里挪走。必须原样留着，
     * 并单独报告，而不是混进 `legacy_retry_later`（那句"下一轮再试"不成立，
     * 因为阅读器不会因为时间过去就支持这种写法）。
     */
    @Test
    fun `旧行的写法当前阅读器读不全：不隔离、不删旧队列，单独报告`() {
        val line = """{"title":"开会"} 尾巴"""
        prepare(line)

        val result = migrator(codec = LiteralCodec()).run()

        assertEquals("legacy_content_unsupported", result.error)
        assertTrue("当前版本处理不了这一行，后续迁移要标为暂停", result.halted)
        assertEquals("不是损坏，不能算隔离", 0, result.quarantined)
        assertFalse("隔离目录里不能出现这一行", quarantineFile(0, line).exists())
        assertTrue("旧队列必须原样留着", legacyFile.exists())
        assertEquals(line, legacyFile.readText(Charsets.UTF_8))
        assertTrue("也不许顺手写副本", pendingNames().isEmpty())
    }

    /**
     * 前一行正常搬好、后一行读不全、同批还有一条**与旧队列无关**的新通知。
     *
     * 这一条盯的是「暂停」的边界（V2.18.9）：
     *
     * - 后一行读不全 → 后续迁移暂停（`halted`），旧队列不删、不隔离；
     * - **暂停前搬好的那一行不能被撤回**：副本还在、进度可信，所以不在
     *   `unproven` 里，照常交给上层写库并确认删除；
     * - 同批的新通知本来就不属于这张旧表，不能被连坐挡住；
     * - `pending` 只数剩下的行，不能把已搬好的也算进去。
     */
    @Test
    fun `前一行成功、后一行不支持、同批有新通知：只暂停后续，已搬好的照常交出去`() {
        val first = """{"title":"开会","ts":1759400000123}"""
        val second = """{"title":"下班"} 尾巴"""
        prepare(first, second)
        // 同批到的一条新通知：正常收取的条目，ID 不带 mig_ 前缀。
        val fresh = "1700000000000_000001"
        File(pendingDir, "$fresh.nentry").writeText("新通知", Charsets.UTF_8)

        val result = migrator(codec = LiteralCodec()).run()

        assertEquals("legacy_content_unsupported", result.error)
        assertTrue("处理不了的这一行会让后续迁移暂停", result.halted)
        assertEquals("只剩后面那一行没搬", 1, result.pending)
        assertTrue("暂停前搬好的行必须留着，不能撤回", copyFile(0, first).isFile)
        assertFalse("读不全的行不许写副本", copyFile(1, second).exists())
        assertEquals(
            "旧队列两行都原样留着",
            "$first\n$second",
            legacyFile.readText(Charsets.UTF_8),
        )
        assertTrue("这不是坏内容，不许隔离", badDir.listFiles()!!.isEmpty())
        assertEquals(
            "已搬好的一行有可信进度，不该被挡住",
            emptySet<String>(),
            result.unproven,
        )
        assertEquals(
            "同批的新通知不受影响",
            "新通知",
            File(pendingDir, "$fresh.nentry").readText(Charsets.UTF_8),
        )
    }

    /** 同一种旧行，但进度不可信：重建走不通时同样不能删、不能隔离。 */
    @Test
    fun `进度不可信时遇到读不全的旧行：不重建、不删，旧队列与副本都留着`() {
        val line = """{"title":"开会"} 尾巴"""
        prepare(line)
        val id = entryIdOf(0, line)
        val copy = """{"entryId":"$id","title":"开会"}"""
        File(pendingDir, "$id.nentry").writeText(copy, Charsets.UTF_8)
        corruptJournal()

        val result = migrator(codec = LiteralCodec()).run()

        assertEquals("legacy_content_unsupported", result.error)
        assertTrue("进度重建不了，只能停", result.halted)
        assertEquals("旧队列一个字都不能动", line, legacyFile.readText(Charsets.UTF_8))
        assertEquals("副本也要留着", copy, File(pendingDir, "$id.nentry").readText(Charsets.UTF_8))
        assertTrue("这一档不是坏内容", badDir.listFiles()!!.isEmpty())
    }

    /**
     * 旧行里的高精度数字 vs 副本里已经被舍入的数字。
     *
     * 这不是拼出来的组合：V2.18.8 及更早的 `decode()` 走
     * `JSONObject(明文).put("entryId", id).toString()`，Android 的系统 `org.json`
     * 一解析就把 `0.1000000000000000001` 变成 `0.1`，于是**当时写下的副本**
     * 天生是舍入过的。JVM 的 `org.json` 保留精度，复现不了那次舍入，所以这里
     * 直接把"副本已被舍入"写成输入；解析那一步由设备探针覆盖。
     *
     * 期望：证明不了是同一条 → 暂停，旧队列与副本都原样留着。
     */
    @Test
    fun `旧行保留高精度数字、历史副本已被舍入：暂停迁移，旧队列与副本都留着`() {
        val line = """{"title":"开会","score":0.1000000000000000001}"""
        prepare(line)
        val id = entryIdOf(0, line)
        // 旧版本写下的那一份：内容确实是这一条，但数字在写入时已经被舍入。
        val worn = """{"entryId":"$id","title":"开会","score":0.1}"""
        File(pendingDir, "$id.nentry").writeText(worn, Charsets.UTF_8)
        // 进度不可信：读不出来 → 走"按文件重建"，逐个核对副本。
        corruptJournal()

        val codec = LiteralCodec()
        val result = migrator(codec = codec).run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue("证明不了就不做决定", result.halted)
        assertEquals("旧队列一个字都不能动", line, legacyFile.readText(Charsets.UTF_8))
        assertEquals(
            "副本也要留着，人工还能比对这两份",
            worn,
            copyFile(0, line).readText(Charsets.UTF_8),
        )
        assertEquals("不许顺手再写一份副本", listOf(id), pendingNames())
        assertTrue("这一档是「说不清」，不是坏内容，不进隔离", badDir.listFiles()!!.isEmpty())
        assertEquals(
            "交给比较的期望值必须是旧行原文：数字一个字都没被改写",
            """{"entryId":"$id","title":"开会","score":0.1000000000000000001}""",
            codec.decoded[id],
        )
    }

    @Test
    fun `旧行解不开时，副本再完整也不能算归宿`() {
        prepare("A")
        // 副本内容与旧行一字不差，看起来毫无问题。
        seedUnrecordedPending(0, "A")
        corruptJournal()

        // 但旧行这一轮确定解不开：没有"期望正文"可比，凭什么说副本是这一条？
        val result = migrator(codec = FakeCodec(corruptLines = setOf("A"))).run()

        assertEquals("legacy_rebuild_unproven", result.error)
        assertTrue(result.halted)
        assertTrue("说不清就不能动旧文件", legacyFile.exists())
        assertEquals("A", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `一干二净：没有进度、没有标记、也没有副本，才按首次迁移`() {
        prepare("A")
        // 什么都没跑过：这才是真正的首次迁移。
        val result = migrator().run()

        assertEquals(null, result.error)
        assertEquals(1, pendingNames().size)
        assertFalse("首次迁移搬完才删旧文件", legacyFile.exists())
    }

    @Test
    fun `旧行这一轮读不出来：报可重试，不当成证明不了`() {
        prepare("A")
        seedUnrecordedPending(0, "A")
        corruptJournal()

        val result = migrator(codec = FakeCodec(retryLines = setOf("A"))).run()

        assertEquals(
            "读不出来是临时的，原因码不能让人以为要去处理密钥",
            "legacy_retry_later",
            result.error,
        )
        assertFalse("这一档不是「永远停住」，不该置 halted", result.halted)
        assertTrue("下一轮还要用它核对，必须原样留着", legacyFile.exists())
        assertEquals("A", legacyFile.readText(Charsets.UTF_8))
    }

    @Test
    fun `核对副本时密钥不可用：保留并报告，不重建也不删`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        corruptJournal()

        val result = migrator(codec = FakeCodec(keyAvailable = false)).run()

        assertEquals("keystore_unavailable", result.error)
        assertFalse("密钥只是暂时取不到，不能报成永远停住", result.halted)
        assertTrue("核对不了就不做决定", legacyFile.exists())
        assertEquals(2, pendingNames().size)
    }

    /**
     * 从**重建决策**一路走到**读出来并确认删除**，用真实文件跑一遍。
     *
     * 只测"重建成功、旧文件被删"是不够的：如果重建出来的记录与暂存里的条目
     * 对不上，下一轮读的时候会读不出、或者读出来是别的行，用户照样看不到。
     */
    @Test
    fun `按文件重建之后：副本读得出来、能确认删除，不会重搬`() {
        prepare("A", "B")
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        corruptJournal()

        val rebuilt = migrator().run()

        assertNull("每一行都有核对通过的副本，可以重建", rebuilt.error)
        assertTrue("重建成功就不该挡任何副本", rebuilt.unproven.isEmpty())
        assertFalse("全部有归宿，旧文件可以删了", legacyFile.exists())

        // 生产里这一步是 NotificationSpool.decodeEntry（Keystore）；这里用
        // 同一套"内容必须对应这一行"的判据，读的是迁移真的写下去的那些文件。
        val report = SpoolDrainLoop(pendingDir, badDir) { text, id ->
            if (expectedCopies[id] == text) {
                SpoolDrainLoop.Decoded.Ok(mapOf("entryId" to id, "text" to text))
            } else {
                SpoolDrainLoop.Decoded.Corrupt
            }
        }.run(rebuilt.unproven)

        assertEquals("两条都能读出来", 2, report.items.size)
        assertEquals("不许有读坏的", 0, report.corrupt)
        assertEquals(setOf("A", "B"), report.items.map { it["text"] }.toSet())

        // Dart 侧写库成功 → 逐条确认删除。
        for (item in report.items) {
            assertTrue(File(pendingDir, "${item["entryId"]}.nentry").delete())
        }
        assertTrue(pendingNames().isEmpty())

        // 再跑一轮：旧文件没了、暂存空了，干净结束，不会重搬任何一行。
        val again = migrator().run()
        assertNull(again.error)
        assertTrue(again.unproven.isEmpty())
        assertTrue(pendingNames().isEmpty())
    }

    // ------------------------------------- V2.18.7：标记的失败与中断

    @Test
    fun `标记写不进去时迁移整轮停下，不留半条副本`() {
        prepare("A")
        // 用同名目录占住标记路径：标记永远建不出来。
        File(root, LegacyProgressJournal.MARKER_FILE_NAME).mkdirs()

        val result = migrator().run()

        assertEquals("legacy_progress_unwritable", result.error)
        assertTrue("连「开始过」都记不下，就不能说这一轮搬完了", result.halted)
        assertTrue("撤销成功，暂存里不留悬空副本", result.unproven.isEmpty())
        assertTrue(pendingNames().isEmpty())
        assertTrue("旧文件一行都不能删", legacyFile.exists())
        assertFalse("进度也不该留下", journal.isPresent())
    }

    @Test
    fun `标记在而进度丢了：即使副本已确认删除也不重搬`() {
        prepare("A", "B")
        // 正常搬完、记了进度、也落了标记。
        assertEquals(0, migrator(deleteOverride = { false }).run().pending)
        // A 被写库并确认删除；随后进度文件丢了，标记还在。
        File(pendingDir, "${entryIdOf(0, "A")}.nentry").delete()
        journalFile().delete()

        val result = migrator().run()

        assertEquals("legacy_progress_lost", result.error)
        assertTrue("说不清 A 收过没有，只能停", result.halted)
        assertEquals("A 绝不能重搬", 1, pendingNames().size)
        assertEquals("剩下的那条也没被动过", listOf("B"), pendingTexts())
        assertTrue("旧文件原样保留", legacyFile.exists())
    }

    // ------------------------------------------------------------ 测试替身

    /**
     * 与生产同口径的"明文编解码"，只去掉 AES-GCM。
     *
     * 生产 `decode` 是"解密 → 文本级补 `entryId`"，`verifyCopy` 是"解密 →
     * 用 [SpoolContent.same] 比正文"。这里直接调同样两个函数，所以走的是
     * **真的判据**，而不是 [FakeCodec] 那种逐字节相等的替身。
     */
    private inner class LiteralCodec(
        /** 解密出来的明文前缀：模拟"旧行原文前后带空白"这种真实写法。 */
        private val prefix: String = "",
    ) : LegacySpoolMigrator.Codec {

        /** `decode` 交出去的期望明文：用来确认数字原文没被改写。 */
        val decoded = LinkedHashMap<String, String>()

        override fun decode(line: String, entryId: String): LegacySpoolMigrator.Decoded =
            when (val prepared = SpoolContent.prepare(prefix + line, entryId)) {
                is SpoolContent.Prepared.Ok -> {
                    decoded[entryId] = prepared.text
                    LegacySpoolMigrator.Decoded.Ok(prepared.text.toByteArray(Charsets.UTF_8))
                }

                SpoolContent.Prepared.Corrupt -> LegacySpoolMigrator.Decoded.Corrupt

                SpoolContent.Prepared.Unsupported -> LegacySpoolMigrator.Decoded.Unsupported
            }

        override fun encode(plain: ByteArray): ByteArray = plain

        override fun verifyCopy(
            entryId: String,
            payload: ByteArray,
            expected: ByteArray,
        ): LegacySpoolMigrator.CopyCheck =
            if (SpoolContent.same(payload, expected)) {
                LegacySpoolMigrator.CopyCheck.Intact
            } else {
                LegacySpoolMigrator.CopyCheck.Mismatch
            }
    }

    /**
     * 明文编解码：只验证编排，不碰 Keystore。
     *
     * 真实实现里 `encode` 是「AES-GCM + Base64」，这里原样返回明文——
     * 编排代码不知道区别（它只把字节写进文件）。
     *
     * [verifyCopy] 是"核对"这一步的替身：生产靠 GCM 认证标签 + JSON 里的
     * `entryId`，这里靠"内容必须等于这一行的明文"。两边判的是同一件事：
     * **这份文件完整吗？它确实属于这一条吗？**
     */
    private inner class FakeCodec(
        var keyAvailable: Boolean = true,
        var corruptLines: Set<String> = emptySet(),
        var retryLines: Set<String> = emptySet(),
        /** 解到这些行时密钥"正好"不可用：用来测「前面隔离、后面整批停」。 */
        var keyUnavailableLines: Set<String> = emptySet(),
        /** 让核对一律返回"现在核对不了"：模拟密钥在核对阶段不可用。 */
        var verifyUnavailable: Boolean = false,
    ) : LegacySpoolMigrator.Codec {

        override fun decode(line: String, entryId: String): LegacySpoolMigrator.Decoded {
            if (!keyAvailable || line in keyUnavailableLines) {
                return LegacySpoolMigrator.Decoded.KeyUnavailable
            }
            if (line in corruptLines) {
                return LegacySpoolMigrator.Decoded.Corrupt
            }
            if (line in retryLines) {
                return LegacySpoolMigrator.Decoded.Retry
            }
            // 明文里带上 entryId，和生产实现一样（生产塞进 JSON）。
            return LegacySpoolMigrator.Decoded.Ok(line.toByteArray(Charsets.UTF_8))
        }

        override fun encode(plain: ByteArray): ByteArray? =
            if (keyAvailable) plain else null

        override fun verifyCopy(
            entryId: String,
            payload: ByteArray,
            expected: ByteArray,
        ): LegacySpoolMigrator.CopyCheck {
            if (verifyUnavailable || !keyAvailable) {
                return LegacySpoolMigrator.CopyCheck.Unavailable
            }
            val text = try {
                String(payload, Charsets.UTF_8)
            } catch (_: Exception) {
                return LegacySpoolMigrator.CopyCheck.Mismatch
            }
            // 生产实现拿"旧行解出来的明文"当期望值（V2.18.8 起比正文，
            // 不再只比 entryId）。替身照同一个口径：内容必须逐字节等于它。
            // `expectedCopies` 只在测试想构造"生产会判 Intact、按内容不该判
            // Intact"的场景时覆盖期望值。
            val want = expectedCopies[entryId] ?: String(expected, Charsets.UTF_8)
            return if (text == want) {
                LegacySpoolMigrator.CopyCheck.Intact
            } else {
                LegacySpoolMigrator.CopyCheck.Mismatch
            }
        }
    }
}
