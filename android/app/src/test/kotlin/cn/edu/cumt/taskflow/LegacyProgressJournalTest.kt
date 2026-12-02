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

    private fun journalFile(): File =
        File(folder.root, LegacyProgressJournal.FILE_NAME)

    /// 让 [LegacyProgressJournal] 先写出一份合法进度，再把尾部删掉 / 改坏。
    private fun seedThenMutate(mutate: (String) -> String) {
        val file = journalFile()
        assertTrue(
            journal(file).mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated, 1000L),
        )
        assertTrue(
            journal(file).mark("mig_aaaa0001_00001", LegacyProgressJournal.State.Quarantined, 2000L),
        )
        file.writeText(mutate(file.readText(Charsets.UTF_8)), Charsets.UTF_8)
    }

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


    // ------------------------------------------------------ 完整性（V2.18.3）

    @Test
    fun `写出的进度自带尾部，能证明自己完整`() {
        val file = journalFile()
        assertTrue(journal(file).mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated, 1000L))

        val text = file.readText(Charsets.UTF_8)
        assertTrue("头部必须是 v2", text.startsWith(LegacyProgressJournal.HEADER_V2))
        val lastLine = text.trim().lines().last()
        assertTrue("最后一行必须是尾部：$lastLine", lastLine.startsWith(LegacyProgressJournal.FOOTER_PREFIX))
        assertTrue("尾部要带条数与校验和", lastLine.split('\t').size == 3)

        val snapshot = journal(file).load()
        assertTrue("自己写的文件必须能过校验", snapshot is LegacyProgressJournal.Snapshot.Ok)
        assertEquals(1, (snapshot as LegacyProgressJournal.Snapshot.Ok).entries.size)
    }

    @Test
    fun `空文件不能被当成空进度`() {
        val file = journalFile()
        file.writeText("", Charsets.UTF_8)

        assertTrue(
            "空文件只能说明文件被动过，不能读成「一行都没搬」",
            journal(file).load() is LegacyProgressJournal.Snapshot.Unreadable,
        )
    }

    @Test
    fun `只有文件头、没有记录也没有尾部：不算有效进度`() {
        val file = journalFile()
        file.writeText("${LegacyProgressJournal.HEADER_V2}\n", Charsets.UTF_8)

        assertTrue(
            journal(file).load() is LegacyProgressJournal.Snapshot.Truncated,
        )
    }

    @Test
    fun `在完整记录边界截断：判为截断，记录本身仍可读`() {
        // 截掉尾部之后，剩下的是一份**语法完全合法**的进度——只是少了几行。
        // 这正是旧实现会当成"有效进度"的那种文件。
        seedThenMutate { text ->
            text.lines().filterNot { it.startsWith(LegacyProgressJournal.FOOTER_PREFIX) }
                .joinToString("\n")
        }

        val snapshot = journal(journalFile()).load()

        assertTrue(
            "尾部没了就是证明不了完整，不能当成有效进度",
            snapshot is LegacyProgressJournal.Snapshot.Truncated,
        )
        assertEquals(
            "记录本身还能读出来（用于如实统计）",
            2,
            (snapshot as LegacyProgressJournal.Snapshot.Truncated).entries.size,
        )
    }

    @Test
    fun `尾部条数对不上也算截断`() {
        seedThenMutate { text -> text.replace("\t2\t", "\t3\t") }

        assertTrue(
            journal(journalFile()).load() is LegacyProgressJournal.Snapshot.Truncated,
        )
    }

    @Test
    fun `尾部校验和对不上也算截断`() {
        seedThenMutate { text ->
            val lines = text.trim().lines().toMutableList()
            val parts = lines.last().split('\t')
            lines[lines.lastIndex] = parts[0] + "\t" + parts[1] + "\tdeadbeef"
            lines.joinToString("\n") + "\n"
        }

        assertTrue(
            journal(journalFile()).load() is LegacyProgressJournal.Snapshot.Truncated,
        )
    }

    @Test
    fun `尾部之后还有内容：整份不可读`() {
        seedThenMutate { text -> text.trimEnd('\n') + "\nmig_aaaa0001_00002\tmigrated\t3000\n" }

        assertTrue(
            journal(journalFile()).load() is LegacyProgressJournal.Snapshot.Unreadable,
        )
    }

    @Test
    fun `v1 旧格式进度文件没有尾部，判为无法验证`() {
        val file = journalFile()
        file.writeText(
            LegacyProgressJournal.HEADER_V1 + "\n" +
                "mig_aaaa0001_00000\tmigrated\t1000\n",
            Charsets.UTF_8,
        )

        val snapshot = journal(file).load()

        assertTrue(
            "v1 结构上就没有尾部，不能当成有效进度",
            snapshot is LegacyProgressJournal.Snapshot.Unverified,
        )
        assertEquals(
            1,
            (snapshot as LegacyProgressJournal.Snapshot.Unverified).entries.size,
        )
        assertFalse(
            "在无法证明完整的文件上再写一笔，等于抹掉少了哪几行",
            journal(file).mark("mig_aaaa0001_00009", LegacyProgressJournal.State.Migrated),
        )
    }

    @Test
    fun `截断的进度拒绝写入，原文件不被覆盖`() {
        seedThenMutate { text ->
            text.lines().filterNot { it.startsWith(LegacyProgressJournal.FOOTER_PREFIX) }
                .joinToString("\n")
        }
        val before = journalFile().readText(Charsets.UTF_8)

        assertFalse(
            journal(journalFile())
                .mark("mig_aaaa0001_00009", LegacyProgressJournal.State.Migrated),
        )
        assertEquals("原文件必须一个字不动", before, journalFile().readText(Charsets.UTF_8))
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

    // -------------------------------------- V2.18.6：完整性证据与"开始过"标记

    @Test
    fun `尾部三种损坏各自可辨，而且都不算可信证据`() {
        // (1) 尾部缺失
        seedThenMutate { text ->
            text.lines().filterNot { it.startsWith(LegacyProgressJournal.FOOTER_PREFIX) }
                .joinToString("\n")
        }
        var snapshot = journal(journalFile()).load()
        assertTrue(snapshot is LegacyProgressJournal.Snapshot.Truncated)
        assertEquals(
            LegacyProgressJournal.Damage.FooterMissing,
            (snapshot as LegacyProgressJournal.Snapshot.Truncated).reason,
        )
        assertFalse("格式能解析不等于内容可信", snapshot.trusted)

        // (2) 尾部条数不符
        journalFile().delete()
        seedThenMutate { text -> text.replace("\t2\t", "\t3\t") }
        snapshot = journal(journalFile()).load()
        assertEquals(
            LegacyProgressJournal.Damage.CountMismatch,
            (snapshot as LegacyProgressJournal.Snapshot.Truncated).reason,
        )
        assertFalse(snapshot.trusted)

        // (3) 校验和不符：记录区内容被改过
        journalFile().delete()
        seedThenMutate { text ->
            val lines = text.trim().lines().toMutableList()
            val parts = lines.last().split('\t')
            lines[lines.lastIndex] = parts[0] + "\t" + parts[1] + "\tdeadbeef"
            lines.joinToString("\n") + "\n"
        }
        snapshot = journal(journalFile()).load()
        assertEquals(
            LegacyProgressJournal.Damage.ChecksumMismatch,
            (snapshot as LegacyProgressJournal.Snapshot.Truncated).reason,
        )
        assertFalse(
            "校验和对不上时，记录里的 ID 可能已经被换掉，绝不能当证据",
            snapshot.trusted,
        )
    }

    @Test
    fun `v1 与读不出的进度都不是可信证据`() {
        val v1 = journalFile()
        v1.writeText(
            LegacyProgressJournal.HEADER_V1 + "\n" +
                "mig_aaaa0001_00000\tmigrated\t1000\n",
            Charsets.UTF_8,
        )
        val v1Snapshot = journal(v1).load()
        assertTrue(v1Snapshot is LegacyProgressJournal.Snapshot.Unverified)
        assertFalse("v1 结构上没有任何完整性证据", v1Snapshot.trusted)

        v1.writeText("", Charsets.UTF_8)
        val empty = journal(v1).load()
        assertTrue(empty is LegacyProgressJournal.Snapshot.Unreadable)
        assertFalse(empty.trusted)
    }

    @Test
    fun `进度路径被目录占住时判为不可读，不当成没有进度`() {
        val path = journalFile()
        path.mkdirs()

        val snapshot = journal(path).load()

        assertTrue(
            "路径上不是普通文件，就不能读成「还没开始搬」",
            snapshot is LegacyProgressJournal.Snapshot.Unreadable,
        )
        assertFalse(snapshot.trusted)
    }

    @Test
    fun `第一次成功写入后留下「开始过」标记，彻底清掉时一起消失`() {
        val journal = journal()
        assertFalse("还没写过进度时不该有标记", journal.migrationStarted())

        assertTrue(journal.mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated))
        assertTrue("写过进度就要留痕，否则进度丢了也看不出来", journal.migrationStarted())

        assertTrue(journal.forget())
        assertFalse(journal.isPresent())
        assertFalse("整批结束，标记也要清掉", journal.migrationStarted())
    }

    @Test
    fun `写进度失败时不留「开始过」标记`() {
        // 用同名目录占住临时文件路径：写一定失败，也就没有"开始过"这回事。
        val temp = File(folder.root, "${LegacyProgressJournal.FILE_NAME}.tmp")
        temp.mkdirs()
        File(temp, "keep").writeText("x", Charsets.UTF_8)

        assertFalse(journal().mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated))
        assertFalse(
            "没写成功却留下标记，会让下次判断成「进度丢过」，白白停住",
            journal().migrationStarted(),
        )
    }

    // ------------------------------------- V2.18.7：标记的失败与两步之间的中断

    @Test
    fun `标记创建失败时进度写入必须报失败`() {
        // 用同名目录占住标记路径：临时文件写得进去，改名一定失败。
        // 旧实现在这里把异常咽掉、仍然返回 true，于是"进度写过"这条事实
        // 根本没落到盘上，而调用方以为已经可靠了。
        val markerPath = File(folder.root, LegacyProgressJournal.MARKER_FILE_NAME)
        markerPath.mkdirs()

        val ok = journal().mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated)

        assertFalse("标记没落盘就不能说进度写成功了", ok)
        assertFalse(
            "进度文件也不该留下：留着就是一份「没有标记的进度」，下次没法判断它丢没丢",
            journal().isPresent(),
        )
        assertTrue("占位的目录不能被顺手删掉", markerPath.isDirectory)
    }

    @Test
    fun `标记已落盘但进度不存在：这是中断，不是首次迁移`() {
        // 模拟「标记写完、进度还没写就被杀」。新旧实现都不该把它当成首次迁移。
        File(folder.root, LegacyProgressJournal.MARKER_FILE_NAME)
            .writeText("started", Charsets.UTF_8)

        assertTrue("标记在就说明动过进度", journal().migrationStarted())
        assertTrue(
            "进度文件不在时读出来是空表（事实），但调用方要靠标记知道这不是首次迁移",
            journal().load() is LegacyProgressJournal.Snapshot.Ok,
        )
    }

    @Test
    fun `清掉进度时标记也要清，顺序颠倒不会留下假标记`() {
        val journal = journal()
        assertTrue(journal.mark("mig_aaaa0001_00000", LegacyProgressJournal.State.Migrated))
        assertTrue(journal.migrationStarted())

        assertTrue(journal.forget())
        assertFalse(journal.isPresent())
        assertFalse("整批结束就只剩「没开始过」这一种解释", journal.migrationStarted())
        assertTrue("再清一次也算成功（幂等）", journal.forget())
    }
}
