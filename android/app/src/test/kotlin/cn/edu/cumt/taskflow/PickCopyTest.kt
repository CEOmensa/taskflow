package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.io.InputStream

/**
 * 选图复制的上限与异常清理（P4b 验收补充）。
 *
 * 全部跑在 JVM 上：被测函数 [copyPickedImage] 刻意不依赖任何 Android 类，
 * 所以不需要模拟器，也不需要真 ContentProvider。
 */
class PickCopyTest {

    @get:Rule
    val temp = TemporaryFolder()

    /** 把"提供方报告的大小"带进测试，但被测函数根本不接收它——这正是要点。 */
    private class ReportedInput(bytes: ByteArray, val reportedSize: Long) :
        ByteArrayInputStream(bytes)

    /** 读满 [okBytes] 后抛错，模拟复制中途 ContentProvider 读失败。 */
    private class FailingInput(
        private val okBytes: Int,
        private val boom: IOException = IOException("read failed"),
    ) : InputStream() {
        private var delivered = 0

        override fun read(): Int {
            if (delivered >= okBytes) throw boom
            delivered++
            return 0x41
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (len == 0) return 0
            if (delivered >= okBytes) throw boom
            val n = minOf(len, okBytes - delivered)
            java.util.Arrays.fill(b, off, off + n, 0x41.toByte())
            delivered += n
            return n
        }
    }

    private fun target() = File(temp.root, "pick-test.jpg")

    /** 造一份"用户原图"，用来核对任何失败路径都不会删它。 */
    private fun original(bytes: Int): File =
        temp.newFile("original-photo.jpg").also { it.writeBytes(ByteArray(bytes) { 0x42 }) }

    @Test
    fun `恰好 20 MiB 复制成功且字节数正确`() {
        val data = ByteArray(PICK_MAX_BYTES.toInt()) { 0x37 }
        val out = target()
        val copied = ReportedInput(data, PICK_MAX_BYTES).use { copyPickedImage(it, out) }

        assertEquals(PICK_MAX_BYTES, copied)
        assertTrue(out.isFile)
        assertEquals(PICK_MAX_BYTES, out.length())
    }

    @Test
    fun `超过上限立即停止并删除残片_用户原图保留`() {
        val originalFile = original(64)
        val data = ByteArray(PICK_MAX_BYTES.toInt() + 1) { 0x37 }
        val out = target()

        try {
            copyPickedImage(ByteArrayInputStream(data), out)
            fail("超过 20 MiB 应该抛 PickTooLargeException")
        } catch (e: PickTooLargeException) {
            // 明确的可识别错误，不能退化成笼统的 copy_failed。
            assertTrue(e.message!!.contains("20 MiB"))
        }

        assertFalse("本次创建的临时残片必须当场删掉", out.exists())
        assertTrue("用户的原图不能被删", originalFile.isFile)
        assertEquals(64, originalFile.length())
    }

    @Test
    fun `超限时超出的字节一个都不落盘`() {
        // 让删除失败，残片才会留下来供我们量长度。
        val data = ByteArray(PICK_MAX_BYTES.toInt() + 4096) { 0x37 }
        val out = target()
        try {
            copyPickedImage(ByteArrayInputStream(data), out, deleteTemp = { false })
            fail("应该超限")
        } catch (_: PickTooLargeException) {
            // 预期
        }
        assertTrue(out.isFile)
        assertEquals("最多写到上限，不能多写一个字节", PICK_MAX_BYTES, out.length())
    }

    @Test
    fun `文件大小未知时仍按实际字节判定`() {
        // reportedSize = -1 模拟 ContentProvider 不提供 SIZE 列。
        val small = ByteArray(1024)
        val outSmall = target()
        val copied = ReportedInput(small, -1).use { copyPickedImage(it, outSmall) }
        assertEquals(1024L, copied)

        // 同样"未知大小"，实际内容超限也必须拦住。
        val big = ByteArray(PICK_MAX_BYTES.toInt() + 1)
        val outBig = File(temp.root, "pick-big.jpg")
        try {
            copyPickedImage(ReportedInput(big, -1), outBig)
            fail("未知大小不能绕过上限")
        } catch (_: PickTooLargeException) {
            // 预期
        }
        assertFalse(outBig.exists())
    }

    @Test
    fun `提供方报告大小与实际不符时以实际为准`() {
        // 谎报 1 字节，实际超限：必须拦住。
        val lying = ByteArray(PICK_MAX_BYTES.toInt() + 1) { 0x11 }
        val out1 = target()
        val input1 = ReportedInput(lying, 1)
        assertNotEquals(input1.reportedSize, lying.size.toLong())
        try {
            copyPickedImage(input1, out1)
            fail("报告大小不能覆盖实际字节数")
        } catch (_: PickTooLargeException) {
            // 预期
        }
        assertFalse(out1.exists())

        // 谎报极大，实际只有 1 KiB：必须正常成功。
        val tiny = ByteArray(1024)
        val out2 = File(temp.root, "pick-tiny.jpg")
        val input2 = ReportedInput(tiny, Long.MAX_VALUE)
        assertNotEquals(input2.reportedSize, tiny.size.toLong())
        assertEquals(1024L, copyPickedImage(input2, out2))
        assertEquals(1024L, out2.length())
    }

    @Test
    fun `复制中途失败立即删除残片_用户原图保留`() {
        val originalFile = original(64)
        val out = target()
        try {
            FileInputStream(originalFile).use { input ->
                copyPickedImage(FailingInput(okBytes = 1024), out)
            }
            fail("中途读失败应该抛 IOException")
        } catch (e: IOException) {
            assertTrue(e.message!!.contains("read failed"))
        }
        assertFalse("半截明文必须当场删除", out.exists())
        assertTrue(originalFile.isFile)
        assertEquals(64, originalFile.length())
    }

    @Test
    fun `临时文件删除失败时仍抛原异常且不动用户原图`() {
        val originalFile = original(64)
        val out = target()
        var deleteCalls = 0
        try {
            copyPickedImage(FailingInput(okBytes = 1024), out, deleteTemp = {
                deleteCalls++
                false // 模拟删不掉
            })
            fail("删除失败不能吞掉原来的读错误")
        } catch (e: IOException) {
            assertTrue(e.message!!.contains("read failed"))
        }
        assertEquals("必须尽过一次删除", 1, deleteCalls)
        assertTrue("删不掉就留着，交给启动时的 sweepCache 兜底", out.isFile)
        assertTrue(originalFile.isFile)
        assertEquals(64, originalFile.length())
    }

    // ---- 取消（模型导入用同一套复制实现） ----------------------------------

    @Test
    fun `复制中途取消_立刻停止并删除残片`() {
        val originalFile = original(64)
        val total = 4 * 1024 * 1024
        val data = ByteArray(total) { 0x37 }
        val out = target()
        var chunks = 0

        try {
            copyPickedImage(
                ByteArrayInputStream(data),
                out,
                shouldCancel = {
                    chunks++
                    // 第 3 块开始要求取消：已经写了 2 × 64 KiB
                    chunks >= 3
                },
            )
            fail("取消应该抛 PickCancelledException")
        } catch (e: PickCancelledException) {
            assertTrue(e.message!!.contains("cancelled"))
        }

        assertFalse("取消后不能留下半截临时文件", out.exists())
        assertTrue("用户选的原文件不能被删", originalFile.isFile)
    }

    @Test
    fun `取消的上限是一块_不会先把整份拷完再停`() {
        val data = ByteArray(8 * 1024 * 1024) { 0x5A }
        val out = target()
        var reads = 0

        try {
            copyPickedImage(
                ByteArrayInputStream(data),
                out,
                // 让删除失败，残片才会留下供我们量长度
                deleteTemp = { false },
                shouldCancel = { reads++ >= 1 },
            )
            fail("应该取消")
        } catch (_: PickCancelledException) {
            // 预期
        }

        assertTrue(out.isFile)
        // 第 1 次调用返回 false → 拷 1 块；第 2 次调用返回 true → 停。
        assertEquals("只允许写一块（64 KiB）", 64L * 1024L, out.length())
    }

    @Test
    fun `没有要求取消时行为不变`() {
        val data = ByteArray(300 * 1024) { 0x11 }
        val out = target()
        val copied = copyPickedImage(
            ByteArrayInputStream(data),
            out,
            shouldCancel = { false },
        )
        assertEquals(data.size.toLong(), copied)
        assertEquals(data.size.toLong(), out.length())
    }

    @Test
    fun `进度回调单调递增且末值等于总字节数`() {
        val data = ByteArray(200 * 1024) { 0x22 }
        val out = target()
        val seen = mutableListOf<Long>()
        val copied = copyPickedImage(
            ByteArrayInputStream(data),
            out,
            onProgress = { seen.add(it) },
        )

        assertTrue("至少要回调一次", seen.isNotEmpty())
        assertEquals("末值必须等于返回值", copied, seen.last())
        assertEquals("末值必须等于文件长度", out.length(), seen.last())
        for (i in 1 until seen.size) {
            assertTrue("进度不能倒退", seen[i] > seen[i - 1])
        }
    }
}
