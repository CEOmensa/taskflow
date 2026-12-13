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
     * 微信的占位符（2026-12-03 追加，2 条）。
     *
     * 微信把「[动画表情]」这类占位直接放进通知正文。一条只有占位符的通知
     * 没有任何信息量，录进来只是噪声，所以按「整条正文命中」处理。
     *
     * ⚠️ 只有**整条正文**就是占位符时才过滤：
     * 「明天下午开会[动画表情]」照旧保留（那是带内容的真实消息）。
     */
    private val PLACEHOLDER: Set<String> =
        setOf(
        "[动画表情]",
        "【动画表情】",
        )

    /**
     * 第一版词表（负责人 2026-12-02 确认，279 条）+ 占位符 2 条 = 281 条。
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
            CHITCHAT +
            PLACEHOLDER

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
        /**
         * 通知标题。
         *
         * 微信的标题常是发送人或群名，但**支付通知**的标题里会出现「微信支付」
         * 这个品牌标识——判定交易结果时要用，所以一并取来。
         */
        val title: String? = null,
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
        // 用户要求：正文包含“记得”时必须进入后续消息判断。
        if (bodies.any { it.contains("记得") }) return false
        // 支付判定放在「多段内容」检查**之前**：支付通知的信号本来就分散在
        // 标题（品牌标识）和正文（金额、结果语汇）里，不能因为有两段就漏掉。
        if (isPaymentResult(input.title, bodies)) {
            return true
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

    // ---------------------------------------------------------------------
    // 微信支付交易结果
    // ---------------------------------------------------------------------

    /** 微信支付的品牌标识。只有确切出现它，才继续往下看。 */
    private const val PAYMENT_BRAND = "微信支付"

    /**
     * 金额：必须形如「50 元」「50块」「¥50.00」「¥1,200.00」。
     *
     * 只认**带货币单位**的数字——光有数字不算金额。
     */
    private val PAYMENT_AMOUNT = listOf(
        Regex("""\d+(?:,\d{3})*(?:\.\d+)?\s*元"""),
        Regex("""\d+(?:,\d{3})*(?:\.\d+)?\s*块"""),
        Regex("""[¥￥]\s*\d+(?:,\d{3})*(?:\.\d+)?"""),
    )

    /**
     * 交易结果语汇：只收「这笔交易已经发生」的说法。
     *
     * **刻意不含**单独的「收款」「转账」「退款」——那三个词在聊天里太常见
     * （「我用微信支付给你转了 50 元」），加上它们会误伤普通聊天。
     */
    private val PAYMENT_RESULT_WORDS = listOf(
        "支付成功", "已支付", "支付完成", "付款成功", "已付款", "已完成支付",
        "交易成功", "收款成功", "已收款", "已收到款", "收到款",
        "转账成功", "已转账", "退款成功", "已退款", "到账", "已到账",
    )

    /**
     * 「支付片段」：判断一段文字**是不是只讲了支付这件事**时，要剥掉的东西。
     *
     * 比 [PAYMENT_RESULT_WORDS] 多三个裸词（收款 / 转账 / 退款）——
     * 它们不作为「必须出现的信号」，只用来剥掉残差，
     * 这样「微信支付收款 ¥50.00」能被认成纯支付，而
     * 「我用微信支付给你转账了 50 元」剥完还剩东西 → 保留。
     */
    private val PAYMENT_FRAGMENTS: List<String> =
        (listOf(PAYMENT_BRAND) + PAYMENT_RESULT_WORDS + listOf("收款", "转账", "退款"))
            .sortedByDescending { it.length }

    /** 剥掉支付片段后剩下的标点与空白，不算「还有别的内容」。 */
    private const val PAYMENT_SEPARATORS =
        " \t\n\r，,。.、；;：:！!？?（）()[]【】{}<>《》「」『』\"'“”‘’…—－_~～·*#"

    /**
     * 这段文字里有没有金额。
     */
    private fun containsAmount(text: String): Boolean =
        PAYMENT_AMOUNT.any { it.containsMatchIn(text) }

    /**
     * 剥掉所有支付片段与分隔标点后，还剩下什么。
     *
     * **空** = 这段文字只讲了支付这件事；
     * 非空 = 里面还有别的东西（一句待办、一个称呼……）→ 不能当交易结果。
     */
    private fun residualOf(text: String): String {
        var rest = text
        for (pattern in PAYMENT_AMOUNT) {
            rest = pattern.replace(rest, " ")
        }
        for (fragment in PAYMENT_FRAGMENTS) {
            rest = rest.replace(fragment, " ")
        }
        return rest.trim { ch -> ch.isWhitespace() || PAYMENT_SEPARATORS.indexOf(ch) >= 0 }
    }

    /**
     * 这段文字本身是不是一个完整的支付块：含品牌标识 + 含金额 + 剥完没剩下东西。
     */
    private fun isFullPaymentBlock(text: String): Boolean =
        text.contains(PAYMENT_BRAND) && containsAmount(text) && residualOf(text).isEmpty()

    /**
     * 这段文字是不是「只有金额、没有别的东西」（品牌由标题提供时用）。
     */
    private fun isAmountOnly(text: String): Boolean =
        containsAmount(text) && residualOf(text).isEmpty()

    /**
     * 这条通知能不能**可靠识别**为「单纯的微信支付交易结果」。
     *
     * 判据是「**单纯**」，不是「关键词凑齐了」：
     *
     * 1. 来源必须是微信（调用方保证）；
     * 2. 整条通知里不能有问号——在提问就不是交易结果；
     * 3. 存在一个**支付块**：
     *    · 某个正文候选自己就同时含「微信支付」+ 金额 + 没有其它内容；**或者**
     *    · 标题整条就是品牌标识（剥完没剩下东西）+ 某个正文候选只有金额；
     * 4. 支付块之外的其它正文候选**不能有非支付内容**（剥完必须为空）。
     *
     * ## 为什么逐段判、不拼接
     *
     * 早先的写法是把标题和所有正文**拼起来**找三个关键词。那样会误杀：
     * 一条普通聊天，只要它的某处提到「微信支付」、另一处提到金额、
     * 再有一处提到「支付成功」，就会被拼成一条不存在的交易通知。
     * 现在改成**逐段判**：品牌与金额必须落在**同一段**里，
     * 两段正文之间**不互相借用**信息。
     *
     * ## 标题只提供品牌标识
     *
     * 微信通知的标题是发送人/群名，属于**来源信息**而不是消息内容，
     * 所以它不参与「有没有额外内容」的判断；它只在一件事上有用：
     * 整条标题就是「微信支付」时，替正文补上品牌标识。
     *
     * ## 仍然保留的情况（宁可多留，不可误删）
     *
     * 真实微信的通知格式**尚未在真机/真实微信上验证**。这里按「整条只讲支付」
     * 这一条保守特征识别：只要还夹着别的话、或者问句、或者格式认不出来，
     * 一律保留。负责人说的「微信支付：金额」按本判据即可命中，
     * **不要求**一定出现「支付成功」这类字样。
     */
    private fun isPaymentResult(title: String?, bodies: List<String>): Boolean {
        if (bodies.isEmpty()) {
            return false
        }
        val texts = listOfNotNull(title) + bodies
        if (texts.any { it.contains('?') || it.contains('\uff1f') }) {
            // 在提问，不是在通知一笔已经发生的交易。
            return false
        }

        // 支付块：优先用「某个正文候选自己就是支付块」。
        var block = bodies.firstOrNull { isFullPaymentBlock(it) }
        if (block == null) {
            // 否则看「纯品牌标题 + 只有金额的正文候选」这一种组合。
            // 注意：**两段正文之间不组合**。
            val titleIsBrandOnly =
                title != null && title.contains(PAYMENT_BRAND) && residualOf(title).isEmpty()
            if (titleIsBrandOnly) {
                block = bodies.firstOrNull { isAmountOnly(it) }
            }
        }
        if (block == null) {
            return false
        }

        // 支付块之外，不能还有别的内容。
        for (other in bodies) {
            if (other == block) {
                continue
            }
            if (residualOf(other).isNotEmpty()) {
                return false
            }
        }
        return true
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
