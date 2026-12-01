package cn.edu.cumt.taskflow

import java.io.File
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

    private fun prepare(vararg lines: String) {
        root = temp.newFolder("spool")
        pendingDir = File(root, "pending").apply { mkdirs() }
        badDir = File(root, "bad").apply { mkdirs() }
        legacyFile = File(root, "spool.bin")
        legacyFile.writeText(lines.joinToString("\n"), Charsets.UTF_8)
        journal = LegacyProgressJournal(File(root, LegacyProgressJournal.FILE_NAME))
    }

    private fun migrator(
        codec: LegacySpoolMigrator.Codec = FakeCodec(),
        maxLineBytes: Int = SpoolRules.MAX_LINE_BYTES,
        maxEntries: Int = SpoolRules.MAX_ENTRIES,
        maxSpoolBytes: Long = SpoolRules.MAX_SPOOL_BYTES,
        deleteOverride: (() -> Boolean)? = null,
        deleteEntryOverride: ((File) -> Boolean)? = null,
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
    fun `暂存已写入但进度没记：靠文件证据补进度，不重复搬`() {
        prepare("A", "B")
        // 模拟「写成功了、记进度前被杀」：B 的目标文件在，进度里却没有它。
        val bId = entryIdOf(1, "B")
        File(pendingDir, "$bId.nentry").writeText("上一次写进去的内容", Charsets.UTF_8)

        // 先让旧文件删不掉，这样进度文件会留下来，能直接看它补了什么。
        val first = migrator(deleteOverride = { false }).run()

        assertEquals(0, first.pending)
        assertEquals("legacy_delete_failed", first.error)
        assertEquals("B 不该被重写一遍", "上一次写进去的内容", File(pendingDir, "$bId.nentry").readText())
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
    private fun seedUnrecordedPending(index: Int, line: String): String {
        val id = entryIdOf(index, line)
        File(pendingDir, "$id.nentry").writeText(line, Charsets.UTF_8)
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
        blockJournalWrites()
        assertEquals(setOf(idA), migrator().run().unproven)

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

    // ------------------------------------------------------------ 测试替身

    /**
     * 明文编解码：只验证编排，不碰 Keystore。
     *
     * 真实实现里 `encode` 是「AES-GCM + Base64」，这里原样返回明文——
     * 编排代码不知道区别（它只把字节写进文件）。
     */
    private class FakeCodec(
        var keyAvailable: Boolean = true,
        var corruptLines: Set<String> = emptySet(),
        var retryLines: Set<String> = emptySet(),
        /** 解到这些行时密钥"正好"不可用：用来测「前面隔离、后面整批停」。 */
        var keyUnavailableLines: Set<String> = emptySet(),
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
    }
}
