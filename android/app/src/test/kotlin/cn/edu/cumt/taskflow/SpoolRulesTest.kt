package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 暂存纯逻辑的 JVM 单测（不需要设备、不需要 Robolectric）。
 *
 * 这里能证明的是「判定规则」；证明不了的是「真的写到那个文件里了」。
 * 报告里必须把这两件事分开写。
 */
class SpoolRulesTest {

    // ---------------------------------------------------------------- 容量

    @Test
    fun `总量正好装满时仍然可以写`() {
        val verdict = SpoolRules.capacityFor(
            entryCount = 1,
            currentBytes = SpoolRules.MAX_SPOOL_BYTES - 100,
            addingBytes = 100,
        )
        assertEquals(SpoolRules.Capacity.Ok, verdict)
    }

    @Test
    fun `新密文会把总量顶出上限时必须拒绝`() {
        // 旧实现只比较「已有总量」，这里已有总量还没超，但加上这一条就超了。
        val verdict = SpoolRules.capacityFor(
            entryCount = 1,
            currentBytes = SpoolRules.MAX_SPOOL_BYTES - 100,
            addingBytes = 101,
        )
        assertEquals(SpoolRules.Capacity.Full, verdict)
    }

    @Test
    fun `条数到上限后拒绝写入`() {
        assertEquals(
            SpoolRules.Capacity.Ok,
            SpoolRules.capacityFor(entryCount = SpoolRules.MAX_ENTRIES - 1, currentBytes = 0, addingBytes = 10),
        )
        assertEquals(
            SpoolRules.Capacity.Full,
            SpoolRules.capacityFor(entryCount = SpoolRules.MAX_ENTRIES, currentBytes = 0, addingBytes = 10),
        )
    }

    @Test
    fun `负数长度一律拒绝，不能当成 0`() {
        assertEquals(
            SpoolRules.Capacity.Full,
            SpoolRules.capacityFor(entryCount = 0, currentBytes = 0, addingBytes = -1),
        )
    }

    @Test
    fun `单条上限是 64 KiB，超出不截断而是整条丢弃`() {
        // 正好等于上限仍然可以写（与旧实现的 `size > MAX` 口径一致）。
        assertTrue(!SpoolRules.lineTooLarge(SpoolRules.MAX_LINE_BYTES))
        assertTrue(SpoolRules.lineTooLarge(SpoolRules.MAX_LINE_BYTES + 1))
    }

    // ---------------------------------------------------------------- 迁移身份

    @Test
    fun `同一位置同一内容重跑得到同一个 ID`() {
        val first = SpoolRules.legacyEntryId("spool.bin", 3, SpoolRules.fnv1a32("同一句话"))
        val again = SpoolRules.legacyEntryId("spool.bin", 3, SpoolRules.fnv1a32("同一句话"))
        assertEquals(first, again)
    }

    @Test
    fun `内容完全相同的两行必须是两个 ID`() {
        val hash = SpoolRules.fnv1a32("收到")
        val first = SpoolRules.legacyEntryId("spool.bin", 2, hash)
        val second = SpoolRules.legacyEntryId("spool.bin", 3, hash)
        assertNotEquals(
            "只按内容哈希取身份会把两条通知合成一条",
            first,
            second,
        )
    }

    @Test
    fun `不同旧文件不会算出相同 ID`() {
        val hash = SpoolRules.fnv1a32("同一句话")
        assertNotEquals(
            SpoolRules.legacyEntryId("spool.bin", 0, hash),
            SpoolRules.legacyEntryId("spool.bin.bak", 0, hash),
        )
    }

    @Test
    fun `迁移 ID 只含文件名字符`() {
        val id = SpoolRules.legacyEntryId("spool.bin", 12, SpoolRules.fnv1a32("x"))
        assertTrue("不合法字符会被 ack 的正则拒绝：$id", Regex("[A-Za-z0-9_]+").matches(id))
        assertTrue(id.startsWith("mig_"))
    }

    @Test
    fun `同一位置换了内容会得到不同 ID`() {
        assertNotEquals(
            SpoolRules.legacyEntryId("spool.bin", 5, SpoolRules.fnv1a32("旧内容")),
            SpoolRules.legacyEntryId("spool.bin", 5, SpoolRules.fnv1a32("新内容")),
        )
    }

    // ---------------------------------------------------------------- 迁移处置

    @Test
    fun `已经迁移过的行优先判为已迁移，不能因为解不开又被隔离一次`() {
        assertEquals(
            SpoolRules.LegacyAction.AlreadyMigrated,
            SpoolRules.legacyAction(targetExists = true, decoded = false),
        )
    }

    @Test
    fun `解不开的行去隔离，解开的行正常写`() {
        assertEquals(
            SpoolRules.LegacyAction.Quarantine,
            SpoolRules.legacyAction(targetExists = false, decoded = false),
        )
        assertEquals(
            SpoolRules.LegacyAction.Write,
            SpoolRules.legacyAction(targetExists = false, decoded = true),
        )
    }

    // ---------------------------------------------------------------- 确认 ID

    @Test
    fun `合法 ID 原样返回，带后缀的文件名也能认`() {
        assertEquals("e123", SpoolRules.entryIdOrNull("e123"))
        assertEquals("e123", SpoolRules.entryIdOrNull("e123.nentry"))
    }

    @Test
    fun `路径片段、空值与非法字符都不是合法 ID`() {
        // 取最后一段会把 `../pending/e123` 当成 e123，从而删掉一条无关记录。
        assertNull(SpoolRules.entryIdOrNull("../etc/passwd"))
        assertNull(SpoolRules.entryIdOrNull("/data/app/pending/e123.nentry"))
        assertNull(SpoolRules.entryIdOrNull("..\\e123"))
        assertNull(SpoolRules.entryIdOrNull(".."))
        assertNull(SpoolRules.entryIdOrNull("a b"))
        assertNull(SpoolRules.entryIdOrNull(""))
        assertNull(SpoolRules.entryIdOrNull(null))
    }
}
