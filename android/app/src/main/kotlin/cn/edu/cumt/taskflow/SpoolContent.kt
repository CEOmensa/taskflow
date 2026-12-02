package cn.edu.cumt.taskflow

import java.math.BigDecimal
import org.json.JSONObject

/**
 * 暂存副本与旧行是不是**同一条内容**。
 *
 * ## 为什么需要它
 *
 * V2.18.7 之前，生产实现判断"这份副本能不能当这一行的归宿"时，只做两件事：
 * 用 AES-GCM 解开（证明密文完整），再比对 JSON 里的 `entryId`（证明它自称是
 * 这一条）。这两点合起来证明的是「能解密、并且写着这个名字」——**正文可以是
 * 任何东西**。进度不可信的重建路径一旦据此认定"每行都有归宿"，就会删掉
 * `spool.bin`，而它才是唯一完好的那份内容。
 *
 * 这里把判据补上：拿**旧行解码出来的明文**当期望值，逐字段比。
 *
 * ## 比较口径（明确写出来，避免"因为比较方式被静默忽略"）
 *
 * - `entryId`：**只在顶层**不比。它是迁移时由 `decode()` 统一写入的字段（旧
 *   格式的行里没有），两侧都写成同一行的 ID，比它等于比文件名。**嵌套对象与
 *   数组里的 `entryId` 是内容本身**，差异必须被发现（V2.18.9 修）。
 * - 其余所有字段：必须**两边都存在**、且值相同。少一个、多一个都算不同。
 * - 对象：按键逐个比，**与键的出现顺序无关**（序列化顺序不是内容）。
 * - 数组：按位置逐个比，**顺序不同就是不同**（群聊消息行的顺序是内容）。
 * - 数字：比**字面量本身**，按十进制精确值判等。`100` / `100L` / `100.0` /
 *   `1e3` 与 `1000` 算同一个值（JSON 没有整型与浮点的区别）；但
 *   `9007199254740993` 与 `…992`、`0.1000000000000000001` 与 `0.1`、
 *   `100` 与 `100.0000000000000000001` 是**不同**的。
 * - 空字节、非 JSON、JSON 后面还挂着别的东西：一律"不同"。
 *   **读不出来不等于内容一样。**
 *
 * ## 为什么不用 `JSONObject` 解析数字（V2.18.9 的设备结论）
 *
 * 这里一度是"用 `org.json` 解析成 `Number`，再用 `BigDecimal` 比"。但解析这一步
 * 在 Android 上是**有损**的：系统 `org.json` 会把 `0.1000000000000000001` 和
 * `92233720368547758070` 直接转成 `Double`，`BigDecimal` 拿到的只是舍入后的值，
 * 原始位数在比较之前就没了（`tools/numeric_probe` 第 1 节可复现）。
 * JVM 测试用的 `org.json:json` 保留 `BigDecimal`，所以这条缺陷在 JVM 上是隐形的。
 *
 * 现在改成自己按 JSON 语法走一遍，**数字只保留原文**，不转成任何浮点类型；
 * 判等用 `BigDecimal` 比字面量，两个平台的行为因此一致。
 *
 * 这个对象除 `withEntryId` 里的 `JSONObject.quote` 外不依赖 `org.json`，
 * 所以能在单元测试与设备探针里直接跑：验的是**生产这一段比较逻辑**，不是替身。
 * 解密与认证不在这里，见交付文档的分工说明。
 */
object SpoolContent {

    /** 迁移时必然写入、因此不参与比较的字段（仅顶层）。 */
    const val ENTRY_ID = "entryId"

    /** 嵌套深度上限：超过就当读不出来。正常通知的 JSON 远浅于此。 */
    private const val MAX_DEPTH = 64

    /**
     * [copy] 是暂存副本**解出来的明文**，[expected] 是旧行**解出来的明文**。
     *
     * 两者都只在"已经成功解密"的前提下传进来；任何一个解不开，调用方应当
     * 报告"核对不了"，而不是传空字节进来碰运气——空字节在这里一律判不同。
     *
     * 传进来的必须是**解密原文**，不能是解析后重新序列化的结果：重写一遍
     * 数字就已经舍入了（见 [withEntryId] 的说明）。
     */
    fun same(copy: ByteArray, expected: ByteArray): Boolean {
        if (copy.isEmpty() || expected.isEmpty()) {
            return false
        }
        val left = parse(String(copy, Charsets.UTF_8)) ?: return false
        val right = parse(String(expected, Charsets.UTF_8)) ?: return false
        return sameNode(left, right, skipEntryId = true)
    }

    /**
     * 把 `entryId` 补成**唯一一个**顶层字段，**其它字节一个都不动**。
     *
     * 迁移写副本时要让"迁移出来的条目和正常收取的条目在暂存里长得一样"，
     * 所以解密成功后得补一个 `entryId`。这里只能做文本级插入：
     * `JSONObject(...).put(...).toString()` 会把整份内容重新序列化，而 Android
     * 的系统 `org.json` 在解析阶段就把 `0.1000000000000000001` 变成了
     * `Double 0.1`，重写一次原文就没了——副本随后与旧行比正文时，两份不同的
     * 内容就可能比成相同。设备探针第 2 节记录了这次往返。
     *
     * 三种情形（顶层 `entryId` 的个数按 JSON 成员的写法数，不看嵌套）：
     *
     * - 没有：插到对象开头（保持原来的行为与空白）；
     * - 有一个：只把**它的值**换成本行的 ID，键、位置、逗号、空白都不动；
     * - 有多个：第一个换值，其余连同前面的逗号删掉，保证结果里只有一个。
     *   旧格式的行可能自带 `entryId`，而 `same` 在顶层不比这个字段——
     *   留着两个的话，读出去的一侧只能随便取一个，"哪条是这一行"就说不清了。
     *
     * 嵌套对象/数组里的 `entryId` 是**正文**，一个字都不碰。
     *
     * 对象前后的空白（前导空格/换行、尾随换行）是合法的 JSON 外部空白：
     * 原样保留，不当成"读不出来"。
     *
     * 不是 JSON 对象、或者整份读不干净（除了空白还有尾巴）时返回 null，调用方
     * 按"内容不可用"处理：读不出来不等于内容一样。
     */
    fun withEntryId(rawJson: String, entryId: String): String? {
        val open = rawJson.indexOfFirst { !it.isWhitespace() }
        // 只处理对象：数组、标量拿不到"顶层字段"这个概念，交给调用方按坏内容处理。
        if (open < 0 || rawJson[open] != '{') {
            return null
        }
        // 走一遍完整的阅读器：既确认整份是合法对象，也拿到每个顶层成员的位置。
        val members = Reader(rawJson).members() ?: return null
        val quoted = JSONObject.quote(entryId)
        val field = "\"$ENTRY_ID\":$quoted"
        val ids = members.indices.filter { members[it].key == ENTRY_ID }

        if (ids.isEmpty()) {
            val head = rawJson.substring(0, open + 1)
            val tail = rawJson.substring(open + 1)
            var index = 0
            while (index < tail.length && tail[index].isWhitespace()) {
                index++
            }
            return if (index < tail.length && tail[index] == '}') {
                // 空对象：不能再补逗号，否则 {"entryId":"x",} 不是合法 JSON。
                "$head$field${tail.substring(index)}"
            } else {
                "$head$field,$tail"
            }
        }

        // 第一个就地换值；后面的连同分隔逗号一起删掉（它们前面一定还有成员）。
        val edits = ArrayList<Pair<IntRange, String>>(ids.size)
        edits.add(members[ids[0]].valueStart until members[ids[0]].valueEnd to quoted)
        for (position in 1 until ids.size) {
            val previous = members[ids[position] - 1]
            edits.add(previous.valueEnd until members[ids[position]].valueEnd to "")
        }
        val ordered = edits.sortedBy { it.first.first }
        val out = StringBuilder(rawJson.length + quoted.length)
        var cursor = 0
        for ((range, replacement) in ordered) {
            if (range.first < cursor) {
                // 位置重叠说明这份内容的结构超出了这里的假设：不猜，直接不认。
                return null
            }
            out.append(rawJson, cursor, range.first)
            out.append(replacement)
            cursor = range.last + 1
        }
        out.append(rawJson, cursor, rawJson.length)
        return out.toString()
    }

    // ------------------------------------------------------------ 解密之后

    /**
     * 解密出来的这一行，能不能当"已经补好 ID 的副本内容"用。
     *
     * [Unsupported] 与 [Corrupt] 必须分开，这是 V2.18.9 的收尾修正：旧版本用的
     * 是系统 `org.json`，它比这里的阅读器宽松得多（未加引号的键、单引号、
     * 尾逗号、尾部还挂着内容、BOM 都收）。这些旧行**原来读得出来**，不能因为
     * 新阅读器不认就把它们当成"密文损坏"——那样会走进隔离，把内容从队列里
     * 挪走。所以区分：
     *
     * - 系统 `org.json` 也读不出来：这一行确实不是 JSON 对象 → [Corrupt]；
     * - 系统读得出来、这里读不全：说不清 → [Unsupported]，保留原样、不隔离。
     */
    sealed class Prepared {
        class Ok(val text: String) : Prepared()

        object Corrupt : Prepared()

        object Unsupported : Prepared()
    }

    /**
     * 解密明文 → 可以写进暂存的副本内容。
     *
     * 对旧行的判定顺序是有意的：**先问系统能不能读**（那是旧版本真正的读法），
     * 再问这里的阅读器能不能处理。反过来的话，"系统能读、我们读不全"会被
     * 报成损坏。
     */
    fun prepare(rawJson: String, entryId: String): Prepared {
        val readable = try {
            JSONObject(rawJson)
            true
        } catch (_: Exception) {
            false
        }
        if (!readable) {
            return Prepared.Corrupt
        }
        val withId = withEntryId(rawJson, entryId) ?: return Prepared.Unsupported
        return Prepared.Ok(withId)
    }

    // ------------------------------------------------------------ 解析

    /** 解析结果。数字只留 [Num.literal] 原文，绝不转成 Double/Float。 */
    private sealed class Node {
        class Obj(val members: List<Pair<String, Node>>) : Node()
        class Arr(val items: List<Node>) : Node()
        class Str(val value: String) : Node()
        class Num(val literal: String) : Node()
        class Lit(val token: String) : Node()
    }

    private fun parse(text: String): Node? = Reader(text).document()

    /**
     * 够用就好的 JSON 阅读器：只负责"结构 + 原始字面量"。
     *
     * 不追求比 `org.json` 更严格（比如前导零、`+1` 这类写法这里也收），
     * 因为两侧走的是同一个阅读器；真正要保证的是**数字不进浮点**、
     * 以及"有尾巴就整份不认"。
     */
    private class Reader(private val text: String) {
        private var at = 0

        /** 顶层成员在原文里的位置：改 `entryId` 时只动这些区间。 */
        class Member(
            val key: String,
            val valueStart: Int,
            val valueEnd: Int,
        )

        /**
         * 按"整份是一个对象"读一遍，返回顶层成员的区间。
         *
         * 值本身不保留（[value] 走一遍只是为了校验），所以数字同样不进浮点、
         * 也不改写原文。读不干净（尾巴、非对象）返回 null。
         */
        fun members(): List<Member>? {
            // 对象前后的空白是合法的 JSON 外部空白：前导空白不能当成"不是对象"。
            skipSpace()
            if (!take('{')) {
                return null
            }
            val found = ArrayList<Member>()
            skipSpace()
            if (peek() == '}') {
                at++
                return closed(found)
            }
            while (true) {
                skipSpace()
                val key = string() ?: return null
                skipSpace()
                if (!take(':')) {
                    return null
                }
                skipSpace()
                val valueStart = at
                if (value(0) == null) {
                    return null
                }
                found.add(Member(key, valueStart, at))
                skipSpace()
                when (peek()) {
                    ',' -> at++
                    '}' -> {
                        at++
                        return closed(found)
                    }
                    else -> return null
                }
            }
        }

        /** 对象之后还有内容：这不是"一份完整的对象"，位置也就没有意义了。 */
        private fun closed(members: List<Member>): List<Member>? {
            skipSpace()
            return if (at == text.length) members else null
        }

        fun document(): Node? {
            val value = value(0) ?: return null
            skipSpace()
            // 尾部还有内容：这不是"一份完整的 JSON"，不能当证据。
            return if (at == text.length) value else null
        }

        private fun value(depth: Int): Node? {
            if (depth > MAX_DEPTH) {
                return null
            }
            skipSpace()
            if (at >= text.length) {
                return null
            }
            return when (text[at]) {
                '{' -> obj(depth)
                '[' -> array(depth)
                '"' -> string()?.let { Node.Str(it) }
                't' -> literal("true")
                'f' -> literal("false")
                'n' -> literal("null")
                else -> number()
            }
        }

        private fun obj(depth: Int): Node? {
            if (!take('{')) {
                return null
            }
            val members = ArrayList<Pair<String, Node>>()
            skipSpace()
            if (peek() == '}') {
                at++
                return Node.Obj(members)
            }
            while (true) {
                skipSpace()
                val key = string() ?: return null
                skipSpace()
                if (!take(':')) {
                    return null
                }
                val item = value(depth + 1) ?: return null
                members.add(key to item)
                skipSpace()
                when (peek()) {
                    ',' -> at++
                    '}' -> {
                        at++
                        return Node.Obj(members)
                    }
                    else -> return null
                }
            }
        }

        private fun array(depth: Int): Node? {
            if (!take('[')) {
                return null
            }
            val items = ArrayList<Node>()
            skipSpace()
            if (peek() == ']') {
                at++
                return Node.Arr(items)
            }
            while (true) {
                val item = value(depth + 1) ?: return null
                items.add(item)
                skipSpace()
                when (peek()) {
                    ',' -> at++
                    ']' -> {
                        at++
                        return Node.Arr(items)
                    }
                    else -> return null
                }
            }
        }

        private fun string(): String? {
            if (!take('"')) {
                return null
            }
            val out = StringBuilder()
            while (at < text.length) {
                val char = text[at++]
                if (char == '"') {
                    return out.toString()
                }
                if (char != '\\') {
                    out.append(char)
                    continue
                }
                if (at >= text.length) {
                    return null
                }
                when (val escape = text[at++]) {
                    '"' -> out.append('"')
                    '\\' -> out.append('\\')
                    '/' -> out.append('/')
                    'b' -> out.append('\b')
                    'f' -> out.append('\u000C')
                    'n' -> out.append('\n')
                    'r' -> out.append('\r')
                    't' -> out.append('\t')
                    'u' -> {
                        val code = hex4() ?: return null
                        out.append(code.toChar())
                    }
                    else -> return null
                }
            }
            return null
        }

        private fun hex4(): Int? {
            if (at + 4 > text.length) {
                return null
            }
            var value = 0
            for (offset in 0 until 4) {
                val digit = Character.digit(text[at + offset], 16)
                if (digit < 0) {
                    return null
                }
                value = value * 16 + digit
            }
            at += 4
            return value
        }

        private fun number(): Node? {
            val start = at
            if (peek() == '-') {
                at++
            }
            val integerStart = at
            while (at < text.length && text[at] in '0'..'9') {
                at++
            }
            if (at == integerStart) {
                at = start
                return null
            }
            if (peek() == '.') {
                at++
                val fractionStart = at
                while (at < text.length && text[at] in '0'..'9') {
                    at++
                }
                if (at == fractionStart) {
                    at = start
                    return null
                }
            }
            if (peek() == 'e' || peek() == 'E') {
                at++
                if (peek() == '+' || peek() == '-') {
                    at++
                }
                val exponentStart = at
                while (at < text.length && text[at] in '0'..'9') {
                    at++
                }
                if (at == exponentStart) {
                    at = start
                    return null
                }
            }
            return Node.Num(text.substring(start, at))
        }

        private fun literal(word: String): Node? {
            if (!text.startsWith(word, at)) {
                return null
            }
            at += word.length
            return Node.Lit(word)
        }

        private fun skipSpace() {
            while (at < text.length && text[at].isWhitespace()) {
                at++
            }
        }

        private fun peek(): Char = if (at < text.length) text[at] else '\u0000'

        private fun take(expected: Char): Boolean {
            if (peek() != expected) {
                return false
            }
            at++
            return true
        }
    }

    // ------------------------------------------------------------ 比较

    /**
     * [skipEntryId] 只对**这一层**生效：递归下去一律 false。
     *
     * 嵌套层里的 `entryId` 不是迁移写入的，它就是内容。跳过等于让两份不同的
     * 内容互相冒充（V2.18.9 修）。
     */
    private fun sameNode(a: Node, b: Node, skipEntryId: Boolean): Boolean = when (a) {
        is Node.Obj -> b is Node.Obj && sameMembers(a, b, skipEntryId)
        is Node.Arr -> b is Node.Arr && a.items.size == b.items.size &&
            a.items.indices.all { sameNode(a.items[it], b.items[it], skipEntryId = false) }
        is Node.Str -> b is Node.Str && a.value == b.value
        is Node.Num -> b is Node.Num && sameNumber(a.literal, b.literal)
        is Node.Lit -> b is Node.Lit && a.token == b.token
    }

    private fun sameMembers(a: Node.Obj, b: Node.Obj, skipEntryId: Boolean): Boolean {
        val left = a.members.filterNot { skipEntryId && it.first == ENTRY_ID }
        val right = b.members.filterNot { skipEntryId && it.first == ENTRY_ID }
        if (left.size != right.size) {
            return false
        }
        val used = BooleanArray(right.size)
        for ((key, value) in left) {
            var matched = -1
            for (index in right.indices) {
                if (!used[index] && right[index].first == key) {
                    matched = index
                    break
                }
            }
            if (matched < 0) {
                return false
            }
            used[matched] = true
            if (!sameNode(value, right[matched].second, skipEntryId = false)) {
                return false
            }
        }
        return true
    }

    /**
     * 两个数字**字面量**是不是同一个值。
     *
     * 只做十进制精确比较：[Number] 一步都不碰。`100` / `100.0` / `1e3` 与 `1000`
     * 相等（既定语义：JSON 里没有整型与浮点之分），而 `0.1000000000000000001`
     * 与 `0.1`、`100` 与 `100.0000000000000000001` 不等——它们在任何浮点类型里
     * 都会变成同一个值，所以判等必须在原文上做。
     *
     * 读不成十进制数（指数离谱到 `BigDecimal` 也放不下）时只认字面量完全相同，
     * 其余一律判不同：证明不了就不认这份副本。
     */
    private fun sameNumber(left: String, right: String): Boolean {
        if (left == right) {
            return true
        }
        return try {
            BigDecimal(left).compareTo(BigDecimal(right)) == 0
        } catch (_: NumberFormatException) {
            false
        } catch (_: ArithmeticException) {
            false
        }
    }
}
