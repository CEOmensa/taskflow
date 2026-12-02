package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    // ---------------------------------------------------------------- 迁移状态

    @Test
    fun `已迁移的记录即使暂存文件已被确认删除，也仍然算已迁移`() {
        // 这是本轮的核心缺陷：只看目标文件会把「迁移成功并被 ack 删除」的行
        // 当成没搬过，重试时再搬一遍。
        assertEquals(
            SpoolRules.LegacyState.Migrated,
            SpoolRules.legacyStateFor(
                recorded = SpoolRules.LegacyState.Migrated,
                pendingExists = false,
                quarantinedExists = false,
            ),
        )
    }

    @Test
    fun `没有进度记录时，暂存文件或隔离文件是迁移过的证据`() {
        assertEquals(
            SpoolRules.LegacyState.Migrated,
            SpoolRules.legacyStateFor(null, pendingExists = true, quarantinedExists = false),
        )
        assertEquals(
            SpoolRules.LegacyState.Quarantined,
            SpoolRules.legacyStateFor(null, pendingExists = false, quarantinedExists = true),
        )
        assertEquals(
            SpoolRules.LegacyState.Pending,
            SpoolRules.legacyStateFor(null, pendingExists = false, quarantinedExists = false),
        )
    }

    @Test
    fun `持久进度优先于文件证据`() {
        // 进度说已隔离、暂存里却有一个同名文件（例如人为放回去的），
        // 一律以进度为准：这一行不再重复处理。
        assertEquals(
            SpoolRules.LegacyState.Quarantined,
            SpoolRules.legacyStateFor(
                recorded = SpoolRules.LegacyState.Quarantined,
                pendingExists = true,
                quarantinedExists = false,
            ),
        )
    }

    @Test
    fun `已迁移或已隔离的行一律跳过，不再解码也不再搬运`() {
        assertEquals(
            SpoolRules.LegacyAction.Skip,
            SpoolRules.legacyAction(SpoolRules.LegacyState.Migrated, decoded = false),
        )
        assertEquals(
            SpoolRules.LegacyAction.Skip,
            SpoolRules.legacyAction(SpoolRules.LegacyState.Quarantined, decoded = false),
        )
    }

    @Test
    fun `待处理的行：解不开去隔离，解开的正常写`() {
        assertEquals(
            SpoolRules.LegacyAction.Quarantine,
            SpoolRules.legacyAction(SpoolRules.LegacyState.Pending, decoded = false),
        )
        assertEquals(
            SpoolRules.LegacyAction.Write,
            SpoolRules.legacyAction(SpoolRules.LegacyState.Pending, decoded = true),
        )
    }

    @Test
    fun `只有已迁移与已隔离算有归宿，待处理不算`() {
        assertTrue(SpoolRules.legacySettled(SpoolRules.LegacyState.Migrated))
        assertTrue(SpoolRules.legacySettled(SpoolRules.LegacyState.Quarantined))
        assertFalse(SpoolRules.legacySettled(SpoolRules.LegacyState.Pending))
    }

    // ---------------------------------------------------------------- 失败分类

    @Test
    fun `认证失败才算内容损坏`() {
        assertEquals(
            SpoolRules.FailureKind.AuthFailed,
            SpoolRules.classifyFailure(javax.crypto.AEADBadTagException("tag")),
        )
        assertEquals(
            SpoolRules.FailureKind.AuthFailed,
            SpoolRules.classifyFailure(javax.crypto.IllegalBlockSizeException("size")),
        )
    }

    @Test
    fun `密钥不可用不等于内容损坏`() {
        assertEquals(
            SpoolRules.FailureKind.KeyUnavailable,
            SpoolRules.classifyFailure(java.security.KeyStoreException("locked")),
        )
        assertEquals(
            SpoolRules.FailureKind.KeyUnavailable,
            SpoolRules.classifyFailure(java.security.UnrecoverableKeyException("gone")),
        )
        // getExistingKey() 在密钥缺失时抛的就是这个。
        assertEquals(
            SpoolRules.FailureKind.KeyUnavailable,
            SpoolRules.classifyFailure(IllegalStateException("spool key missing")),
        )
    }

    @Test
    fun `I O 异常与未知异常都不当作损坏`() {
        assertEquals(
            SpoolRules.FailureKind.IoError,
            SpoolRules.classifyFailure(java.io.IOException("disk")),
        )
        assertEquals(
            SpoolRules.FailureKind.IoError,
            SpoolRules.classifyFailure(java.io.FileNotFoundException("gone")),
        )
        // 说不清的异常：保留并上报，绝不确认删除、也不搬进隔离目录。
        assertEquals(
            SpoolRules.FailureKind.Unknown,
            SpoolRules.classifyFailure(RuntimeException("???")),
        )
        assertEquals(SpoolRules.FailureKind.Unknown, SpoolRules.classifyFailure(null))
    }

    // ---------------------------------------------------------- 隔离目录上限

    @Test
    fun `隔离目录没超限时一条都不删`() {
        assertEquals(0, SpoolRules.pruneCount(List(10) { 100L }))
    }

    @Test
    fun `隔条数超过上限时从最旧的开始删`() {
        val sizes = List(60) { 10L }

        val remove = SpoolRules.pruneCount(sizes, maxEntries = 50)

        assertEquals(10, remove)
    }

    @Test
    fun `隔离字节超过上限时按最旧的删到装得下`() {
        // 5 条各 1 MiB，上限 2 MiB：删 3 条才够。
        val sizes = List(5) { 1024L * 1024L }

        val remove = SpoolRules.pruneCount(sizes, maxBytes = 2L * 1024L * 1024L)

        assertEquals(3, remove)
    }

    @Test
    fun `最后一条不管多大都留着，不能把隔离变成删除`() {
        val remove = SpoolRules.pruneCount(
            listOf(100L),
            maxEntries = 0,
            maxBytes = 0,
        )

        assertEquals(0, remove)
    }

    // --------------------------------- V2.18.7：证据保护优先于容量

    /**
     * 隔离目录里的 `.legacy` 不只是"坏内容"：旧队列还没搬完时，它是
     * 「这一行有归宿」的证据。按容量删掉它，会让本来能自动重建的一批
     * 变成"证据不足、永久暂停"。
     *
     * 所以调用方把这类文件放进保护名单：**计容量、不参与删除**。
     */

    @Test
    fun `有保护文件时只删可删的那些，保护的一个都不动`() {
        val plan = SpoolRules.prunePlan(
            sizesOldestFirst = listOf(10L, 10L, 10L),
            protectedCount = 2,
            protectedBytes = 20L,
            maxEntries = 3,
            maxBytes = 100L,
        )

        assertEquals("总数 5 要压到 3，只能删两条可删的", 2, plan.removeOldest)
        assertFalse("删完就装得下了", plan.deferred)
    }

    @Test
    fun `保护文件自己就把容量占满时不删证据，并如实报 deferred`() {
        val plan = SpoolRules.prunePlan(
            sizesOldestFirst = listOf(10L),
            protectedCount = 60,
            protectedBytes = 0L,
            maxEntries = 50,
            maxBytes = 1_000L,
        )

        assertEquals("可删的那条删掉，剩下的全是证据", 1, plan.removeOldest)
        assertTrue("删完仍然超限：这是取舍，不能报成清理成功", plan.deferred)
    }

    @Test
    fun `没有保护文件时与旧规则完全一致，不改变既有行为`() {
        val cases = listOf(
            List(10) { 100L } to 0,
            List(60) { 10L } to 10,
            List(5) { 1024L * 1024L } to 3,
        )
        for ((sizes, expected) in cases) {
            assertEquals(
                "无保护时不能再有额外的裁剪口径",
                expected,
                SpoolRules.prunePlan(sizes).removeOldest,
            )
            assertEquals(expected, SpoolRules.pruneCount(sizes))
        }
    }

    @Test
    fun `只剩一条且超限时仍然留着它，但要把超限说出来`() {
        val plan = SpoolRules.prunePlan(listOf(100L), maxEntries = 0, maxBytes = 0)

        assertEquals("最后一条不能删：隔离不等于删除", 0, plan.removeOldest)
        assertTrue("光留着不等于合规，必须如实上报", plan.deferred)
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

    // ------------------------------------------------- 旧队列在不在（三态）

    @Test
    fun `父目录列得出来、里面没有它：确认不存在`() {
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = false,
            isFile = false,
            siblings = { listOf("pending", "bad") },
        )
        assertEquals(SpoolRules.LegacyPresence.Absent, verdict)
    }

    @Test
    fun `父目录列不出来：判断不了，不能当成不存在`() {
        // 这正是 V2.18.7 的洞：`File.exists()` 为 false 时说不出是哪种情况，
        // 而隔离裁剪据此就不再保护 `.legacy`。
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = false,
            isFile = false,
            siblings = { null },
        )
        assertEquals(SpoolRules.LegacyPresence.Unknown, verdict)
    }

    @Test
    fun `列目录时抛异常：同样算判断不了`() {
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = false,
            isFile = false,
            siblings = { throw IllegalStateException("io") },
        )
        assertEquals(SpoolRules.LegacyPresence.Unknown, verdict)
    }

    @Test
    fun `文件在、而且是普通文件：确认存在`() {
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = true,
            isFile = true,
            siblings = { emptyList() },
        )
        assertEquals(SpoolRules.LegacyPresence.Present, verdict)
    }

    @Test
    fun `路径被目录占住：说不清，不当成不存在`() {
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = true,
            isFile = false,
            siblings = { listOf("spool.bin") },
        )
        assertEquals(SpoolRules.LegacyPresence.Unknown, verdict)
    }

    @Test
    fun `exists 为假但目录里有这个名字：仍然算存在`() {
        // 竞态或权限抖动下 `exists()` 可能说谎，目录列表更接近事实。
        val verdict = SpoolRules.legacyPresence(
            name = "spool.bin",
            exists = false,
            isFile = false,
            siblings = { listOf("spool.bin") },
        )
        assertEquals(SpoolRules.LegacyPresence.Present, verdict)
    }

    @Test
    fun `只有确认不存在才放行裁剪`() {
        assertFalse(SpoolRules.protectsLegacyEvidence(SpoolRules.LegacyPresence.Absent))
        assertTrue(SpoolRules.protectsLegacyEvidence(SpoolRules.LegacyPresence.Present))
        assertTrue("判断不了时保守保护", SpoolRules.protectsLegacyEvidence(SpoolRules.LegacyPresence.Unknown))
    }

    // -------------------------------------------------- 确认删除的目标

    @Test
    fun `确认名单去重：同一条不会既报删了又报不在`() {
        val plan = SpoolRules.ackTargets(listOf("A", "A", "B", "A"))
        assertEquals(listOf("A", "B"), plan.ids)
        assertTrue("去重之后没有非法项", plan.invalid.isEmpty())
    }

    @Test
    fun `非法 ID 单独列出，且不进入删除名单`() {
        val plan = SpoolRules.ackTargets(listOf("A", "../escape", "", "B/../C", "A"))
        assertEquals("只留下真正的文件名", listOf("A"), plan.ids)
        assertEquals(listOf("../escape", "", "B/../C"), plan.invalid)
    }

    @Test
    fun `带后缀的文件名按 ID 收下`() {
        val plan = SpoolRules.ackTargets(listOf("A.nentry"))
        assertEquals(listOf("A"), plan.ids)
    }
}
