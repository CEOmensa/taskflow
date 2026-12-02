package cn.edu.cumt.taskflow

/**
 * 微信「简单聊天消息」过滤（第一版词库）。
 *
 * ## 它做什么
 *
 * 收到**微信**通知后，先看通知正文：
 *
 * - 整条正文命中词库 → 这条通知**不录入** TaskFlow（不进消息面板、也进不了回收站）；
 * - 不命中 / 内容不完整 / 无法可靠判断 → 照旧走现有流程。
 *
 * ## 它不做什么
 *
 * - 不碰微信里的消息：只是在 TaskFlow 这边不录入，不删不改微信；
 * - 不影响其他应用：只对 [WECHAT_PACKAGE] 生效；
 * - 不猜任务、不改清单、不调模型：这一层只做「要不要录入」的判断；
 * - 不声称能读微信的完整聊天记录：它判断的只是 TaskFlow 从**系统通知**
 *   里实际拿到的那一段内容。
 *
 * ## 为什么把规则写成纯函数
 *
 * 通知对象（[android.service.notification.StatusBarNotification]、
 * [android.app.Notification]、extras）在 JVM 单测里是框架 stub，碰一下就抛异常。
 * 所以这里把「从通知里取正文」和「怎么判定」拆开：
 * 取正文那部分在 [NotificationSpool] 里，本类只做纯判断——
 * 规则因此能被完整覆盖在普通单元测试里。
 *
 * ## 词库
 *
 * 第一版词表是负责人 2026-12-02 确认的范围，共 **279 条**，按下面的十个分组集中维护。
 * 条目**不增不减**（原始清单里没有重复项，去重后仍是 279 条）。
 *
 * ⚠️ 取舍（负责人已知并接受）：这份名单偏积极。像「收到」「不行」「没时间」「晚点见」
 * 单独出现时，也可能是重要反馈或约见信息，第一版仍按名单过滤。
 */
object WeChatMessageFilter {

    /** 微信的包名。只有它会走这套过滤。 */
    const val WECHAT_PACKAGE = "com.tencent.mm"

    /**
     * 首尾可以剥掉的**陈述性标点**。
     *
     * **故意不含问号**（中英文都不含）：带问号的正文一律保留——
     * 「可以？」「收到没？」是在提问，不是回复，不能因为剥标点被误判。
     */
    private const val EDGE_PUNCTUATION = "。，、；：!！…,.;:·"

    /** 同意、答应和确认（43 条）。 */
    private val AGREEMENT: Set<String> =
        setOf(
            "好", "好的", "好吧", "好呀", "好啊", "好哒", "好滴", "好嘞", "行", "行吧", "行啊", "行呀", "行的",
            "可以", "可以啊", "可以呀", "可以的", "可以可以", "没问题", "没问题的", "没问题啊", "没问题呀", "没问题啦",
            "当然", "当然可以", "当然没问题", "同意", "赞同", "赞成", "成交", "就这样", "就这么定了", "就这么办", "听你的",
            "听你的吧", "都行", "都可以", "随便", "随意", "看你", "看你吧", "你定", "你决定",
        )

    /** 收到和知晓（26 条）。 */
    private val ACKNOWLEDGEMENT: Set<String> =
        setOf(
            "收到", "收到啦", "收到咯", "收到哈", "收到收到", "已收到", "已阅", "阅", "知道了", "知道啦", "知道咯",
            "了解", "了解了", "了解啦", "明白", "明白了", "明白啦", "懂了", "懂啦", "懂的", "清楚了", "记住了", "记下了",
            "记得了", "我知道了", "我明白了",
        )

    /** 肯定和简单回答（35 条）。 */
    private val AFFIRMATION: Set<String> =
        setOf(
            "嗯", "嗯嗯", "嗯呐", "嗯哼", "嗯呢", "嗯啦", "哦", "哦哦", "噢", "噢噢", "噢哦", "喔", "喔喔", "对",
            "对对", "对对对", "对的", "对呀", "对啊", "是", "是的", "是啊", "是呀", "没错", "没错的", "确实",
            "确实是", "没错没错", "OK", "ok", "Ok", "okay", "Okay", "OK了", "ok了",
        )

    /** 否定和拒绝（23 条）。 */
    private val NEGATION: Set<String> =
        setOf(
            "不", "不用", "不用了", "不用啦", "不需要", "不需要了", "不了", "不了吧", "算了", "算了吧", "没有", "没有了",
            "没了", "不是", "不是的", "不对", "不对的", "不行", "不可以", "不太行", "不太可以", "没空", "没时间",
        )

    /** 感谢与回应（31 条）。 */
    private val THANKS: Set<String> =
        setOf(
            "谢谢", "谢谢你", "谢谢您", "谢谢啦", "谢谢了", "谢谢哈", "谢谢啊", "谢谢呀", "谢谢谢谢", "多谢", "多谢了",
            "感谢", "感谢你", "感谢您", "辛苦了", "辛苦啦", "辛苦你了", "辛苦您了", "麻烦了", "麻烦你了", "麻烦您了",
            "不客气", "别客气", "不用客气", "不用谢", "不谢", "客气了", "客气啦", "小意思", "举手之劳", "应该的",
        )

    /** 道歉、谅解和安慰（23 条）。 */
    private val APOLOGY: Set<String> =
        setOf(
            "抱歉", "抱歉啊", "抱歉啦", "对不起", "对不起啊", "不好意思", "不好意思啊", "不好意思啦", "很抱歉", "没关系",
            "没关系的", "没事", "没事儿", "没事的", "没事啦", "没事了", "没事哈", "不碍事", "不要紧", "不要紧的", "没什么",
            "没什么的", "没啥",
        )

    /** 问候、告别和休息（26 条）。 */
    private val GREETING: Set<String> =
        setOf(
            "早", "早啊", "早呀", "早安", "早上好", "中午好", "下午好", "晚上好", "晚安", "晚安啦", "晚安安", "好梦",
            "再见", "再见啦", "拜拜", "拜拜啦", "拜了个拜", "回见", "下次见", "改天见", "回头见", "晚点见", "早点休息",
            "早点睡", "早点睡吧", "晚安好梦",
        )

    /** 笑声和情绪（19 条）。 */
    private val LAUGHTER: Set<String> =
        setOf(
            "哈", "哈哈", "哈哈哈", "哈哈哈哈", "哈哈哈哈哈", "哈哈哈哈哈哈", "嘿嘿", "嘿嘿嘿", "嘻嘻", "嘻嘻嘻", "呵呵",
            "呵呵呵", "呵呵哒", "哇", "哇哦", "哇塞", "好耶", "耶", "耶耶",
        )

    /** 夸赞、鼓励和共鸣（32 条）。 */
    private val PRAISE: Set<String> =
        setOf(
            "真棒", "太棒了", "好棒", "好棒啊", "好厉害", "厉害", "厉害了", "牛", "牛啊", "真牛", "不错", "不错啊",
            "不错不错", "真好", "太好了", "很好", "很好啊", "很好很好", "真不错", "好样的", "加油", "加油啊", "加油呀",
            "加油加油", "辛苦辛苦", "是吧", "就是", "就是说", "我也是", "我也一样", "一样", "一样的",
        )

    /** 随口回应和结束聊天（21 条）。 */
    private val CHITCHAT: Set<String> =
        setOf(
            "好的好的", "好好好", "行行行", "嗯嗯嗯", "对对对对", "好吧好吧", "那好吧", "那行吧", "那就好", "这样啊",
            "这样呀", "原来如此", "原来是这样", "这样子", "这样子的", "知道知道", "明白明白", "好嘞好嘞", "就这样吧", "先这样",
            "先这样吧",
        )

    /**
     * 第一版词表（负责人 2026-12-02 确认，279 条）。
     */
    val WORDS: Set<String> =
        AGREEMENT +
            ACKNOWLEDGEMENT +
            AFFIRMATION +
            NEGATION +
            THANKS +
            APOLOGY +
            GREETING +
            LAUGHTER +
            PRAISE +
            CHITCHAT

    /**
     * 判定输入：把「从通知里取正文」和「怎么判定」分开。
     *
     * @param packageName 通知来源包名。
     * @param bodyCandidates 从通知各字段取到的候选正文（各字段分别给出，空的可不给）。
     * @param undecidable 无法可靠判断时为 true：合并摘要、内容被隐藏、正文取不到等。
     */
    data class Input(
        val packageName: String,
        val bodyCandidates: List<String>,
        val undecidable: Boolean = false,
    )

    /**
     * 这条通知要不要被过滤掉。
     *
     * 规则（只允许**整条正文**命中）：
     * 1. 不是微信 → 不过滤；
     * 2. 无法可靠判断（合并 / 隐藏 / 取不到） → 不过滤；
     * 3. 候选正文去空白后**必须只有一种**内容：出现两段不同内容时，
     *    「整条正文」就不是那一小段，判不准 → 不过滤；
     * 4. 去掉首尾空白与首尾陈述性标点后，精确匹配词库 → 过滤；
     * 5. 剩下带问号的一律不过滤。
     */
    fun shouldFilter(input: Input): Boolean {
        if (input.packageName != WECHAT_PACKAGE) {
            return false
        }
        if (input.undecidable) {
            return false
        }
        val bodies = input.bodyCandidates
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        if (bodies.isEmpty()) {
            // 空正文、缺字段：保留。
            return false
        }
        if (bodies.size > 1) {
            // 通知里有多段内容：整条正文不是其中那一小段，判不准就保留。
            return false
        }
        val normalized = normalize(bodies.first())
        if (normalized.isEmpty()) {
            return false
        }
        if (normalized.any { it == '?' || it == '\uff1f' }) {
            // 有问号 = 在提问，不是回复。问号不在可剥离标点里，这里再确认一次。
            return false
        }
        return normalized in WORDS
    }

    /**
     * 去掉首尾空白与首尾的陈述性标点。
     *
     * 只动首尾：中间的文字和标点一个字不改。
     * 问号不在可剥离集合里，所以「可以？」会保持原样，交给 [shouldFilter] 保留。
     */
    fun normalize(body: String): String {
        var text = body.trim()
        while (text.isNotEmpty() && EDGE_PUNCTUATION.indexOf(text.first()) >= 0) {
            text = text.substring(1).trimStart()
        }
        while (text.isNotEmpty() && EDGE_PUNCTUATION.indexOf(text.last()) >= 0) {
            text = text.substring(0, text.length - 1).trimEnd()
        }
        return text
    }
}
