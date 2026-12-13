package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Qwen3.5 默认会吐 `<think>…</think>`。界面不该看到它，而且标签会被 token 切开
 * （`<thi` + `nk>`），所以过滤必须能处理半截标签。
 */
class ThinkTagStripperTest {

    private fun run(vararg pieces: String): String {
        val out = StringBuilder()
        val stripper = ThinkTagStripper { out.append(it) }
        pieces.forEach { stripper.accept(it) }
        stripper.finish()
        return out.toString()
    }

    @Test
    fun `完整思考段被整段丢掉，只留正文`() {
        assertEquals(
            "收到",
            run("<think>\n\n</think>\n\n收到"),
        )
    }

    @Test
    fun `标签被切成多个 token 也能认出来`() {
        assertEquals(
            "收到",
            run("<thi", "nk>", "\n\n", "</thi", "nk>", "\n\n", "收", "到"),
        )
    }

    @Test
    fun `没有思考段时一个字符都不改`() {
        assertEquals("收到！", run("收", "到", "！"))
    }

    @Test
    fun `普通文本里恰好有尖括号也不会被误吞`() {
        assertEquals("a<b 和 c>d", run("a<b 和 c>d"))
    }

    @Test
    fun `思考段没闭合（被截断）时不把草稿吐出去`() {
        assertEquals("", run("<think>", "正在想", "……"))
    }

    @Test
    fun `思考段之后有正文且未闭合：正文也一并丢弃（无法区分）`() {
        // 这是有意的取舍：宁可不显示，也不把半截推理当答案。
        assertEquals("", run("<think>想了一半"))
    }

    @Test
    fun `开头就是正文但前缀像标签：判明后完整输出`() {
        // "<th" 是 "<think>" 的前缀，必须等下一个片段再判断。
        assertEquals("<the end", run("<th", "e end"))
    }

    @Test
    fun `闭合标签后紧跟正文时不丢第一个字`() {
        assertEquals("好", run("<think>x</think>好"))
    }

    @Test
    fun `闭合标签本身被截断成半截时不显示残留`() {
        // maxTokens 用尽时最后一段可能正好停在 "</thi"。这半截既不是正文，
        // 也不该让用户看到；finish 时必须丢掉。
        assertEquals("", run("<think>想了很久</thi"))
        assertEquals("", run("<think>想了很久</thi", "nk"))
    }

    @Test
    fun `开口标签没写完就结束：按普通文本输出，不吞字`() {
        // "<thi" 只是 "<think>" 的前缀。生成结束时必须原样给出，
        // 否则用户输入里恰好以 "<thi" 开头的内容会凭空消失。
        assertEquals("<thi", run("<thi"))
        assertEquals("<", run("<"))
    }

    @Test
    fun `思考段中途被用户停止：已生成的草稿不出现在输出里`() {
        val out = StringBuilder()
        val stripper = ThinkTagStripper { out.append(it) }
        stripper.accept("<think>")
        stripper.accept("用户问的是明天开会")
        // 用户点了停止：不再 accept，直接 finish。
        stripper.finish()
        assertEquals("", out.toString())
    }

    @Test
    fun `正文中间出现的 think 标签不动（只处理开头）`() {
        // 已知局限：只过滤开头的思考段。写死成测试，避免以后被误认为
        // "全文过滤"。
        assertEquals(
            "先看代码<think>再改</think>",
            run("先看代码<think>再改</think>"),
        )
    }

    @Test
    fun `空片段不改变状态`() {
        assertEquals("收到", run("", "<think>", "", "</think>", "", "收到"))
    }

    @Test
    fun `思考段前有空行时也认得出来`() {
        assertEquals("收到", run("\n\n<think>x</think>收到"))
    }
}
