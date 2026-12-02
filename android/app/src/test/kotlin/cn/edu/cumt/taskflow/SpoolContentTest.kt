package cn.edu.cumt.taskflow

import org.junit.Assert.assertFalse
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
}
