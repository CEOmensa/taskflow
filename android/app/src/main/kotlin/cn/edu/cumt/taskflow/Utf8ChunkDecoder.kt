package cn.edu.cumt.taskflow

/**
 * 增量 UTF-8 解码器。
 *
 * ## 为什么必须切在字节层
 *
 * Qwen 这类模型用的是**字节级 BPE**：一个汉字（UTF-8 三字节）会被切成两个
 * 甚至三个 token，每个 token 只带半个字符。原生层如果直接对每个 token 做
 * `NewStringUTF`，拿到的是非法 UTF-8 序列，结果要么是空串、要么是一堆
 * 替换字符——实测第一版就是这个现象：`completionTokens=5`，但 `text` 是空的。
 *
 * 所以原生层只负责把**原始字节**送回 Kotlin，由这里按"攒够一个完整字符再吐"
 * 的方式拼接。这样既不会吞字，也不会把半个汉字当乱码显示出来。
 *
 * 不依赖 Android 类，可以直接在 JVM 单测里跑（见 `Utf8ChunkDecoderTest`）。
 */
class Utf8ChunkDecoder {

    /** 上一个 chunk 末尾没拼完的字节，最多 3 个。 */
    private var pending: ByteArray = ByteArray(0)

    /** 喂一段字节，返回这段之后"已经完整"的文本；可能为空串。 */
    fun push(chunk: ByteArray): String {
        if (chunk.isEmpty()) {
            return ""
        }
        val buffer: ByteArray =
            if (pending.isEmpty()) chunk else pending + chunk

        val cut = completePrefixLength(buffer)
        pending = if (cut >= buffer.size) {
            ByteArray(0)
        } else {
            buffer.copyOfRange(cut, buffer.size)
        }
        if (cut == 0) {
            return ""
        }
        // 非法序列交给 UTF-8 解码器换成 U+FFFD，不抛异常——
        // 这里宁可显示一个替换字符，也不要因为一个坏字节整段消失。
        return String(buffer, 0, cut, Charsets.UTF_8)
    }

    /**
     * 生成结束时调用：把残留的不完整序列也交出去（通常是被 maxTokens 截断
     * 在字符中间）。不 flush 的话，界面上会比实际少一个字，而 token 计数
     * 又对不上，排查时会误以为是采样出了问题。
     */
    fun flush(): String {
        if (pending.isEmpty()) {
            return ""
        }
        val text = String(pending, Charsets.UTF_8)
        pending = ByteArray(0)
        return text
    }

    private fun completePrefixLength(buffer: ByteArray): Int {
        // 从尾部往回跳过多字节字符的后续字节（10xxxxxx），落到最后一个
        // 起始字节上，再判断它需要的总长度是否已经凑齐。
        var index = buffer.size - 1
        var continuations = 0
        while (index >= 0 && (buffer[index].toInt() and 0xC0) == 0x80) {
            index--
            continuations++
        }
        if (index < 0) {
            // 整段都是后续字节：没有起始字节，先全部留着等下一个 chunk。
            // 但如果攒到 3 个以上还等不到，说明数据本身就是坏的，别再无限攒。
            return if (buffer.size >= 3) buffer.size else 0
        }
        val lead = buffer[index].toInt() and 0xFF
        val needed = when {
            lead < 0x80 -> 1
            lead and 0xE0 == 0xC0 -> 2
            lead and 0xF0 == 0xE0 -> 3
            lead and 0xF8 == 0xF0 -> 4
            else -> 1 // 非法起始字节，按单字节处理，让解码器替换掉
        }
        val present = continuations + 1
        return if (present < needed) index else buffer.size
    }
}

/**
 * 累积 token 字节并产出文本；同时维护"到目前为止的全文"。
 *
 * 单独抽出来是为了让 `doGenerate` 只管调 JNI，不把拼接逻辑和通道调用
 * 搅在一起。
 */
class TokenTextCollector(
    private val onText: (String) -> Unit,
) {
    private val decoder = Utf8ChunkDecoder()
    private val builder = StringBuilder()

    /** 到目前为止的全文。 */
    val text: String get() = builder.toString()

    fun accept(bytes: ByteArray) {
        emit(decoder.push(bytes))
    }

    /** 生成结束，交出残留。 */
    fun finish() {
        emit(decoder.flush())
    }

    private fun emit(piece: String) {
        if (piece.isEmpty()) {
            return
        }
        builder.append(piece)
        onText(piece)
    }
}
