package cn.edu.cumt.taskflow

/**
 * 去掉模型输出开头的思考块（`<think>…</think>`）。
 *
 * ## 为什么要在桥里做
 *
 * Qwen3.5 的对话模板默认带思考段。实测（2026-12-03，模拟器，Qwen3.5-0.8B）
 * 直接生成出来的文本是：
 *
 * ```
 * <think>
 *
 * </think>
 *
 * 收到
 * ```
 *
 * 也就是说：即便是这么简单的一句，用户看到的第一眼也是 `</think>`。
 * 想关掉它需要在模板层传 `enable_thinking=false`，而
 * `llama_chat_apply_template` 只认内置的几个模板、不认这个参数
 * （b12939 的实现里没有 kwargs 通道）。所以第一版在**输出侧**过滤：
 * 把开头的思考段整段丢弃，界面拿到的就是正文。
 *
 * ## 为什么是"流式安全"的
 *
 * 过滤必须能处理"标签被 token 切开"的情况：`<thi` + `nk>` 是两个 token。
 * 所以开头不能立刻输出，要先攒够能判断的字符数；判明不是思考段就原样放行，
 * 判明是就整段丢弃直到闭合标签。
 *
 * 局限（写在这里，避免以后被当成"已经支持关闭思考"）：
 * - 只处理**开头**的思考块；正文中间出现的不动；
 * - 思考阶段的 token 仍然被生成，**耗时并没有省下来**，省下的只是显示。
 */
class ThinkTagStripper(
    private val onText: (String) -> Unit,
) {
    private enum class State { UNDECIDED, PASS, IN_THINK }

    private var state = State.UNDECIDED
    private val buffer = StringBuilder()

    /** 刚跳过一个思考段：正文前的空行要去掉，否则界面顶部空一块。 */
    private var trimLeadingBlank = false

    fun accept(piece: String) {
        if (piece.isEmpty()) {
            return
        }
        when (state) {
            State.PASS -> emit(piece)
            State.UNDECIDED -> {
                buffer.append(piece)
                decide()
            }
            State.IN_THINK -> {
                buffer.append(piece)
                drainThink()
            }
        }
    }

    /** 生成结束：决定没决定的、丢弃没闭合的思考段。 */
    fun finish() {
        when (state) {
            State.UNDECIDED -> {
                // 一直没攒到能判断的长度：按普通文本处理，不能吞字。
                if (buffer.isNotEmpty()) {
                    onText(buffer.toString())
                    buffer.setLength(0)
                }
                state = State.PASS
            }
            State.IN_THINK -> {
                // 思考段没闭口（被 maxTokens 截断）：里面是草稿，不该给用户看。
                buffer.setLength(0)
            }
            State.PASS -> Unit
        }
    }

    private fun decide() {
        val raw = buffer.toString()
        val trimmed = raw.trimStart()

        // 顺序不能反：先判"已经完整匹配"，再判"只是前缀"。
        // 反过来写会让恰好等于 "<think>" 的情况被当成前缀一直等下去。
        if (trimmed.startsWith(OPEN)) {
            buffer.setLength(0)
            buffer.append(trimmed.substring(OPEN.length))
            state = State.IN_THINK
            drainThink()
            return
        }
        // 还不足以判断：可能是 "<think>" 的一段前缀，继续等下一个 token。
        if (trimmed.length < OPEN.length && OPEN.startsWith(trimmed)) {
            return
        }
        // 不是思考段：原样放行（保留原有空白，别顺手改格式）。
        buffer.setLength(0)
        state = State.PASS
        onText(raw)
    }

    private fun drainThink() {
        val text = buffer.toString()
        val end = text.indexOf(CLOSE)
        if (end >= 0) {
            val rest = text.substring(end + CLOSE.length)
            buffer.setLength(0)
            state = State.PASS
            trimLeadingBlank = true
            if (rest.isNotEmpty()) {
                emit(rest)
            }
            return
        }
        // 没闭合：只保留末尾几个字符，防止 "</think>" 被 token 切开。
        if (text.length > CLOSE.length) {
            val keep = text.substring(text.length - CLOSE.length)
            buffer.setLength(0)
            buffer.append(keep)
        }
    }

    private fun emit(piece: String) {
        if (!trimLeadingBlank) {
            onText(piece)
            return
        }
        val trimmed = piece.trimStart('\r', '\n', ' ', '\t')
        if (trimmed.isEmpty()) {
            return
        }
        trimLeadingBlank = false
        onText(trimmed)
    }

    private companion object {
        const val OPEN = "<think>"
        const val CLOSE = "</think>"
    }
}
