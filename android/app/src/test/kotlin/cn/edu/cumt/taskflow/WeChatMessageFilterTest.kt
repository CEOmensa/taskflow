package cn.edu.cumt.taskflow

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 微信「简单聊天消息」过滤的规则测试。
 *
 * 覆盖负责人给定的规则：
 * - 只允许**整条正文**命中（含额外正文要保留）；
 * - 匹配前可去掉首尾空格与首尾陈述性标点；
 * - 带问号的一律保留；
 * - 隐藏 / 截断 / 合并 / 图片 / 语音 / 文件 / 空正文 / 异常格式一律保留；
 * - 只针对微信，其他应用不受影响；
 * - 通知里有多段内容时判不准就保留。
 */
class WeChatMessageFilterTest {

    @org.junit.Test
    fun reminderIsNeverFilteredBeforeIntake() {
        org.junit.Assert.assertFalse(WeChatMessageFilter.shouldFilter(
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("记得了"))))
        org.junit.Assert.assertFalse(WeChatMessageFilter.shouldFilter(
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("记得明天带电脑"))))
    }

    private fun wechat(vararg bodies: String): WeChatMessageFilter.Input =
        WeChatMessageFilter.Input(
            packageName = WeChatMessageFilter.WECHAT_PACKAGE,
            bodyCandidates = bodies.toList(),
        )

    private fun filtered(input: WeChatMessageFilter.Input): Boolean =
        WeChatMessageFilter.shouldFilter(input)

    // ---------------------------------------------------------------------
    // 一、词库：代表性词句能被过滤
    // ---------------------------------------------------------------------

    @Test
    fun `词库里的代表性词句都能过滤`() {
        val samples = listOf(
            // 同意、答应和确认
            "好", "好的", "好吧", "行", "可以", "没问题", "当然", "同意", "就这样",
            "听你的", "都行", "随便", "你定",
            // 收到和知晓
            "收到", "收到啦", "已阅", "知道了", "了解", "明白", "懂了", "记住了",
            // 肯定和简单回答
            "嗯", "嗯嗯", "哦", "对", "对的", "是", "是的", "没错", "确实", "OK", "ok",
            "Ok", "okay", "Okay", "OK了", "ok了",
            // 否定和拒绝
            "不", "不用", "算了", "没有", "不是", "不行", "没空", "没时间",
            // 感谢与回应
            "谢谢", "谢谢你", "多谢", "感谢", "辛苦了", "麻烦了", "不客气", "不用谢",
            "举手之劳", "应该的",
            // 道歉、谅解和安慰
            "抱歉", "对不起", "不好意思", "很抱歉", "没关系", "没事", "没事儿",
            "不碍事", "不要紧", "没什么", "没啥",
            // 问候、告别和休息
            "早", "早安", "早上好", "晚上好", "晚安", "好梦", "再见", "拜拜",
            "回见", "下次见", "改天见", "回头见", "晚点见", "早点休息", "早点睡",
            // 笑声和情绪
            "哈", "哈哈", "哈哈哈", "嘿嘿", "嘻嘻", "呵呵", "哇", "哇哦", "哇塞",
            "好耶", "耶", "耶耶",
            // 夸赞、鼓励和共鸣
            "真棒", "太棒了", "好厉害", "厉害", "牛", "真牛", "不错", "真好",
            "太好了", "很好", "好样的", "加油", "加油啊", "辛苦辛苦", "是吧",
            "就是", "就是说", "我也是", "我也一样", "一样", "一样的",
            // 随口回应和结束聊天
            "好的好的", "好好好", "行行行", "嗯嗯嗯", "对对对对", "好吧好吧",
            "那好吧", "那行吧", "那就好", "这样啊", "原来如此", "原来是这样",
            "这样子", "这样子的", "知道知道", "明白明白", "好嘞好嘞", "就这样吧",
            "先这样", "先这样吧",
        )
        for (body in samples) {
            assertTrue(
                "「$body」是词库里的词，应该被过滤",
                filtered(wechat(body)),
            )
        }
    }

    @Test
    fun `词库就是负责人确认的那一份：不增不减`() {
        // 281 条 = 负责人确认的 279 条（43 + 26 + 35 + 23 + 31 + 23 + 26 + 19 + 32 + 21）
        // + 2026-12-03 追加的 2 条微信占位符。
        assertEquals(281, WeChatMessageFilter.WORDS.size)
        // 名单里没有重复项，去重后仍是 281 条。
        assertEquals(281, WeChatMessageFilter.WORDS.toSet().size)
    }

    // ---------------------------------------------------------------------
    // 二、只允许整条正文匹配
    // ---------------------------------------------------------------------

    @Test
    fun `正文里包含词库词但不止这些时保留`() {
        assertFalse(filtered(wechat("好的，明天交报告")))
        assertFalse(filtered(wechat("谢谢，记得下午开会")))
        assertFalse(filtered(wechat("可以，我下午过去")))
        // 注意：「收到」本身是词库里的词、整条命中时**要**过滤——
        // 「好的。」也是：剥掉句号后就是「好的」，同样会被过滤。
        // 那是「词库里的代表性词句都能过滤」那条用例的职责。
    }

    @Test
    fun `词中间的标点不会被剥掉`() {
        // 中间有内容就不该命中：只剥首尾。
        assertFalse(filtered(wechat("好，的")))
        assertFalse(filtered(wechat("好。的")))
        assertFalse(filtered(wechat("谢谢。啦")))
    }

    // ---------------------------------------------------------------------
    // 三、首尾空格与陈述性标点
    // ---------------------------------------------------------------------

    @Test
    fun `首尾空格和陈述性标点会被剥掉`() {
        assertTrue(filtered(wechat(" 好的！ ")))
        assertTrue(filtered(wechat("好的。")))
        assertTrue(filtered(wechat("好的，")))
        assertTrue(filtered(wechat("……好的……")))
        assertTrue(filtered(wechat("好的！")))
        assertTrue(filtered(wechat("好的.")))
        assertTrue(filtered(wechat("  好的  ")))
        assertTrue(filtered(wechat("好呀；")))
    }

    @Test
    fun `只剥首尾，中间不动`() {
        assertEquals("好的，明天", WeChatMessageFilter.normalize(" 好的，明天。 "))
        assertEquals("好的", WeChatMessageFilter.normalize(" 好的！ "))
    }

    // ---------------------------------------------------------------------
    // 四、问号一律保留
    // ---------------------------------------------------------------------

    @Test
    fun `带问号的内容保留`() {
        assertFalse(filtered(wechat("可以？")))
        assertFalse(filtered(wechat("可以吗？")))
        assertFalse(filtered(wechat("收到没？")))
        assertFalse(filtered(wechat("好的？")))
        assertFalse(filtered(wechat("好的?")))
        assertFalse(filtered(wechat(" 好的？ ")))
        // 问号在中间也一样保留。
        assertFalse(filtered(wechat("好的？好的")))
    }

    @Test
    fun `不能先删问号再判`() {
        // 如果实现里把问号也当可剥离标点，这条会变成命中——所以钉死。
        assertEquals("好的？", WeChatMessageFilter.normalize("好的？"))
        assertEquals("可以?", WeChatMessageFilter.normalize("可以?"))
    }

    // ---------------------------------------------------------------------
    // 五、无法可靠判断的情况一律保留
    // ---------------------------------------------------------------------

    @Test
    fun `无法可靠判断时保留`() {
        // 合并摘要 / 内容被隐藏 / 取不到正文
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("好的"),
                    undecidable = true,
                ),
            ),
        )
        // 空正文
        assertFalse(filtered(wechat("")))
        assertFalse(filtered(wechat("   ")))
        assertFalse(filtered(wechat()))
        // 缺字段：候选全空
        assertFalse(filtered(wechat("", "  ")))
    }

    @Test
    fun `图片语音文件一类的内容不在词库里所以保留`() {
        assertFalse(filtered(wechat("[图片]")))
        assertFalse(filtered(wechat("[语音]")))
        assertFalse(filtered(wechat("[文件]")))
        assertFalse(filtered(wechat("[链接] 好的")))
        // 注：「[动画表情]」原本也在这张「保留」名单里（它当时不在词库）。
        // 2026-12-03 起纯动画表情按新规则**要过滤**，见下面「九」那组用例。
    }

    @Test
    fun `通知里有多段内容时保留`() {
        // 结构化消息 + 正文两段内容 → 整条正文不是其中那一小段。
        assertFalse(filtered(wechat("好的", "好的\n明天交报告")))
        assertFalse(filtered(wechat("好的", "明天交报告")))
        // 两段内容相同则仍是一条正文。
        assertTrue(filtered(wechat("好的", "好的")))
    }

    // ---------------------------------------------------------------------
    // 六、只针对微信
    // ---------------------------------------------------------------------

    @Test
    fun `其他应用不受影响`() {
        for (pkg in listOf("com.android.shell", "com.tencent.mm.tinker", "com.example.app")) {
            assertFalse(
                "来源 $pkg 不该被微信规则过滤",
                filtered(
                    WeChatMessageFilter.Input(
                        packageName = pkg,
                        bodyCandidates = listOf("好的"),
                    ),
                ),
            )
        }
    }

    @Test
    fun `微信包名只认准的那个`() {
        assertTrue(filtered(wechat("好的")))
        // 「com.tencent.mm.tinker」不是微信：不能因为包含前缀就被过滤。
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = "com.tencent.mm.tinker",
                    bodyCandidates = listOf("好的"),
                ),
            ),
        )
    }

    // ---------------------------------------------------------------------
    // 七、未知词句保留
    // ---------------------------------------------------------------------

    // ---------------------------------------------------------------------
    // 八、同批消息互不影响
    // ---------------------------------------------------------------------

    @Test
    fun `同批通知逐条独立：一条被过滤不影响其它条`() {
        val batch = listOf(
            // 微信：命中 → 过滤
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("好的")),
            // 微信：带额外正文 → 保留
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("好的，明天交报告")),
            // 微信：问句 → 保留
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("收到没？")),
            // 其他应用：同一条正文 → 保留
            WeChatMessageFilter.Input("com.android.shell", listOf("好的")),
        )
        val decisions = batch.map { filtered(it) }
        assertEquals(
            "一批里只有微信那条「好的」该被过滤，其它三条都要留下",
            listOf(true, false, false, false),
            decisions,
        )
        // 一条判不准时，同批其它条照常判定。
        val mixed = listOf(
            WeChatMessageFilter.Input(
                packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                bodyCandidates = listOf("好的"),
                undecidable = true,
            ),
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("谢谢")),
        )
        assertEquals(listOf(false, true), mixed.map { filtered(it) })
    }

    // ---------------------------------------------------------------------
    // 九、动画表情（2026-12-03 追加）
    // ---------------------------------------------------------------------

    @Test
    fun `纯动画表情两种写法都会被过滤`() {
        assertTrue(filtered(wechat("[动画表情]")))
        assertTrue(filtered(wechat("【动画表情】")))
        // 首尾只有空格或陈述性标点时，仍然算「整条正文就是它」。
        assertTrue(filtered(wechat(" [动画表情] ")))
        assertTrue(filtered(wechat("【动画表情】。")))
        assertTrue(filtered(wechat(" [动画表情]！ ")))
    }

    @Test
    fun `带其他正文的动画表情保留`() {
        assertFalse(filtered(wechat("明天下午开会[动画表情]")))
        assertFalse(filtered(wechat("[动画表情]明天下午开会")))
        assertFalse(filtered(wechat("哈哈[动画表情]")))
        // 其他占位符不在这一版名单里，照旧保留。
        assertFalse(filtered(wechat("[图片]")))
        assertFalse(filtered(wechat("[表情]")))
    }

    @Test
    fun `非微信来源的动画表情保留`() {
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = "com.android.shell",
                    bodyCandidates = listOf("[动画表情]"),
                ),
            ),
        )
    }

    // ---------------------------------------------------------------------
    // 十、微信支付交易结果（2026-12-03 追加）
    // ---------------------------------------------------------------------

    @Test
    fun `能可靠识别的微信支付交易结果会被过滤`() {
        // 品牌标识 + 金额 + 结果语汇，三者齐备。
        assertTrue(filtered(wechat("微信支付 已支付 ¥50.00")))
        assertTrue(filtered(wechat("微信支付收款成功 ¥50.00")))
        assertTrue(filtered(wechat("微信支付已到账 50 元")))
        assertTrue(filtered(wechat("微信支付 转账成功 ¥1,200.00")))
        // 品牌标识在标题里也一样能识别。
        assertTrue(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("已支付 ¥50.00"),
                    title = "微信支付",
                ),
            ),
        )
    }

    @Test
    fun `普通聊天里的金额、付款请求一律保留`() {
        assertFalse(filtered(wechat("明天交 50 元报名费")))
        assertFalse(filtered(wechat("请向我付款 50 元")))
        assertFalse(filtered(wechat("这个月房租 3000 元")))
        assertFalse(filtered(wechat("昨天你转我 88 元了")))
        // ⚠️ 口径变更（2026-12-03 修正）：「微信支付 50 元」**整条只有支付信息**时
        // 按负责人口径（微信支付：金额）判为交易结果 → 过滤；
        // 只要还夹着别的内容就保留（见上面那组用例）。
        // 有品牌 + 金额，但整条还说了别的事 → 保留（这是聊天，不是交易结果）。
        assertFalse(filtered(wechat("我用微信支付给你转了 50 元")))
        // 品牌标识 + 结果语汇，没有金额 → 保留。
        assertFalse(filtered(wechat("微信支付成功了吗")))
    }

    @Test
    fun `来源不明的支付内容保留`() {
        // 不是微信 → 不走这套规则。
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = "com.android.shell",
                    bodyCandidates = listOf("微信支付 已支付 ¥50.00"),
                ),
            ),
        )
        // 无法可靠判断 → 保留。
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("微信支付 已支付 ¥50.00"),
                    undecidable = true,
                ),
            ),
        )
    }

    @Test
    fun `带额外待办的支付字样普通聊天必须保留`() {
        // 支付三个要素齐全，但还夹着一句待办 → 这是聊天，不是交易结果。
        assertFalse(filtered(wechat("微信支付 已支付 ¥50.00，另外记得交周报")))
        assertFalse(filtered(wechat("微信支付收款成功 ¥50.00，顺手帮我订个会议室")))
        assertFalse(filtered(wechat("微信支付 50 元，明天还要开会")))
        assertFalse(filtered(wechat("微信支付已到账 50 元 顺便把发票开了")))
    }

    @Test
    fun `带问号的付款问题必须保留`() {
        assertFalse(filtered(wechat("微信支付 已支付 ¥50.00？")))
        assertFalse(filtered(wechat("微信支付 支付成功了吗？")))
        assertFalse(filtered(wechat("微信支付 50 元 收到了吗?")))
    }

    @Test
    fun `多段通知不能把不同段落拼起来当成一条支付结果`() {
        // 一段只有品牌、一段只有金额：拼起来像，但不是一条交易通知。
        assertFalse(filtered(wechat("微信支付", "已支付 ¥50.00")))
        assertFalse(filtered(wechat("已支付 ¥50.00", "微信支付")))
        // 一段是支付结果、另一段是待办 → 保留。
        assertFalse(filtered(wechat("微信支付 已支付 ¥50.00", "另外记得交周报")))
    }

    @Test
    fun `单纯的支付结果仍然过滤`() {
        assertTrue(filtered(wechat("微信支付 已支付 ¥50.00")))
        assertTrue(filtered(wechat("微信支付收款成功 ¥50.00")))
        // 负责人口径就是「微信支付：金额」，不要求一定带「支付成功」这类字样。
        assertTrue(filtered(wechat("微信支付 50 元")))
        // 标题整条就是品牌标识 + 正文只有金额。
        assertTrue(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("¥50.00"),
                    title = "微信支付",
                ),
            ),
        )
    }

    @Test
    fun `标题是发送人昵称时不算额外内容`() {
        // 标题在微信通知里是发送人/群名，属于来源信息，
        // 不该把正常聊天判成「有额外内容」。
        assertTrue(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("微信支付 50 元"),
                    title = "张三",
                ),
            ),
        )
        // 但标题自己夹着别的内容时，不能拿它凑出支付块。
        assertFalse(
            filtered(
                WeChatMessageFilter.Input(
                    packageName = WeChatMessageFilter.WECHAT_PACKAGE,
                    bodyCandidates = listOf("¥50.00"),
                    title = "微信支付 记得交周报",
                ),
            ),
        )
    }

    @Test
    fun `被过滤的一条不影响同批其他通知`() {
        val batch = listOf(
            // 微信：纯动画表情 → 过滤
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("[动画表情]")),
            // 微信：支付结果 → 过滤
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("微信支付 已支付 ¥50.00")),
            // 微信：带金额的普通聊天 → 保留
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("明天交 50 元报名费")),
            // 微信：带正文的动画表情 → 保留
            WeChatMessageFilter.Input(WeChatMessageFilter.WECHAT_PACKAGE, listOf("明天下午开会[动画表情]")),
            // 其他应用：同样内容 → 保留
            WeChatMessageFilter.Input("com.android.shell", listOf("[动画表情]")),
        )
        assertEquals(listOf(true, true, false, false, false), batch.map { filtered(it) })
    }

    @Test
    fun `不在词库里的内容保留`() {
        assertFalse(filtered(wechat("今天下午三点开会")))
        assertFalse(filtered(wechat("好的好的好的")))
        assertFalse(filtered(wechat("我先看看")))
        assertFalse(filtered(wechat("报告写好了吗")))
    }
}
