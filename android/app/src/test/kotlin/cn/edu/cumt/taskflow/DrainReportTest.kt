package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 「提前返回时不许抹掉已经发生的事实」的报告组装测试。
 *
 * 对应 V2.18.5 验收的第三条：`emptyDrain` 把 `legacyHalted` 固定成 false、
 * 把隔离失败 / 读失败 / 未知异常固定成 0。于是下面这条路径上界面拿到的是
 * 一份"什么都没发生"的报告：
 *
 * ```
 * 迁移因进度不可信停住 → 若干旧副本被挡住 → 密钥检查失败
 * ```
 *
 * 这里逐项钉住：给了什么就必须原样出现在报告里；没给的必须是 0，不能编。
 */
class DrainReportTest {

    @Test
    fun `迁移已停住且副本被挡：暂停状态与被挡条数都要原样带出`() {
        val report = DrainReport.earlyReturn(
            pending = 5,
            legacyPending = 3,
            error = "keystore_unavailable",
            corrupt = 2,
            legacyError = "legacy_progress_truncated",
            legacyHalted = true,
            legacyHeldBack = 4,
        )

        assertEquals("keystore_unavailable", report["error"])
        assertEquals(true, report["legacyHalted"])
        assertEquals("legacy_progress_truncated", report["legacyError"])
        assertEquals(4, report["legacyHeldBack"])
        assertEquals(3, report["legacyPending"])
        assertEquals("已经隔离的条目不能消失", 2, report["corrupt"])
        assertEquals(5, report["pending"])
        assertEquals(emptyList<Map<String, Any?>>(), report["items"])
    }

    @Test
    fun `隔离失败与读失败不会被提前返回清零`() {
        val report = DrainReport.earlyReturn(
            pending = 34,
            legacyPending = 2,
            error = "keystore_unavailable",
            corrupt = 1,
            quarantineFailed = 2,
            readFailed = 3,
            unknownFailed = 4,
            legacyError = "legacy_progress_unwritable",
            legacyHalted = true,
            legacyHeldBack = 2,
        )

        assertEquals(1, report["corrupt"])
        assertEquals(2, report["quarantineFailed"])
        assertEquals(3, report["readFailed"])
        assertEquals(4, report["unknownFailed"])
        assertTrue(report.containsKey("unknownFailed"))
    }

    @Test
    fun `什么都没发生时不生成虚构计数`() {
        val report = DrainReport.earlyReturn(
            pending = 0,
            legacyPending = 0,
            error = "keystore_unavailable",
        )

        assertEquals(0, report["corrupt"])
        assertEquals(0, report["quarantineFailed"])
        assertEquals(0, report["readFailed"])
        assertEquals(0, report["unknownFailed"])
        assertEquals(0, report["legacyHeldBack"])
        assertEquals(false, report["legacyHalted"])
        assertEquals(null, report["legacyError"])
    }

    @Test
    fun `报告字段齐全，Dart 侧不会读到缺省的键`() {
        val report = DrainReport.earlyReturn(
            pending = 1,
            legacyPending = 0,
            error = "drain_failed",
        )

        for (key in listOf(
            "items", "corrupt", "quarantineFailed", "readFailed", "unknownFailed",
            "pending", "legacyPending", "legacyError", "legacyHalted",
            "legacyHeldBack", "quarantinePruneDeferred", "quarantinePruneFailed",
            "idMissing", "idMismatch", "error",
        )) {
            assertTrue("缺字段 $key 会让 Dart 侧按 0 处理，等于悄悄改口径", report.containsKey(key))
        }
        assertFalse(report.containsKey("legacyFatal"))
    }

    @Test
    fun `为保住恢复证据而没裁到上限，要如实带出这个取舍`() {
        val deferred = DrainReport.earlyReturn(
            pending = 2,
            legacyPending = 3,
            error = "keystore_unavailable",
            legacyError = "legacy_progress_truncated",
            legacyHalted = true,
            quarantinePruneDeferred = true,
        )

        assertEquals(
            "删了证据就等于把可恢复变成不可恢复，界面必须知道这次没按容量清理",
            true,
            deferred["quarantinePruneDeferred"],
        )
        // 没发生的事不许编。
        assertEquals(false, DrainReport.earlyReturn(0, 0, "drain_failed")["quarantinePruneDeferred"])
    }

    @Test
    fun `清理失败与主动延后是两件事，不能混成一个字段`() {
        val failed = DrainReport.earlyReturn(
            pending = 2,
            legacyPending = 0,
            error = "keystore_unavailable",
            quarantinePruneFailed = true,
        )

        assertEquals(true, failed["quarantinePruneFailed"])
        assertEquals(
            "删除失败不代表超限，也不代表为了保护证据",
            false,
            failed["quarantinePruneDeferred"],
        )
    }

    @Test
    fun `身份异常也要带出去：提前返回不等于什么都没发生`() {
        val report = DrainReport.earlyReturn(
            pending = 3,
            legacyPending = 0,
            error = "keystore_unavailable",
            idMissing = 1,
            idMismatch = 2,
        )

        assertEquals(1, report["idMissing"])
        assertEquals(2, report["idMismatch"])
    }
}
