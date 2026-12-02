package cn.edu.cumt.taskflow

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * 隔离目录的裁剪：**证据优先于容量**，但只在"旧队列确认不在"时才让位。
 *
 * V2.18.7 的验收在这里留了一个洞：生产用 `File.exists()` 判旧队列，而它返回
 * `false` 有两种完全不同的意思——"确实没有了"和"现在判断不了"（目录列不出来）。
 * 后者被当成前者，裁剪就会把可能还要用的 `.legacy` 删掉。
 *
 * 这个测试跑的是生产同一个函数（[QuarantinePruner]），用真实临时目录、
 * 真实的删除，只是把"旧队列状态"作为参数注入。
 */
class QuarantinePrunerTest {

    @get:Rule
    val temp = TemporaryFolder()

    private lateinit var badDir: File

    private fun prepare() {
        badDir = temp.newFolder("bad")
    }

    /** 造 [count] 个隔离文件，越靠前越旧。 */
    private fun seed(count: Int, suffix: String, bytes: Int = 8): List<File> {
        val base = 1_600_000_000_000L
        return (0 until count).map { index ->
            val file = File(badDir, "mig_${"%04d".format(index)}$suffix")
            file.writeBytes(ByteArray(bytes) { 'x'.code.toByte() })
            file.setLastModified(base + index * 1000L)
            file
        }
    }

    private fun legacyCount() = badDir.listFiles { f: File -> f.name.endsWith(".legacy") }?.size ?: 0

    private fun entryCount() = badDir.listFiles { f: File -> f.name.endsWith(".nentry") }?.size ?: 0

    @Test
    fun `旧文件确认还在：legacy 一个都不删`() {
        prepare()
        seed(60, ".legacy")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Present)
        assertEquals(0, result.removed)
        assertEquals(60, legacyCount())
        assertTrue("删不动应当如实说没清完", result.deferred)
    }

    @Test
    fun `旧文件状态不明：同样一个都不删，不把判断不了当成没有了`() {
        prepare()
        seed(60, ".legacy")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Unknown)
        assertEquals(0, result.removed)
        assertEquals(60, legacyCount())
        assertTrue("判断不了时仍然是没清完，不能报成清理完成", result.deferred)
    }

    @Test
    fun `旧文件确认不在：恢复按容量裁到上限`() {
        prepare()
        seed(60, ".legacy")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Absent)
        assertEquals(SpoolRules.MAX_QUARANTINE_ENTRIES, legacyCount())
        assertEquals(60 - SpoolRules.MAX_QUARANTINE_ENTRIES, result.removed)
        assertFalse("裁到上限就该报清完了", result.deferred)
    }

    @Test
    fun `裁的时候先删最旧的，留最近的`() {
        prepare()
        val files = seed(60, ".legacy")
        QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Absent)
        // 前 10 个最旧应当被删，最后 50 个留着。
        assertEquals(10, files.count { !it.exists() })
        assertFalse(files[0].exists())
        assertFalse(files[9].exists())
        assertTrue(files[10].exists())
        assertTrue(files[59].exists())
    }

    @Test
    fun `普通隔离条目不受保护：旧文件在也照常按容量裁`() {
        prepare()
        seed(60, ".nentry")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Present)
        assertEquals(SpoolRules.MAX_QUARANTINE_ENTRIES, entryCount())
        assertFalse("普通坏条目不是恢复证据，没有理由留着", result.deferred)
    }

    @Test
    fun `legacy 被保护时，能删的普通条目仍然要删`() {
        prepare()
        seed(60, ".legacy")
        seed(60, ".nentry")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Present)
        assertEquals("legacy 不动", 60, legacyCount())
        // 60 个被保护的 legacy 自己就已经超过 50 条上限，所以能删的 nentry
        // 全删也不够——这时候"全删 + 如实报没清完"才是对的，不能为了凑数
        // 去动被保护的文件。
        assertEquals("能删的全删", 0, entryCount())
        assertTrue("删完仍超限，必须如实说", result.deferred)
    }

    @Test
    fun `保护文件没占满上限时，普通条目只删到刚好不超限`() {
        prepare()
        seed(10, ".legacy")
        seed(60, ".nentry")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Present)
        assertEquals("legacy 一个都不动", 10, legacyCount())
        assertEquals("删到总数等于上限就停", 40, entryCount())
        assertEquals(20, result.removed)
        assertFalse(result.deferred)
    }

    @Test
    fun `没超限时什么都不删，也不报未清完`() {
        prepare()
        seed(10, ".legacy")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Present)
        assertEquals(0, result.removed)
        assertEquals(10, legacyCount())
        assertFalse(result.deferred)
    }

    @Test
    fun `空目录不报错`() {
        prepare()
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Unknown)
        assertEquals(0, result.removed)
        assertFalse(result.deferred)
    }

    @Test
    fun `按字节超限也裁，且裁到不超限为止`() {
        prepare()
        // 每个 1 KiB，共 60 个 = 60 KiB，上限设 10 KiB → 只留 10 个。
        seed(60, ".nentry", bytes = 1024)
        val result = QuarantinePruner.prune(
            badDir,
            SpoolRules.LegacyPresence.Absent,
            maxEntries = 1000,
            maxBytes = 10 * 1024L,
        )
        assertEquals(10, entryCount())
        assertEquals(50, result.removed)
        assertFalse(result.deferred)
    }

    @Test
    fun `目录本身不存在时安静返回，不抛异常`() {
        prepare()
        val missing = File(badDir, "not-there")
        val result = QuarantinePruner.prune(missing, SpoolRules.LegacyPresence.Unknown)
        assertEquals(0, result.removed)
        assertFalse(result.deferred)
        assertFalse("目录不存在不等于清理失败：本来就没有可清理的东西", result.failed)
    }

    // -------------------------------------------------- 清理失败不能报成已清理

    @Test
    fun `删不掉时如实报没清完，不假装清理成功`() {
        prepare()
        seed(60, ".nentry")
        val result = QuarantinePruner.prune(
            badDir,
            SpoolRules.LegacyPresence.Absent,
            deleteOverride = { false },
        )
        assertEquals("一个都没删掉", 0, result.removed)
        assertEquals("文件还在", 60, entryCount())
        assertTrue("删不掉仍然是超限，必须报出来", result.deferred)
        assertTrue("这是清理失败，不是主动延后", result.failed)
    }

    @Test
    fun `删到一半失败：按实际删除数报，不按计划数报`() {
        prepare()
        seed(60, ".nentry")
        var allowed = 4
        val result = QuarantinePruner.prune(
            badDir,
            SpoolRules.LegacyPresence.Absent,
            deleteOverride = { file ->
                if (allowed > 0) {
                    allowed -= 1
                    file.delete()
                } else {
                    false
                }
            },
        )
        assertEquals(4, result.removed)
        assertEquals(56, entryCount())
        assertTrue(result.deferred)
        assertTrue("计划删 10 条只删掉 4 条，这不能算清理完成", result.failed)
    }

    @Test
    fun `隔离目录的路径被普通文件占住：报失败，不当成空目录`() {
        prepare()
        val blocked = File(badDir, "blocked")
        blocked.writeText("not a directory", Charsets.UTF_8)
        val result = QuarantinePruner.prune(blocked, SpoolRules.LegacyPresence.Present)
        assertEquals(0, result.removed)
        assertTrue("列不出目录就是没清理，不能报成一切正常", result.failed)
    }

    @Test
    fun `正常裁完时不报失败`() {
        prepare()
        seed(60, ".nentry")
        val result = QuarantinePruner.prune(badDir, SpoolRules.LegacyPresence.Absent)
        assertEquals(10, result.removed)
        assertFalse(result.deferred)
        assertFalse(result.failed)
    }
}
