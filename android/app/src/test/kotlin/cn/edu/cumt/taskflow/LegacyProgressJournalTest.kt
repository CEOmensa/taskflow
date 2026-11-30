package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * 旧队列迁移进度的**真实文件**测试。
 *
 * 这里不用假文件系统：写的是真的临时目录、真的 `FileOutputStream`、
 * 真的改名与删除。只有这样才能回答「进程中断后重跑会不会重复搬运」这类问题。
 *
 * **仍然没覆盖的**：真正的 Keystore 解密、真正的 `spool.bin` 密文格式
 * （那部分要真机/模拟器，见交付报告）。
 */
class LegacyProgressJournalTest {

    @get:Rule
    val folder = TemporaryFolder()

    private fun journal(file: File = File(folder.root, LegacyProgressJournal.FILE_NAME)) =
        LegacyProgressJournal(file)

    @Test
    fun `还没有进度文件时返回空表，不是错误`() {
        val snapshot = journal().load()
        assertTrue(snapshot is LegacyProgressJournal.Snapshot.Ok)
        assertTrue((snapshot as LegacyProgressJournal.Snapshot.Ok).entries.isEmpty())
    }

    @Test
    fun `写进去的进度能原样读回来`() {
        val journal = journal()
        assertTrue(journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Migrated, 1000L))
        assertTrue(journal.mark("mig_1a2b3c4d_00001", LegacyProgressJournal.State.Quarantined, 2000L))

        val entries = (journal.load() as LegacyProgressJournal.Snapshot.Ok).entries
        assertEquals(2, entries.size)
        assertEquals(LegacyProgressJournal.State.Migrated, entries["mig_1a2b3c4d_00000"]?.state)
        assertEquals(1000L, entries["mig_1a2b3c4d_00000"]?.at)
        assertEquals(LegacyProgressJournal.State.Quarantined, entries["mig_1a2b3c4d_00001"]?.state)
    }

    @Test
    fun `同一行重复标记只覆盖，不会变成两条`() {
        val journal = journal()
        journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Migrated, 1000L)
        journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Quarantined, 3000L)

        val entries = (journal.load() as LegacyProgressJournal.Snapshot.Ok).entries
        assertEquals(1, entries.size)
        assertEquals(LegacyProgressJournal.State.Quarantined, entries["mig_1a2b3c4d_00000"]?.state)
        assertEquals(3000L, entries["mig_1a2b3c4d_00000"]?.at)
    }

    @Test
    fun `写完不留临时文件`() {
        val journal = journal()
        journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Migrated)
        val leftovers = folder.root.listFiles()?.filter { it.name.endsWith(".tmp") } ?: emptyList()
        assertTrue("临时文件应当被改名或删除，实际剩下：$leftovers", leftovers.isEmpty())
    }

    @Test
    fun `进度文件被写坏时整份不可读，绝不猜`() {
        val file = File(folder.root, LegacyProgressJournal.FILE_NAME)
        file.writeText("mig_1a2b3c4d_00000\tmigrated\t1000\n这不是一行合法进度\n", Charsets.UTF_8)
        assertTrue(journal(file).load() is LegacyProgressJournal.Snapshot.Unreadable)
    }

    @Test
    fun `状态不认识也算不可读`() {
        val file = File(folder.root, LegacyProgressJournal.FILE_NAME)
        file.writeText("mig_1a2b3c4d_00000\tsomething_new\t1000\n", Charsets.UTF_8)
        assertTrue(journal(file).load() is LegacyProgressJournal.Snapshot.Unreadable)
    }

    @Test
    fun `不可读时拒绝写入，调用方据此停下迁移`() {
        val file = File(folder.root, LegacyProgressJournal.FILE_NAME)
        file.writeText("坏掉的内容\n", Charsets.UTF_8)
        val journal = journal(file)
        assertFalse(journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Migrated))
        // 原文件不能被"顺手覆盖"成一个只有一条记录的新进度。
        assertEquals("坏掉的内容\n", file.readText(Charsets.UTF_8))
    }

    @Test
    fun `非法 ID 写不进去，避免把进度变成不可读`() {
        val journal = journal()
        assertFalse(journal.mark("../pending/e123", LegacyProgressJournal.State.Migrated))
        assertTrue((journal.load() as LegacyProgressJournal.Snapshot.Ok).entries.isEmpty())
    }

    @Test
    fun `清掉进度后文件不存在`() {
        val journal = journal()
        journal.mark("mig_1a2b3c4d_00000", LegacyProgressJournal.State.Migrated)
        assertTrue(journal.isPresent())
        assertTrue(journal.forget())
        assertFalse(journal.isPresent())
    }

    /**
     * 复现用户提出的那条路径，用真实文件：
     *
     * ```
     * 旧文件 3 行 → 前 2 行迁移成功并确认删除 → 第 3 行写盘失败
     * → 重试：前 2 行不能因为"目标文件没了"被再搬一遍
     * ```
     */
    @Test
    fun `迁移成功且已被确认删除的行，重试时不会被再搬一遍`() {
        val pendingDir = folder.newFolder("pending")
        val legacy = File(folder.root, "spool.bin")
        val lines = listOf("line-0", "line-1", "line-2")
        legacy.writeText(lines.joinToString("\n"), Charsets.UTF_8)
        val journal = journal()

        // 模拟第 1 轮：前两行迁走，第三行写盘失败。
        val ids = lines.mapIndexed { index, line ->
            SpoolRules.legacyEntryId(legacy.name, index, SpoolRules.fnv1a32(line))
        }
        for (index in 0..1) {
            File(pendingDir, "${ids[index]}${SpoolRules.ENTRY_SUFFIX}")
                .writeText("cipher", Charsets.UTF_8)
            assertTrue(journal.mark(ids[index], LegacyProgressJournal.State.Migrated))
        }

        // 模拟 Dart 侧写库成功、逐条确认删除：暂存文件消失。
        File(pendingDir, "${ids[0]}${SpoolRules.ENTRY_SUFFIX}").delete()
        File(pendingDir, "${ids[1]}${SpoolRules.ENTRY_SUFFIX}").delete()

        // 模拟第 2 轮：只看文件会认为前两行"没搬过"。
        val recorded = (journal.load() as LegacyProgressJournal.Snapshot.Ok).entries
        val states = ids.map { id ->
            SpoolRules.legacyStateFor(
                recorded = recorded[id]?.state?.let { state ->
                    when (state) {
                        LegacyProgressJournal.State.Migrated -> SpoolRules.LegacyState.Migrated
                        LegacyProgressJournal.State.Quarantined -> SpoolRules.LegacyState.Quarantined
                    }
                },
                pendingExists = File(pendingDir, "$id${SpoolRules.ENTRY_SUFFIX}").isFile,
                quarantinedExists = false,
            )
        }
        assertEquals(SpoolRules.LegacyState.Migrated, states[0])
        assertEquals(SpoolRules.LegacyState.Migrated, states[1])
        // 第三行确实还没搬，应当继续处理。
        assertEquals(SpoolRules.LegacyState.Pending, states[2])
        // 前两行一律跳过：既不解码，也不再写一份。
        assertEquals(
            SpoolRules.LegacyAction.Skip,
            SpoolRules.legacyAction(states[0], decoded = false),
        )
        assertEquals(
            SpoolRules.LegacyAction.Skip,
            SpoolRules.legacyAction(states[1], decoded = false),
        )
        assertEquals(
            SpoolRules.LegacyAction.Write,
            SpoolRules.legacyAction(states[2], decoded = true),
        )
    }

    @Test
    fun `内容完全相同的两行有各自的进度，不会互相覆盖`() {
        val lines = listOf("同一句话", "同一句话")
        val ids = lines.mapIndexed { index, line ->
            SpoolRules.legacyEntryId("spool.bin", index, SpoolRules.fnv1a32(line))
        }
        assertTrue(ids[0] != ids[1])

        val journal = journal()
        assertTrue(journal.mark(ids[0], LegacyProgressJournal.State.Migrated))
        assertTrue(journal.mark(ids[1], LegacyProgressJournal.State.Quarantined))
        val entries = (journal.load() as LegacyProgressJournal.Snapshot.Ok).entries
        assertEquals(2, entries.size)
        assertEquals(LegacyProgressJournal.State.Migrated, entries[ids[0]]?.state)
        assertEquals(LegacyProgressJournal.State.Quarantined, entries[ids[1]]?.state)
    }
}
