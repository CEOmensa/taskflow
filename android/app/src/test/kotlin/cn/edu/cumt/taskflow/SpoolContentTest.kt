package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 暂存副本的**内容核验**。
 *
 * 这一层是 V2.18.7 验收打回来的地方：生产实现只比 `entryId`，于是"能解密 +
 * 携带预期 ID"就被当成"这一行已有归宿"，而正文可以是任何东西。进度不可信的
 * 重建路径据此会删掉唯一完好的旧队列。
 *
 * 这里直接跑**生产用的比较函数**（`SpoolContent.same`），不是替身：
 * 同一份 `org.json` API，Android 侧由系统提供，JVM 侧由测试依赖提供。
 *
 * **这一层不覆盖的**：AES-GCM 解密本身（要 Keystore）。所以这里传的是
 * "已经解开的两份明文"，解密与认证由设备验证与文档说明承担。
 */
class SpoolContentTest {

    private class Raw(val text: String)

    private fun raw(text: String) = Raw(text)

    private fun json(vararg pairs: Pair<String, Any>): ByteArray {
        val sb = StringBuilder("{")
        pairs.forEachIndexed { index, (key, value) ->
            if (index > 0) sb.append(',')
            sb.append('"').append(key).append("\":")
            when (value) {
                is Raw -> sb.append(value.text)
                is String -> sb.append('"').append(value).append('"')
                is Int, is Long, is Boolean -> sb.append(value.toString())
                else -> sb.append(value.toString())
            }
        }
        sb.append('}')
        return sb.toString().toByteArray(Charsets.UTF_8)
    }

    @Test
    fun `正文完全一致：算同一条`() {
        val old = json("entryId" to "mig_aaaa0001_00000", "title" to "开会", "postTime" to 100L)
        val copy = json("entryId" to "mig_aaaa0001_00000", "title" to "开会", "postTime" to 100L)
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `entryId 相同但正文不同：不算同一条`() {
        // 这正是上一轮漏掉的那一档：认证能过、ID 对得上，正文却是别的东西。
        val old = json("entryId" to "mig_aaaa0001_00000", "title" to "开会", "text" to "九点")
        val copy = json("entryId" to "mig_aaaa0001_00000", "title" to "开会", "text" to "十点")
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `正文少一个字段：不算同一条`() {
        val old = json("title" to "开会", "text" to "九点", "postTime" to 100L)
        val copy = json("title" to "开会", "postTime" to 100L)
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `多出来一个字段：不算同一条`() {
        val old = json("title" to "开会")
        val copy = json("title" to "开会", "extra" to "多出来的")
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `字段顺序不同、语义相同：算同一条`() {
        // 不能因为序列化顺序就把正常副本判死：那会让迁移永久停在"证明不了"。
        val old = json("title" to "开会", "text" to "九点", "postTime" to 100L)
        val copy = json("postTime" to 100L, "text" to "九点", "title" to "开会")
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `entryId 缺失不算差异：迁移时本来就会补`() {
        // 旧格式的行里没有 entryId；迁移写入副本时由 decode 统一补上。
        // 这个字段是"迁移必然加入"的那一个，其余字段不得因此被忽略。
        val old = json("title" to "开会", "text" to "九点")
        val copy = json("entryId" to "mig_aaaa0001_00000", "title" to "开会", "text" to "九点")
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `entryId 不同但正文一致：算同一条`() {
        // ID 由文件名与旧行内容算出，正文一致说明数据就是这一条的。
        val old = json("entryId" to "mig_aaaa0001_00000", "title" to "开会")
        val copy = json("entryId" to "mig_bbbb0002_00001", "title" to "开会")
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `数组内容不同：不算同一条`() {
        val old = json("title" to "群聊", "textLines" to raw("""["一","二"]"""))
        val copy = json("title" to "群聊", "textLines" to raw("""["一","三"]"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `数组顺序不同：不算同一条`() {
        // 群聊消息行的顺序是内容的一部分，不能当集合比。
        val old = json("textLines" to raw("""["一","二"]"""))
        val copy = json("textLines" to raw("""["二","一"]"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `嵌套对象的字段被改：不算同一条`() {
        val old = json("title" to "群", "sender" to raw("""{"name":"张三","id":"1"}"""))
        val copy = json("title" to "群", "sender" to raw("""{"name":"张三","id":"2"}"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `嵌套对象只是键序不同：算同一条`() {
        val old = json("sender" to raw("""{"name":"张三","id":"1"}"""))
        val copy = json("sender" to raw("""{"id":"1","name":"张三"}"""))
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `数字类型不同但数值相同：算同一条`() {
        val old = json("postTime" to 100L)
        val copy = json("postTime" to 100)
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `大整数只差最后一位：不算同一条`() {
        // 9007199254740993 与 9007199254740992 转成 double 是同一个值。
        // 用浮点比较会把两份不同的内容判成相同，进而把旧队列删掉。
        val old = json("postTime" to raw("9007199254740993"))
        val copy = json("postTime" to raw("9007199254740992"))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `高精度小数被截断：不算同一条`() {
        val old = json("text" to raw("0.1000000000000000001"))
        val copy = json("text" to raw("0.1"))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `嵌套对象里的 entryId 不同：不算同一条`() {
        // entryId 只在**顶层**是迁移必然写入的字段；嵌套层是内容本身，
        // 跳过它等于让两份不同的内容互相冒充。
        val old = json("messages" to raw("""[{"entryId":"a","text":"一"}]"""))
        val copy = json("messages" to raw("""[{"entryId":"b","text":"一"}]"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `嵌套对象多出 entryId 字段：不算同一条`() {
        val old = json("sender" to raw("""{"name":"张三"}"""))
        val copy = json("sender" to raw("""{"name":"张三","entryId":"x"}"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `一百与一百点零：按既定语义算同一条`() {
        val old = json("postTime" to raw("100"))
        val copy = json("postTime" to raw("100.0"))
        assertTrue(SpoolContent.same(copy, old))
    }

    @Test
    fun `空对象与空对象：算同一条`() {
        assertTrue(SpoolContent.same("{}".toByteArray(), "{}".toByteArray()))
    }

    @Test
    fun `不是 JSON 的内容一律不算同一条`() {
        assertFalse(SpoolContent.same("not json".toByteArray(), json("title" to "开会")))
        assertFalse(SpoolContent.same(json("title" to "开会"), "not json".toByteArray()))
        assertFalse(SpoolContent.same(ByteArray(0), ByteArray(0)))
    }

    // ------------------------------------------------- 数字：原文精确，不经 Double

    @Test
    fun `正常整数时间戳：相同算同一条，相邻不算`() {
        // 采集侧真正在用的数字只有这一类（13 位毫秒）。修复不能把正常迁移挡住。
        assertTrue(SpoolContent.same(json("postTime" to raw("1759400000123")), json("postTime" to raw("1759400000123"))))
        assertFalse(SpoolContent.same(json("postTime" to raw("1759400000123")), json("postTime" to raw("1759400000124"))))
    }

    @Test
    fun `二十位大整数只差最后一位：不算同一条`() {
        // 超出 Long 范围的字面量在 Android 上会被系统 org.json 转成 Double，
        // 两个不同的数于是变成同一个 9.223372036854776E19（设备探针第 1 节）。
        // 这一档 V2.18.9 的用例没有覆盖，报告也没有测。
        assertFalse(
            SpoolContent.same(
                json("postTime" to raw("92233720368547758070")),
                json("postTime" to raw("92233720368547758071")),
            ),
        )
    }

    @Test
    fun `整数与高精度小数：不算同一条`() {
        // 上一版提议的"整数与浮点解析后相等就算相同"会在这里出错：
        // 100.0000000000000000001 舍入成 Double 100.0，再与整数 100 比就相等了。
        assertFalse(
            SpoolContent.same(
                json("value" to raw("100.0000000000000000001")),
                json("value" to raw("100")),
            ),
        )
        assertFalse(
            SpoolContent.same(
                json("value" to raw("100")),
                json("value" to raw("100.0000000000000000001")),
            ),
        )
    }

    @Test
    fun `高精度小数与自身：算同一条`() {
        // 不是"看到浮点就判不同"：同一份原文必须自反，否则正常副本也会被拒。
        assertTrue(SpoolContent.same(json("value" to raw("0.1")), json("value" to raw("0.1"))))
        assertTrue(
            SpoolContent.same(
                json("value" to raw("0.1000000000000000001")),
                json("value" to raw("0.1000000000000000001")),
            ),
        )
    }

    @Test
    fun `嵌套数组里的时间戳只差一位：不算同一条`() {
        val old = json("messages" to raw("""[{"text":"一","ts":9007199254740993}]"""))
        val copy = json("messages" to raw("""[{"text":"一","ts":9007199254740992}]"""))
        assertFalse(SpoolContent.same(copy, old))
    }

    @Test
    fun `指数写法与十进制写法：数值相同算同一条`() {
        // 1e3 与 1000 是同一个 JSON 数值；与 100 / 100.0 的约定保持一致。
        assertTrue(SpoolContent.same(json("value" to raw("1e3")), json("value" to raw("1000"))))
    }

    @Test
    fun `JSON 后面还挂着别的内容：不算同一条`() {
        // 旧实现用 JSONObject(String) 解析，尾部垃圾会被静默忽略，于是"半个文档"
        // 被当成完整的一份。读不干净就不能当作证据。
        val clean = json("title" to "开会")
        assertFalse(SpoolContent.same("""{"title":"开会"} 尾巴""".toByteArray(Charsets.UTF_8), clean))
        assertFalse(SpoolContent.same(clean, """{"title":"开会"} 尾巴""".toByteArray(Charsets.UTF_8)))
    }

    @Test
    fun `注入 entryId 不改动正文其它字节`() {
        // 迁移写副本前要补 entryId。这条只能做文本级插入：一旦走
        // JSONObject().put().toString()，Android 上 0.1000000000000000001
        // 已经被舍入成 0.1，原文就没了（设备探针第 2 节）。
        val raw = """{"title":"开会","postTime":1759400000123,"score":0.1000000000000000001}"""
        assertEquals(
            """{"entryId":"mig_aaaa_00000","title":"开会","postTime":1759400000123,"score":0.1000000000000000001}""",
            SpoolContent.withEntryId(raw, "mig_aaaa_00000"),
        )
        assertEquals(
            """{"entryId":"mig_aaaa_00000"}""",
            SpoolContent.withEntryId("{}", "mig_aaaa_00000"),
        )
        // 对象里原有的空白也照原样留着（"一个字节都不动"）。
        assertEquals(
            """{"entryId":"mig_aaaa_00000", "a":1}""",
            SpoolContent.withEntryId("""{ "a":1}""", "mig_aaaa_00000"),
        )
        // 不是对象就没有"顶层字段"可言：返回 null，调用方按坏内容处理。
        assertNull(SpoolContent.withEntryId("""[{"a":1}]""", "mig_aaaa_00000"))
        assertNull(SpoolContent.withEntryId("not json", "mig_aaaa_00000"))
        // 读不干净就不是一份完整的对象：同样不认（否则会把尾巴带进副本）。
        assertNull(SpoolContent.withEntryId("""{"a":1} 尾巴""", "mig_aaaa_00000"))
    }

    @Test
    fun `原文已有不同的顶层 entryId：就地换掉，结果只有一个`() {
        // 旧格式的行可能自带 entryId（也可能写着别的值）。补 ID 不能变成
        // `{"entryId":"新","entryId":"旧",...}`：那样顶层就有两个 ID，
        // 谁是真的说不清，读出去的那一侧只能随便取一个。
        val raw = """{"entryId":"someone_else","title":"开会","score":0.1000000000000000001}"""
        val out = SpoolContent.withEntryId(raw, "mig_aaaa_00000")

        assertEquals(
            """{"entryId":"mig_aaaa_00000","title":"开会","score":0.1000000000000000001}""",
            out,
        )
        assertEquals("顶层只能有一个 entryId", 1, countOf(out!!, ENTRY_ID_KEY))
    }

    @Test
    fun `嵌套里的 entryId 是正文：不能被当成顶层 ID`() {
        val raw = """{"entryId":"outer","meta":{"entryId":"inner"},"ts":1759400000123}"""
        val out = SpoolContent.withEntryId(raw, "mig_aaaa_00000")!!

        assertEquals(
            """{"entryId":"mig_aaaa_00000","meta":{"entryId":"inner"},"ts":1759400000123}""",
            out,
        )
        // 顶层换掉、里层原样——里层是内容，改了就是把正文改了。
        assertEquals("顶层一个、嵌套一个", 2, countOf(out, ENTRY_ID_KEY))
        assertTrue(out.contains("""{"entryId":"inner"}"""))
    }

    @Test
    fun `原文里有两个顶层 entryId：结果只留一个`() {
        val raw = """{"entryId":"a","title":"开会","entryId":"b"}"""
        val out = SpoolContent.withEntryId(raw, "mig_aaaa_00000")!!

        assertEquals("""{"entryId":"mig_aaaa_00000","title":"开会"}""", out)
        assertEquals(1, countOf(out, ENTRY_ID_KEY))
    }

    @Test
    fun `已有 ID 时其余字段与空白仍然一个字节都不动`() {
        val raw = "{ \"entryId\" : \"old\" ,\n  \"n\" : 0.1000000000000000001 }"
        val out = SpoolContent.withEntryId(raw, "mig_aaaa_00000")

        // 只换值本身：键、冒号、逗号、换行、缩进、数字原文全部保持原样。
        assertEquals(
            "{ \"entryId\" : \"mig_aaaa_00000\" ,\n  \"n\" : 0.1000000000000000001 }",
            out,
        )
    }

    @Test
    fun `对象前后的空白：照样补 ID，其余字节不动`() {
        // 前后空白是合法的 JSON 外部空白。之前 Reader 从第 0 个字符就要求 '{'，
        // 带前导换行的旧行会被判成"读不出来"。
        val raw = "\n  {\"title\":\"开会\",\"score\":0.1000000000000000001}\n"
        assertEquals(
            "\n  {\"entryId\":\"mig_aaaa_00000\",\"title\":\"开会\",\"score\":0.1000000000000000001}\n",
            SpoolContent.withEntryId(raw, "mig_aaaa_00000"),
        )
    }

    @Test
    fun `前导空白加已有顶层 ID：只换值，空白与位置都留着`() {
        val raw = "  \n\t{\"entryId\":\"old\",\"n\":0.1000000000000000001}\n"
        val out = SpoolContent.withEntryId(raw, "mig_aaaa_00000")

        assertEquals(
            "  \n\t{\"entryId\":\"mig_aaaa_00000\",\"n\":0.1000000000000000001}\n",
            out,
        )
        assertEquals(1, countOf(out!!, ENTRY_ID_KEY))
    }

    // ------------------------------------------------- 解密之后：坏 vs 读不全

    @Test
    fun `prepare：正常对象补好 ID`() {
        val prepared = SpoolContent.prepare("""{"title":"开会","n":0.1}""", "mig_aaaa_00000")
        assertEquals(
            """{"entryId":"mig_aaaa_00000","title":"开会","n":0.1}""",
            (prepared as SpoolContent.Prepared.Ok).text,
        )
    }

    @Test
    fun `prepare：系统能读、阅读器读不全时是 Unsupported，不是 Corrupt`() {
        // 这两种写法系统 org.json 收得下（旧版本读得出来），新阅读器收不下。
        // 判成 Corrupt 就会进隔离，把旧版本能读的内容从队列里挪走。
        val trailing = SpoolContent.prepare("""{"a":1} 尾巴""", "mig_aaaa_00000")
        assertEquals(SpoolContent.Prepared.Unsupported, trailing)

        val bareKey = SpoolContent.prepare("""{a:1}""", "mig_aaaa_00000")
        assertEquals(SpoolContent.Prepared.Unsupported, bareKey)
    }

    @Test
    fun `prepare：系统也读不出来才是 Corrupt`() {
        assertEquals(
            SpoolContent.Prepared.Corrupt,
            SpoolContent.prepare("not json", "mig_aaaa_00000"),
        )
        // 数组不是"一条通知"：系统同样读不出 JSONObject。
        assertEquals(
            SpoolContent.Prepared.Corrupt,
            SpoolContent.prepare("""[1,2]""", "mig_aaaa_00000"),
        )
        assertEquals(
            SpoolContent.Prepared.Corrupt,
            SpoolContent.prepare("", "mig_aaaa_00000"),
        )
    }

    private fun countOf(text: String, key: String): Int {
        var count = 0
        var from = 0
        while (true) {
            val at = text.indexOf(key, from)
            if (at < 0) return count
            count++
            from = at + key.length
        }
    }

    private companion object {
        /** `"entryId"` 字面量：数它比数 `entryId` 更准（后者会命中字符串内容）。 */
        const val ENTRY_ID_KEY = "\"entryId\""
    }
}
