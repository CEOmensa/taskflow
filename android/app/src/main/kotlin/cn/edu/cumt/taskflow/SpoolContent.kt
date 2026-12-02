package cn.edu.cumt.taskflow

import java.math.BigDecimal
import org.json.JSONArray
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
 * - 数字：按**精确值**比。`100` / `100L` / `100.0` 算相同（JSON 里没有整型与
 *   浮点的区别）；但 `9007199254740993` 与 `9007199254740992`、
 *   `0.1000000000000000001` 与 `0.1` 是**不同**的——V2.18.9 之前用
 *   `toDouble()` 比，这两组会被浮点舍入判成相同，进而把旧队列删掉。
 * - 空字节、非 JSON：一律"不同"。**读不出来不等于内容一样。**
 *
 * 这个对象只依赖 `org.json`（Android 侧由系统提供，JVM 侧由测试依赖提供），
 * 所以它能在单元测试里被直接跑——测试验的是**生产这一段比较逻辑**，
 * 不是另写一份替身。解密与认证不在这里，见交付文档的分工说明。
 */
object SpoolContent {

    /** 迁移时必然写入、因此不参与比较的字段（仅顶层）。 */
    const val ENTRY_ID = "entryId"

    /**
     * [copy] 是暂存副本**解出来的明文**，[expected] 是旧行**解出来的明文**。
     *
     * 两者都只在"已经成功解密"的前提下传进来；任何一个解不开，调用方应当
     * 报告"核对不了"，而不是传空字节进来碰运气——空字节在这里一律判不同。
     */
    fun same(copy: ByteArray, expected: ByteArray): Boolean {
        if (copy.isEmpty() || expected.isEmpty()) {
            return false
        }
        val copyJson = parse(copy) ?: return false
        val expectedJson = parse(expected) ?: return false
        return sameObject(copyJson, expectedJson, skipEntryId = true)
    }

    private fun parse(bytes: ByteArray): JSONObject? = try {
        JSONObject(String(bytes, Charsets.UTF_8))
    } catch (_: Exception) {
        null
    }

    /**
     * [skipEntryId] 只对**这一层**生效：递归下去一律 false。
     *
     * 嵌套层里的 `entryId` 不是迁移写入的，它就是内容。跳过等于让两份不同的
     * 内容互相冒充（V2.18.9 修）。
     */
    private fun sameObject(a: JSONObject, b: JSONObject, skipEntryId: Boolean): Boolean {
        // 取并集：多出来的键也要被发现，不能只顺着一边走。
        val keys = LinkedHashSet<String>()
        a.keys().forEach { if (!(skipEntryId && it == ENTRY_ID)) keys.add(it) }
        b.keys().forEach { if (!(skipEntryId && it == ENTRY_ID)) keys.add(it) }
        for (key in keys) {
            if (!a.has(key) || !b.has(key)) {
                return false
            }
            if (!sameValue(a.get(key), b.get(key))) {
                return false
            }
        }
        return true
    }

    private fun sameValue(a: Any?, b: Any?): Boolean = when {
        a is JSONObject && b is JSONObject -> sameObject(a, b, skipEntryId = false)
        a is JSONArray && b is JSONArray -> sameArray(a, b)
        a is Number && b is Number -> sameNumber(a, b)
        a == null && b == null -> true
        a == null || b == null -> false
        // JSONObject.NULL 是同一个单例，走到这里就是相等；
        // 一边 NULL 一边字符串 "null" 会在这里被判不同，这是对的。
        else -> a == b
    }

    private fun sameArray(a: JSONArray, b: JSONArray): Boolean {
        if (a.length() != b.length()) {
            return false
        }
        for (index in 0 until a.length()) {
            if (!sameValue(a.opt(index), b.opt(index))) {
                return false
            }
        }
        return true
    }

    /**
     * 数字是否表示同一个值。
     *
     * **不用 `toDouble()`**：double 只有 53 位有效位，超过它的整数、以及有效
     * 位很长的小数都会被舍入到同一个值。这里按十进制字面量精确比较，既保留
     * "100 与 100.0 相同"的既定语义，也不会把两个不同的数判成相同。
     */
    private fun sameNumber(a: Number, b: Number): Boolean {
        val left = a.toString()
        val right = b.toString()
        if (left == right) {
            return true
        }
        return try {
            BigDecimal(left).compareTo(BigDecimal(right)) == 0
        } catch (_: NumberFormatException) {
            // NaN / Infinity：不是十进制数，只能按字面量比（上面已经比过）。
            false
        } catch (_: ArithmeticException) {
            false
        }
    }
}
