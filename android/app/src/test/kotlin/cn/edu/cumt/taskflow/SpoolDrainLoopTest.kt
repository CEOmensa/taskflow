package cn.edu.cumt.taskflow

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * 暂存读取循环的**真实文件**测试。
 *
 * 这一层原来长在 `NotificationSpool.drainEntries` 里，要 `Context` 与
 * `Keystore` 才能跑，于是"先隔离一条、随后密钥不可用，前面那条还报不报"
 * 只能靠读代码保证——而 V2.18.5 的验收指出的正是这里：提前返回把已经发生
 * 的事实抹掉了。
 *
 * 现在循环只碰 `File`，解密与解析通过 lambda 注入。这里用真实文件、真实
 * 改名与删除，走的是与生产**同一条**循环。
 *
 * **没覆盖的**：真正的 AES-GCM 解密（那部分要 Keystore，见交付文档）。
 */
class SpoolDrainLoopTest {

    @get:Rule
    val temp = TemporaryFolder()

    private lateinit var pendingDir: File
    private lateinit var badDir: File

    private fun prepare() {
        pendingDir = temp.newFolder("pending")
        badDir = temp.newFolder("bad")
    }

    /** 写一条暂存条目，正文就是 [text]（测试里的"密文"由假解码器解释）。 */
    private fun entry(id: String, text: String): File =
        File(pendingDir, "$id${SpoolRules.ENTRY_SUFFIX}").apply {
            writeText(text, Charsets.UTF_8)
        }

    private fun loop(decoder: (String, String) -> SpoolDrainLoop.Decoded) =
        SpoolDrainLoop(pendingDir, badDir, decoder)

    private fun pendingNames(): List<String> =
        pendingDir.listFiles()!!.filter { it.isFile }.map { it.name }.sorted()

    private fun whateverOk(text: String, fileId: String) =
        SpoolDrainLoop.Decoded.Ok(mapOf("entryId" to fileId, "text" to text))

    @Test
    fun `正常条目被读出来，文件不删`() {
        prepare()
        entry("0000000000001_000001", "A")
        entry("0000000000002_000002", "B")

        val report = loop(::whateverOk).run()

        assertEquals(2, report.items.size)
        assertEquals(0, report.corrupt)
        assertFalse(report.keyUnavailable)
        assertEquals("读不删：等上层确认", 2, pendingNames().size)
    }

    @Test
    fun `被挡下的条目连读都不读`() {
        prepare()
        entry("0000000000001_000001", "新的")
        entry("mig_aaaa0001_00001", "旧迁移副本")

        var decodedIds = mutableListOf<String>()
        val report = loop { text, fileId ->
            decodedIds.add(fileId)
            whateverOk(text, fileId)
        }.run(heldBack = setOf("mig_aaaa0001_00001"))

        assertEquals("只处理与旧队列无关的那条", listOf("0000000000001_000001"), decodedIds)
        assertEquals(1, report.items.size)
        assertTrue(
            "被挡的副本必须原样留在暂存里",
            File(pendingDir, "mig_aaaa0001_00001${SpoolRules.ENTRY_SUFFIX}").exists(),
        )
    }

    @Test
    fun `先隔离一条、随后密钥不可用：隔离数与已读条目都要带出来`() {
        prepare()
        entry("0000000000001_000001", "坏的")
        entry("0000000000002_000002", "还要读")
        entry("0000000000003_000003", "没轮到")

        val report = loop { text, fileId ->
            when (text) {
                "坏的" -> SpoolDrainLoop.Decoded.Corrupt
                "还要读" -> SpoolDrainLoop.Decoded.KeyUnavailable
                else -> whateverOk(text, fileId)
            }
        }.run()

        assertTrue("中途读不下去了，要如实标出来", report.keyUnavailable)
        assertEquals("已经隔离的那一条不能因为后面失败就漏报", 1, report.corrupt)
        assertEquals(0, report.quarantineFailed)
        assertEquals("没轮到的条目这次没读到，不能当成已处理", 0, report.items.size)
        assertEquals(
            "坏条目已经进了隔离目录，剩下的原样留着",
            listOf("0000000000002_000002${SpoolRules.ENTRY_SUFFIX}", "0000000000003_000003${SpoolRules.ENTRY_SUFFIX}"),
            pendingNames(),
        )
        assertTrue(File(badDir, "0000000000001_000001${SpoolRules.ENTRY_SUFFIX}").exists())
    }

    @Test
    fun `先读失败再密钥不可用：读失败的数量不丢`() {
        prepare()
        entry("0000000000001_000001", "读不出来")
        entry("0000000000002_000002", "密钥没了")

        val report = loop { text, _ ->
            when (text) {
                "读不出来" -> SpoolDrainLoop.Decoded.IoError
                else -> SpoolDrainLoop.Decoded.KeyUnavailable
            }
        }.run()

        assertTrue(report.keyUnavailable)
        assertEquals("前面已经发生的读失败要带出去", 1, report.readFailed)
        assertEquals("读失败不是损坏", 0, report.corrupt)
        assertEquals("原文件都还在", 2, pendingNames().size)
    }

    @Test
    fun `隔离失败与隔离成功分开计数，不谎称已跳过`() {
        prepare()
        entry("0000000000001_000001", "坏的")

        val report = loop { _, _ -> SpoolDrainLoop.Decoded.Corrupt }.run()
        assertEquals(1, report.corrupt)
        assertEquals(0, report.quarantineFailed)

        // 把隔离目录换成同名文件：改名与建目录都会失败。
        assertTrue(badDir.deleteRecursively())
        badDir.writeText("not a directory", Charsets.UTF_8)
        entry("0000000000002_000002", "也坏")

        val second = loop { _, _ -> SpoolDrainLoop.Decoded.Corrupt }.run()

        assertEquals("隔离不成功就不能算已处理", 0, second.corrupt)
        assertEquals(1, second.quarantineFailed)
        assertTrue(
            "内容还在原地，没有被搬走",
            File(pendingDir, "0000000000002_000002${SpoolRules.ENTRY_SUFFIX}").exists(),
        )
    }

    @Test
    fun `空文件按格式损坏处理，不当成没有内容可收`() {
        prepare()
        entry("0000000000001_000001", "")

        val report = loop(::whateverOk).run()

        assertEquals(1, report.corrupt)
        assertTrue(File(badDir, "0000000000001_000001${SpoolRules.ENTRY_SUFFIX}").exists())
        assertTrue(pendingNames().isEmpty())
    }

    @Test
    fun `什么都没发生时一项计数都不编`() {
        prepare()
        entry("0000000000001_000001", "A")

        val report = loop(::whateverOk).run()

        assertEquals(0, report.corrupt)
        assertEquals(0, report.quarantineFailed)
        assertEquals(0, report.readFailed)
        assertEquals(0, report.unknownFailed)
        assertFalse(report.keyUnavailable)
    }

    // ------------------------------------------------ 身份：文件 A 里写着 ID B

    /**
     * 文件 A 解出来的 JSON 声称自己是 B。
     *
     * 旧实现把这个 `entryId` 原样交给上层，上层拿它确认删除——删掉的是
     * `pending/B.nentry`，而 B 可能从没被读过。文件名才是「我们读的是哪个
     * 文件」的唯一事实，所以交出去的身份必须是文件名。
     */
    @Test
    fun `文件 A 里写着 ID B：交给上层的仍是 A，B 不会被牵连`() {
        prepare()
        entry("A", "内容属于别的条目")
        entry("B", "B 自己的内容")

        val report = loop { text, _ ->
            SpoolDrainLoop.Decoded.Ok(mapOf("entryId" to "B", "text" to text))
        }.run()

        assertEquals(2, report.items.size)
        val fromA = report.items.single { it["text"] == "内容属于别的条目" }
        assertEquals("身份必须以文件名为准", "A", fromA["entryId"])
        assertEquals("这种不一致要报出来，不能静默修正", 1, report.idMismatch)
        assertEquals(0, report.idMissing)

        // 用交出去的 ID 去确认：只能删 A，B 必须原样在。
        val plan = SpoolRules.ackTargets(report.items.map { it["entryId"] as String })
        assertEquals(listOf("A", "B"), plan.ids)
        File(pendingDir, "A${SpoolRules.ENTRY_SUFFIX}").delete()
        assertTrue(
            "只确认 A，不能把没读过的 B 一起删掉",
            File(pendingDir, "B${SpoolRules.ENTRY_SUFFIX}").exists(),
        )
    }

    @Test
    fun `内容里的 ID 是另一条且那条不存在：照样按 A 交出并报出来`() {
        prepare()
        entry("A", "孤儿内容")

        val report = loop { text, _ ->
            SpoolDrainLoop.Decoded.Ok(mapOf("entryId" to "不存在的B", "text" to text))
        }.run()

        assertEquals(1, report.items.size)
        assertEquals("A", report.items.single()["entryId"])
        assertEquals(1, report.idMismatch)
        assertTrue(
            "内容不能因为 ID 对不上就丢，文件也还在",
            File(pendingDir, "A${SpoolRules.ENTRY_SUFFIX}").exists(),
        )
    }

    @Test
    fun `内容里没有 ID：用文件名补上，单独计一类`() {
        prepare()
        entry("0000000000001_000001", "老格式")

        val report = loop { text, _ ->
            SpoolDrainLoop.Decoded.Ok(mapOf("text" to text))
        }.run()

        assertEquals("0000000000001_000001", report.items.single()["entryId"])
        assertEquals("缺字段是可修复的历史形态，不与冲突混为一谈", 1, report.idMissing)
        assertEquals(0, report.idMismatch)
    }

    @Test
    fun `内容里的 ID 非法（带路径片段）：按文件名交出并计冲突`() {
        prepare()
        entry("A", "内容")

        val report = loop { text, _ ->
            SpoolDrainLoop.Decoded.Ok(mapOf("entryId" to "../escape", "text" to text))
        }.run()

        assertEquals("A", report.items.single()["entryId"])
        assertEquals(1, report.idMismatch)
    }

    @Test
    fun `迁移暂停挡住两条旧副本时，无关的新通知照常收取`() {
        prepare()
        entry("0000000000009_000001", "新通知")
        entry("mig_aaaa0001_00001", "旧副本一")
        entry("mig_bbbb0002_00002", "旧副本二")

        val report = loop(::whateverOk).run(
            heldBack = setOf("mig_aaaa0001_00001", "mig_bbbb0002_00002"),
        )

        assertEquals("新通知不受迁移暂停影响", 1, report.items.size)
        assertEquals("0000000000009_000001", report.items.single()["entryId"])
        assertEquals("两条旧副本都留着", 3, pendingNames().size)
    }
}
