package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 字节级 BPE 会把一个汉字切成多个 token，单个 token 不是合法 UTF-8。
 *
 * 第一版直接对每个 token 调 `NewStringUTF`，真机结果就是
 * `completionTokens=5` 但文本为空。这一组测试钉住"攒够再吐"的行为，
 * 防止再退回逐 token 转字符串。
 */
class Utf8ChunkDecoderTest {

    private fun bytesOf(text: String): ByteArray = text.toByteArray(Charsets.UTF_8)

    @Test
    fun `纯 ASCII 一次到达：原样返回`() {
        val decoder = Utf8ChunkDecoder()
        assertEquals("hello", decoder.push(bytesOf("hello")))
        assertEquals("", decoder.flush())
    }

    @Test
    fun `汉字被切成两段：第一段不吐字，第二段补齐后整字输出`() {
        val bytes = bytesOf("好") // E5 A5 BD
        val decoder = Utf8ChunkDecoder()

        assertEquals("", decoder.push(bytes.copyOfRange(0, 2)))
        assertEquals("好", decoder.push(bytes.copyOfRange(2, 3)))
    }

    @Test
    fun `汉字被切成三段：前两次都不吐字`() {
        val bytes = bytesOf("任")
        val decoder = Utf8ChunkDecoder()

        assertEquals("", decoder.push(bytes.copyOfRange(0, 1)))
        assertEquals("", decoder.push(bytes.copyOfRange(1, 2)))
        assertEquals("任", decoder.push(bytes.copyOfRange(2, 3)))
    }

    @Test
    fun `前面完整的字立刻吐出，尾部半个字留到下一段`() {
        // "收到" 的最后一个字节切掉，模拟 token 边界落在字符中间
        val full = bytesOf("收到")
        val decoder = Utf8ChunkDecoder()

        val first = decoder.push(full.copyOfRange(0, full.size - 1))
        assertEquals("收", first)

        assertEquals("到", decoder.push(full.copyOfRange(full.size - 1, full.size)))
    }

    @Test
    fun `生成被截断时 flush 交出残留，不丢字`() {
        val bytes = bytesOf("断")
        val decoder = Utf8ChunkDecoder()

        assertEquals("", decoder.push(bytes.copyOfRange(0, 2)))
        // 后面没有字节了：flush 至少要给出一个替换字符，而不是什么都不给
        assertEquals(1, decoder.flush().length)
    }

    @Test
    fun `非法字节不抛异常，按替换字符处理`() {
        val decoder = Utf8ChunkDecoder()
        // 0xFF 在任何位置都是非法的
        val out = decoder.push(byteArrayOf(0xFF.toByte(), 0x41))
        assertTrue(out.isNotEmpty())
        assertTrue(out.contains('A'))
    }

    @Test
    fun `TokenTextCollector 的全文与逐段回调拼起来一致`() {
        val pieces = mutableListOf<String>()
        val collector = TokenTextCollector { pieces.add(it) }
        val text = "明天上午九点开会"
        val bytes = bytesOf(text)

        // 逐字节喂，模拟最碎的 token 切分
        for (b in bytes) {
            collector.accept(byteArrayOf(b))
        }
        collector.finish()

        assertEquals(text, collector.text)
        assertEquals(text, pieces.joinToString(""))
    }

    @Test
    fun `空 chunk 不影响状态`() {
        val decoder = Utf8ChunkDecoder()
        assertEquals("", decoder.push(ByteArray(0)))
        assertEquals("好", decoder.push(bytesOf("好")))
    }
}
