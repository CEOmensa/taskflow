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
        deleteOverride: (() -> Boolean)? = null,
    ): LegacySpoolMigrator = LegacySpoolMigrator(
        legacyFile = legacyFile,
        pendingDir = pendingDir,
        badDir = badDir,
        journal = journal,
        codec = codec,
        maxLineBytes = maxLineBytes,
        deleteLegacyOverride = deleteOverride,
    )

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
        assertFalse(first.fatal)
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
        assertTrue("进度不可信时必须整批停下", result.fatal)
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
    ) : LegacySpoolMigrator.Codec {

        override fun decode(line: String, entryId: String): LegacySpoolMigrator.Decoded {
            if (!keyAvailable) {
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
