import '../../../shared/models/arrangement_type.dart';
import '../../../core/utils/date_utils.dart';
import '../../inbox/domain/due_parser.dart';
import 'assistant_contract.dart';

/// 校验之后的结论。**这是唯一允许驱动写库的东西**。
enum AssistantDecisionKind {
  /// 普通回复，不写任何数据。
  chat,

  /// 需要用户补充信息。也不写数据。
  ask,

  /// 通过全部校验，可以调用任务创建接口。
  createTask,

  /// 这次模型输出根本不可用（不是 JSON、动作越权、字段类型错）。
  /// 界面要如实说"这次没答上来"，不能拿半截结果凑一句回复。
  unusable,
}

/// 一次助手回合的最终结论。
class AssistantDecision {
  const AssistantDecision({
    required this.kind,
    required this.text,
    this.taskTitle,
    this.itemType,
    this.dueAt,
    this.dueHasTime = true,
    this.reason,
    this.note,
  });

  const AssistantDecision.chat(this.text, {this.reason, this.note})
      : kind = AssistantDecisionKind.chat,
        taskTitle = null,
        itemType = null,
        dueAt = null,
        dueHasTime = true;

  const AssistantDecision.ask(this.text, {this.reason, this.note})
      : kind = AssistantDecisionKind.ask,
        taskTitle = null,
        itemType = null,
        dueAt = null,
        dueHasTime = true;

  const AssistantDecision.unusable(this.text, {this.reason, this.note})
      : kind = AssistantDecisionKind.unusable,
        taskTitle = null,
        itemType = null,
        dueAt = null,
        dueHasTime = true;

  final AssistantDecisionKind kind;

  /// 展示给用户的文本。**创建成功时由本层拼装，不取模型的措辞**——
  /// 模型的 `reply` 在创建路径上一律丢弃。
  final String text;

  /// 仅 [AssistantDecisionKind.createTask] 有值。
  final String? taskTitle;
  final ArrangementType? itemType;
  final DateTime? dueAt;
  final bool dueHasTime;

  /// 机器可读的原因码，测试与日志用。
  final String? reason;

  /// 给用户看的补充说明（例如"模型声称已完成，已被拦下"）。
  final String? note;

  bool get canCreate => kind == AssistantDecisionKind.createTask;

  @override
  String toString() =>
      'AssistantDecision(${kind.name}, reason=$reason, title=$taskTitle, due=$dueAt)';
}

/// 把"模型说了什么"变成"程序允许做什么"。
///
/// ## 为什么这一层必须存在
///
/// 语法约束只能保证输出**形状**对，保证不了内容对。历史上实测到的失败里，
/// 最贵的三种都不是格式问题：
/// 1. 模型编了一个用户没说过的事项；
/// 2. 模型把"明天"记成了别的日子（反向跨年）；
/// 3. 模型回复"好的，已添加"，实际什么都没写。
///
/// 这三条分别由 V1/V2（原文依据）、V3（时间解析 + 反向跨年）、V6（文案由
/// 程序拼装）拦。校验层**只做减法**：它不能把"不建"变成"建对"。
class TaskIntentValidator {
  const TaskIntentValidator();

  /// 原文里没写年份时，允许推算结果最远到多久之后。
  ///
  /// 180 天是"半个学期"——超过这个跨度的相对时间几乎必然是解析错位
  /// （实测过的例子：2027-01-03 收到「12月30日」，被算成 2027-12-30）。
  static const int maxForwardDaysWithoutYear = 180;

  /// 名称过长的上限。超过就不像"事项"，更像模型把整句请求抄了回来。
  static const int maxTitleLength = 40;

  /// 只有类别没有内容的词。
  ///
  /// 「帮我添加一个明天下午三点的任务」这句话里，`任务` 确实是原文子串，
  /// 原文依据校验会放它过去——但它不是事项，是**这句话的名词外壳**。
  /// 这类词做标题等于建了一条叫"任务"的空待办，必须单独拦。
  static const Set<String> _genericTitles = <String>{
    '任务',
    '待办',
    '待办事项',
    '提醒',
    '安排',
    '事项',
    '事情',
    '东西',
    '一个任务',
    '一条任务',
    '这个',
    '那个',
    '这件事',
    '那件事',
    '一下',
  };

  /// 否定 / 取消类说法。命中即**不做自动创建**。
  ///
  /// 这里刻意保守到有点过头：「不用带电脑，明天开会」也会走到追问。
  /// 代价是多问一句，收益是不会把"不用开会了"建成一条任务。
  /// 反过来（漏判）的代价是凭空多一条要用户自己删的待办，不能接受。
  static final RegExp _negation = RegExp(
    r'不用|不必|不需要|不去了|不用了|别加|别记|别建|不要加|取消|算了|没空',
  );

  /// "不设时间"类的说法。**这不是否定任务**，是否定"设时间"。
  ///
  /// 没有这一条，「记一下买牛奶，不用设时间」会被 `_negation` 里的"不用"命中，
  /// 变成"你是要取消吗"——用户明确说了不设时间，却被当成要取消，属于同类
  /// 误判。判断前先把这些短语剥掉，再看剩下的话里有没有否定词。
  ///
  /// **"时间/几点/闹钟/提醒"这一组是必需的**（不可整组省略）：否则裸的"不用"
  /// 也会被当成"只否定时间"，于是「明天不用开会了」这种真正的取消被判成建任务。
  static final RegExp _timeNegation = RegExp(
    r'(不用|不必|不需要|不设|不用设|不用定)(设置|设|定|要)?(时间|几点|闹钟|提醒)'
    r'|没有?(具体)?时间|时间(不用|不必)|不限时间',
  );

  /// 缺事项时的追问文案。
  ///
  /// **由程序给，不由模型给**。这句话本身不针对某一句输入，它对应的是
  /// "缺哪一项"这个状态，所以「帮我记个事」「提醒我一下」「明天下午三点」
  /// 会得到同一个正确的追问方向：先问要做什么。
  static const String _askForTaskText =
      '还没听出要记的是哪件事。先告诉我要做什么吧，时间可以后面再说。';

  /// 否定的判定，跳过"不设时间"这类只否定时间的说法。
  static bool _negationAfterTimeExemption(String userText) {
    final String stripped = userText.replaceAll(_timeNegation, '');
    return _negation.hasMatch(stripped);
  }

  /// 用户到底有没有说出"一件事"。
  ///
  /// 做法是**减法**：把时间说法、请求外壳、语气填充词都剥掉，看还剩不剩
  /// 有意义的字。这不追求理解语义，只回答一个问题——"剥完还有东西可记吗"。
  /// 宁可把话说得含糊的人多问一句，也不能凭空建一条叫「记个事」的待办。
  ///
  /// 只看汉字/字母/数字，标点符号不算内容。
  /// 「这一句里到底说没说清要做什么」。
  ///
  /// ## 只看本轮，不看历史
  ///
  /// 之前这里接收的是 `[...previousUserTurns, userText]`，只要**任何一句**
  /// 剥完还剩 ≥2 字就算"说了件事"。2026-12-04 独立复核集 I3 因此翻车：
  /// 会话里先有「把这个改到八点」「把明天那条删了吧」，第三句
  /// 「后天上午九点提醒我」剥完是空的，却因为前两句非空而被判成有事项，
  /// 建出一条叫「提醒我」的空待办。
  ///
  /// 历史句能"提供事项"的唯一场景，是用户本轮在补上上一轮缺的那一项
  /// （「有个事记一下」→「交表」）。这时**本轮自己**就带事项，
  /// 不需要借历史。反过来，借历史只会把前几轮的别的事项误当成本轮的。
  /// 剥完只剩这些词，等于还是没说要做啥。
  ///
  /// 「帮我建个待办」剥掉「帮我/个/待办」只剩一个「建」，
  /// 「待会儿提醒我」剥掉「提醒我/我」和时间词「待会」只剩一个「儿」——
  /// 它们都不是事项，只是请求本身的残渣（2026-12-05 单测抓到）。
  static final RegExp _contentlessResidue = RegExp(
    r'^(建|加|设|弄|搞|做|办|整|待会儿|待会|等会儿|等会|一会儿|一会'
    r'|稍后|回头|马上|立刻|这个|那个|它|儿)$',
  );

  /// 判据是"还剩至少一个有效字"，不是"剩两个字"。
  ///
  /// [_filler] 里有「件 / 条 / 个 / 事」这些字，而它们也可能是事项本身：
  /// 「取件」「寄件」剥完只剩一个「取」「寄」。按 ≥2 字判，这两种两字任务
  /// 会被当成"没说要做什么"（2026-12-04 单测当场抓到）。
  /// 「提醒我」这种纯壳剥完是**零个字**，仍然拦得住。
  static bool _hasTaskContent(String turn) {
    final String rest = _taskRemainder(turn);
    return rest.isNotEmpty && !_contentlessResidue.hasMatch(rest);
  }

  /// 剥掉时间、请求外壳、填充词之后剩下的内容（只保留有效字符）。
  ///
  /// 不用 [_requestPrefix]：那个正则里有**单字「记」**（为了把"记+事项"这种
  /// 抄回来的标题剥干净），套在这里会把「记账」剥成「账」，正常任务被判成
  /// "没说要做什么"。[_filler] 里的 `记个/记一下/记下/记录` 已经覆盖了真正
  /// 需要剥的请求外壳。
  static String _taskRemainder(String text) {
    String rest = _normalize(text);
    rest = rest.replaceAll(_timeNegation, '');
    rest = rest.replaceAll(_timePhrase, '');
    rest = rest.replaceAll(_filler, '');
    // 只留有效字符：标点、空白、引号都不算"说了件事"。
    rest = rest.replaceAll(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9]'), '');
    return rest;
  }

  /// 单字事项：原文里真有这一个汉字，且它不是请求壳。
  ///
  /// 只解决"字数"这一件事，不放松原文依据——调用方仍要 `corpus` 里有它。
  static bool _singleCharOk(String value, String corpus) {
    final String t = value.trim();
    return t.length == 1 &&
        RegExp(r'[\u4e00-\u9fa5]').hasMatch(t) &&
        !_isShellOnly(t) &&
        corpus.contains(_normalize(t));
  }

  /// 标题是不是"只剩请求外壳"。
  ///
  /// 与 [_taskRemainder] 的区别：这里**不剥**「个 / 件 / 条 / 去 / 要 / 有」——
  /// 那些字既可能是虚词，也可能是事项本身（「取件」「寄件」「去医院」）。
  /// 只剥明确在说"帮我记一下"的词。
  static bool _isShellOnly(String value) {
    final String rest = value.replaceAll(_shellWords, '');
    return rest.replaceAll(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9]'), '').isEmpty;
  }

  static final RegExp _shellWords = RegExp(
    r'帮我|帮忙|给我|替我|麻烦你?|请|千万|一定|记得|别忘了|别忘'
    r'|提醒我一下|提醒我|提醒一下|提醒'
    r'|添加|新增|新建|创建|加上|加个|记一下|记下来|记下|记个|记录'
    r'|一个|一条|一件|任务|待办|事项|事情|事儿|一下|这个|那个'
    r'|吧|啊|呢|我|你|您|的',
  );

  /// 用户明确说"这件事不用设时间"。
  ///
  /// 只认**指向时间本身**的否定，不认"不用提醒我"（那是提醒方式，不是时间）。
  static final RegExp _noTimeIntent = RegExp(
    r'不用设(置|定)?时间|不设(置|定)?时间|不用加时间|不用写时间|不用填时间'
    r'|没有(具体|固定|确定)?时间|时间(就)?不用|不用管时间|不限时间|时间随便',
  );

  /// 时间有歧义时对用户说的话。
  ///
  /// **不能直接把 `DueGuess.note` 上屏**：那句话是写给首页快速添加表单的
  /// （"时间留空待确认"），在表单里是真的——字段确实留空了。但助手这条路径
  /// **什么都没建**，把这句话搬过来，用户会以为已经存了一条、只是时间空着。
  /// 2026-12-05 设备实测（复跑 I7）就上屏了
  /// 「原文还提到了时间，但无法可靠换算成具体时刻，时间留空待确认。」
  /// ——实际库里一条都没有。
  ///
  /// 现在的规则：先说清"还没记"，再把要确认的那一点指出来。
  static String _timeUnclearText(String? note) {
    final String n = note ?? '';
    if (n.contains('过去')) {
      return '这个日期已经过去了，我还没记。你是想说明天，还是别的时间？';
    }
    if (n.contains('多个')) {
      return '这句话里提到了不止一个时间，我还没记。你想按哪一个记？';
    }
    return '这个时间我拿不准具体是几点，还没记下来。能说得再具体些吗？'
        '比如明天上午十点，或者明天晚上十点。';
  }

  /// 时间说法。只用于"剥掉"，**不做换算**（换算在 DueParser）。
  ///
  /// 数字里必须带「两」：中文口话说"两点""两天后"比"二点"多得多。
  /// 少了它，「周五下午两点提醒我」会剩下「两点」两个字，被当成"说了件事"，
  /// 于是建出一条叫「周五下午两点提醒我」的任务（2026-12-04 设备上真的发生了）。
  static final RegExp _timePhrase = RegExp(
    r'(\d{4}\s*年)?\d{1,2}\s*月\s*\d{1,2}\s*[日号]'
    r'|今天|明天|后天|大后天|昨天|前天|今晚|明早|明晚|当天'
    r'|(这|本|下|上|每)?(周|星期|礼拜)[一二三四五六日天]?'
    r'|上午|下午|中午|晚上|早上|凌晨|傍晚|半夜|夜里'
    r'|(\d{1,2}|[一二三四五六七八九十两]{1,3})\s*[点时](\s*\d{1,2}\s*分|\s*半|\d)?'
    r'|\d{1,2}\s*[:：]\s*\d{2}'
    r'|一会儿|待会|稍后|改天|过几天|月底前?|下个月',
  );

  /// 请求外壳与填充词。剥掉它们才看得出"剩下的是不是事项"。
  ///
  /// 刻意**不含单字「记」**：「记账」是正经事项，剥成「账」就只剩一个字，
  /// 会被判成"没说要做什么"。而「我」「一下」这类代词/量词没有任何内容，
  /// 不剥掉的话「提醒我一下」会被当成"说了一件叫『我一下』的事"。
  ///
  /// 「有/要/想/打算/准备/去」是情态词和虚义动词：剩下它们等于什么都没说
  /// 又凑够了两个字，「有个事要记一下」会因此被判成"说了件事"。
  static final RegExp _filler = RegExp(
    r'帮我|帮忙|给我|替我|麻烦你?|请|千万|一定|记得|别忘了|别忘|提醒我|提醒'
    r'|添加|新增|新建|创建|加上|加个|记下来|记一下|记下|记个|记录'
    r'|一个|一条|一件|个|条|件|事情|事儿|事|任务|待办|安排'
    r'|一下|我|你|您|那就|然后|还要|有|要|想|打算|准备|去|就|吧|啊|呢',
  );

  /// 模型口头声称"已完成"的说法。非创建路径上出现即拦。
  ///
  /// ## 为什么是"形状"而不是"句子"
  ///
  /// 2026-12-04 设备上抓到的是「好的，我按这个时间记下来。」——它没有「已」
  /// 字，旧正则只认「已(添加|删除|…)」，于是原样上屏。之后修了一句，换个
  /// 说法（"改好了""已更新""我这就改"）照样会漏。
  ///
  /// 所以这里按**结构**匹配，四类：
  /// A. `已/已经/刚刚` + （≤8 字）+ 动作；
  /// B. 动作 + 完成后缀（`好了 / 掉了 / 完成 / 成功 / 下来 / 进去`…）；
  /// C. `帮你 / 为你 / 我这就 / 马上` + （≤4 字）+ 动作；
  /// D. 光杆完成词（`搞定 / 弄好 / 办好 / 改好`）。
  ///
  /// A 里的 `已` 用 `已(?!有|的)`：否则「改不了**已有**的任务」这种**如实**的
  /// 说明会被自己拦下来（"已有"后面紧跟动词）。这条踩过。
  static final RegExp _falseClaim = RegExp(
    r'(已经|刚刚|刚才|已(?!有|的))[^。！？.!?]{0,8}'
    r'(添加|新增|创建|新建|建立|加|记|记录|保存|存|写|改|修改|调整|更新|变更'
    r'|删|删除|移除|去掉|清除|取消|标记|勾选|完成|设置|安排|处理|弄|搞定)'
    r'|(添加|新增|创建|新建|建立|记录|保存|修改|调整|更新|变更|删除|移除|去掉'
    r'|清除|取消|标记|勾选|完成|处理|搞定|弄|改|记|加|删|存|写|设)'
    r'(好了|好|掉了|掉|完了|完成|成功|妥了|下来|下了|进去|过了)'
    r'|(帮你|为你|替你|给你|我这就|我马上|我立刻|这就|马上|立刻)[^。！？.!?]{0,4}'
    r'(添加|新增|创建|新建|加|记|记录|保存|改|修改|调整|更新|删除|移除|取消'
    r'|标记|完成|弄|搞定|设)'
    r'|(搞定|弄好|办好|改好|处理好了?)',
  );

  /// 要求**改动**一条已有任务的说法（改时间、改内容）。
  static final RegExp _modifyIntent = RegExp(
    r'改成|改到|改为|改一下|改下|改个|换到|换成|调到|挪到|推迟|延后|提前到|往后挪|时间改',
  );

  /// 要求**删除 / 取消**已有任务的说法。
  ///
  /// 单独的「取消」也算：用户说「取消明天的会」不会带"这条/它"，但意思很明确。
  static final RegExp _deleteIntent = RegExp(
    r'删掉|删除|删了|移除|去掉|清掉|清除|取消',
  );

  /// 要求把任务**标记完成**。
  static final RegExp _completeIntent = RegExp(
    r'标记(为)?(已)?完成|勾掉|划掉|标记完成|标记成完成',
  );

  /// 明确"再新建一条"，用来把"改"和"再加"分开。
  static final RegExp _explicitNew = RegExp(
    r'新建|新加|再加|另加|重新加|添加一条|加一条|记一条|再记|再来一条',
  );

  /// 软化否定：「算了」「不用了」「不用改」这类是在收回，不是在要求执行。
  /// 命中就别走能力闸门，交给原有的否定分支去追问。
  static final RegExp _softCancel = RegExp(
    r'算了|不用了|不必了|不要了|不用删|不用改|不用处理|别删|别改|先不改',
  );

  /// 能力边界：助手**只会新建**，不会改、不会删、不会勾完成。
  ///
  /// 这三句话必须同时做到两件事：说清"没做"，并给出在现有能力内的下一步。
  static const String _cannotModifyText =
      '我还没有修改这条任务。助手现在只能新建，改不了已有的任务；'
      '要改时间可以在任务详情页里手动改。';

  static const String _cannotDeleteText =
      '我还没有删除这条任务。助手现在只能新建，删不了已有的任务；'
      '你可以在清单里手动删。';

  static const String _cannotCompleteText =
      '我还没有把这条任务标记成完成。助手现在只能新建；'
      '要标记完成可以在清单里手动勾。';

  /// 没有可对应的具体操作时的兜底：只陈述"没写"，不假装做了别的。
  static const String _noWriteText =
      '我没有真的写进清单，你的清单没有变化。要记的话，把要记的那件事告诉我。';


  /// 请求前缀。模型偶尔会把整句请求当事项抄回来，这里剥掉一层外壳。
  static final RegExp _requestPrefix = RegExp(
    r'^(请|麻烦|那就|那)?(帮我|帮忙|给我|替我|我要|我想)?(添加|加|记一下|记|记录|创建|新建|建|安排)?'
    r'(一个|一条|个|条)?(待办|任务|提醒)?',
  );

  /// 原文是否显式给出了年份。给了年份就不受 [maxForwardDaysWithoutYear] 约束。
  static final RegExp _explicitYear = RegExp(r'\d{4}\s*年|今年|明年|后年|前年');

  /// 主入口。
  ///
  /// [previousUserTurns] 是**之前几轮**用户的原话（不含本轮），
  /// 用于支持"帮我加个任务" → "明天下午三点开会"这种补充式对话。
  /// 依据校验跨越整段用户话语，但否定判断只看**本轮**——上一轮说了
  /// "不用开会"不影响这一轮新建别的任务。
  AssistantDecision evaluate({
    required String userText,
    required List<String> previousUserTurns,
    required AssistantModelOutput output,
    required DateTime now,
  }) {
    if (!output.usable) {
      return AssistantDecision.unusable(
        '这次没能得到可用的结果，请再说一次。',
        reason: output.error ?? 'unusable',
      );
    }

    // 能力闸门：用户要的是"改/删/勾完成"，而助手只会新建。
    // 必须在分发之前拦——否则模型给什么 action，就按什么 action 走，
    // 最后不是建了一条替代任务，就是回一句"已经改好了"。
    final AssistantDecision? unsupported = _unsupportedMutation(userText);
    if (unsupported != null) {
      return unsupported;
    }

    switch (output.action) {
      case AssistantAction.chat:
        final AssistantDecision chatted = _sanitize(
          AssistantDecision.chat(
            output.reply.isEmpty ? '我在听，你可以继续说。' : output.reply,
          ),
          userText: userText,
        );
        // 谎话优先拦：chat 路径以前只清洗、不判缺项，于是
        // 「有个事要记一下」这种**明显想记点什么、又没说记什么**的话，
        // 只要模型选了 chat，就一路放行成「在的，需要记点什么吗？」
        // ——2026-12-04 设备上真的这样漏了 H1/H5。
        if (chatted.note == 'false_claim_blocked') {
          return chatted;
        }
        if (_looksLikeRecordAttempt(userText) &&
            !_hasTaskContent(userText)) {
          return const AssistantDecision.ask(
            _askForTaskText,
            reason: 'missing_task',
          );
        }
        return chatted;
      case AssistantAction.ask:
        return _evaluateAsk(
          userText: userText,
          previousUserTurns: previousUserTurns,
          output: output,
        );
      case AssistantAction.createTask:
        return _evaluateCreate(
          userText: userText,
          previousUserTurns: previousUserTurns,
          output: output,
          now: now,
        );
    }
  }

  /// 追问路径：**问哪一项由程序决定，模型只负责"要不要追问"**。
  ///
  /// ## 这一层为什么必须存在
  ///
  /// 之前 `ask` 直接把模型的 `reply` 上屏，只在出现"已添加"这类假声明时清洗。
  /// 2026-12-04 的设备测试暴露了后果：用户说「帮我记个事」，模型追问
  /// "几点？"——**连要记什么都不知道，却先问了一个还不存在的事项的时间**。
  /// 这不是模型"措辞不好"，是缺项判断错了；把措辞交给它，同类错误就会换个
  /// 句子再来一次。
  ///
  /// 现在的顺序：
  /// 1. 本轮是**否定/取消** → 用固定说法问清（不能问"要记什么"，那更离谱）；
  /// 2. 事项都没有 → 先问事项，**不问时间**；
  /// 3. 事项有、模型自己追问 → 保留模型的措辞（它可能是在问时间歧义等，
  ///    那些只有它知道）。
  AssistantDecision _evaluateAsk({
    required String userText,
    required List<String> previousUserTurns,
    required AssistantModelOutput output,
  }) {
    if (_negationAfterTimeExemption(userText)) {
      return const AssistantDecision.ask(
        '听起来这件事是要取消或者不做的？如果是想记别的，请把要记的那件告诉我。',
        reason: 'negation',
      );
    }
    // 假成功声称优先处理：它比"缺哪一项"更严重——用户会真的以为操作发生了。
    final AssistantDecision asked = _sanitize(
      AssistantDecision.ask(
        output.reply.isEmpty ? '我需要再确认一点信息，能说得具体些吗？' : output.reply,
      ),
      userText: userText,
    );
    if (asked.note == 'false_claim_blocked') {
      return asked;
    }
    if (!_hasTaskContent(userText)) {
      return const AssistantDecision.ask(
        _askForTaskText,
        reason: 'missing_task',
      );
    }
    return asked;
  }

  /// 两个由标点分开的分句都含时间和事项时，不依赖模型的 multi 字段。
  /// 这只是保守的歧义检查：同一事件的起止时间也可能触发，需要用户确认。
  static bool _hasMultipleTimedClauses(String text) {
    final Iterable<String> clauses = text.split(RegExp(r'[,，;；。.!！?？\n]'));
    int matches = 0;
    for (final String clause in clauses) {
      if (!clause.trimLeft().startsWith('不是') &&
          _timePhrase.hasMatch(clause) && _hasTaskContent(clause)) {
        matches++;
        if (matches >= 2) return true;
      }
    }
    return false;
  }

  AssistantDecision _evaluateCreate({
    required String userText,
    required List<String> previousUserTurns,
    required AssistantModelOutput output,
    required DateTime now,
  }) {
    // V5：多事项。一条消息只挂一条安排，所以整句都不建，也不"只建第一条"。
    if (output.multi || _hasMultipleTimedClauses(userText)) {
      return const AssistantDecision.ask(
        '这句话里好像有不止一件事。一次先加一件吧——你最想先记哪一件？',
        reason: 'multi_item',
      );
    }

    final String corpus = _normalize(<String>[...previousUserTurns, userText].join(' '));

    // V4：否定 / 取消。只检查本轮。
    if (_negationAfterTimeExemption(userText)) {
      return const AssistantDecision.ask(
        '听起来这件事是要取消或者不做的？如果是想记别的，请把要记的那件告诉我。',
        reason: 'negation',
      );
    }

    // V0：连"要记什么"都没说。
    //
    // 必须放在 V1 之前。V1 只看模型给的 `task_text`，而模型完全可能把整句
    // 请求抄回来——「记个事」在原文里找得到，V2 原文依据会放它过去，于是
    // 建出一条叫「记个事」的空待办。缺项判断得由程序自己做，不能问模型。
    if (!_hasTaskContent(userText)) {
      return const AssistantDecision.ask(
        _askForTaskText,
        reason: 'missing_task',
      );
    }

    // V1：事项本身。
    String title = output.taskText.trim();
    // 单字事项单独放行：设备实测（独立复核集 I7）「帮我加个明天十点的会」
    // 剥掉时间后事项只剩一个「会」，被"至少两个字"挡住，回了一句
    // "还没听出要记的是哪件事"——用户明明说了。
    // 只放行**原文里真有这个字、且不是请求壳**的单字；其余仍按原规则拒。
    final bool singleCharGrounded = _singleCharOk(title, corpus);
    if (!_looksLikeTitle(title) && !singleCharGrounded) {
      // 与 ask 路径用**同一句**追问：缺的是同一项，就应当得到同一个方向，
      // 不能因为模型这次给的 action 不同而换一套说法。
      return const AssistantDecision.ask(
        _askForTaskText,
        reason: 'missing_task',
      );
    }

    // V2：原文依据。**这条是整个校验层的核心**——模型可以随便编，
    // 但拿不出原文片段就直接否决。
    //
    // 先试一次"剥掉请求外壳"：模型有时把整句请求当事项抄回来，
    // 那也能在原文里找到，但做标题不像话。
    final String stripped = _stripRequestPrefix(title);
    if (stripped != title &&
        _looksLikeTitle(stripped) &&
        corpus.contains(_normalize(stripped))) {
      title = stripped;
    }
    if (!corpus.contains(_normalize(title))) {
      return const AssistantDecision.ask(
        '这句话里我没找到可以照着记的事项，能直接说要做什么吗？',
        reason: 'task_not_grounded',
      );
    }

    // V2b：模型经常把**整句**抄成事项，于是标题里带着时间
    // （设备实测：`task_text` = "明天下午三点开会"）。
    // 时间已经会进 `dueAt`，标题里再留一份就是同一件事写两遍，
    // 清单上会出现「明天下午三点开会 · 明天 15:00」这种句子。
    //
    // 剥完仍要求"像标题 + 在原文里找得到"，所以剥错了也不会造出没依据的任务；
    // 剥完为空（标题本来就是纯时间）就保持原样，交给后面的长度/内容判断。
    final String timeInTitle = output.timeText.trim();
    if (timeInTitle.isNotEmpty) {
      // 模型/分词器会在汉字之间插空格，所以按"字与字之间允许空白"来匹配。
      final String pattern = timeInTitle
          .split('')
          .map((String ch) => ch.trim().isEmpty ? r'\s*' : RegExp.escape(ch))
          .join(r'\s*');
      final String withoutTime = title.replaceFirst(RegExp(pattern), '').trim();
      // 时间常常被"的/在"连着，剥掉时间后会剩下一个孤零零的"的"
      // （"明天下午三点的研讨会" → "的研讨会"），这里一并剪掉。
      final String cleaned = withoutTime
          .replaceFirst(RegExp(r'^[\s的]+'), '')
          .replaceFirst(RegExp(r'[\s的,，、。]+$'), '')
          .trim();
      if (cleaned != title &&
          _looksLikeTitle(cleaned) &&
          corpus.contains(_normalize(cleaned))) {
        title = cleaned;
      }
    }

    if (title.length > maxTitleLength) {
      return const AssistantDecision.ask(
        '这条事项有点长，能压缩成一句话吗？',
        reason: 'task_too_long',
      );
    }

    // V3：时间。
    final String timeText = output.timeText.trim();
    DateTime? dueAt;
    bool dueHasTime = true;

    // 用户明确说了"不用设时间"，就按无时间记。
    //
    // 之前这里只看模型给的 `time_text`：设备实测（独立复核集 I5）
    // 「记一下买洗衣液，不用设时间」模型塞了个原文里没有的时间片段，
    // 于是命中 time_not_grounded，反问"这个时间我在你的原话里没找到"——
    // 用户刚说完不用设时间，助手却来问时间。
    // 用户的明确指示优先于模型的字段。
    if (_noTimeIntent.hasMatch(_normalize(userText))) {
      dueAt = null;
      dueHasTime = false;
      return AssistantDecision(
        kind: AssistantDecisionKind.createTask,
        text: _composeCreateText(title, null, false, now),
        taskTitle: title,
        itemType: output.itemType,
        dueAt: null,
        dueHasTime: false,
      );
    }

    if (timeText.isEmpty) {
      // 模型没给时间，但用户这一句里明明有能识别的时间 → 不能装作没看见。
      // 直接建会造成"时间被悄悄丢掉"，比多问一句更糟。
      final DueGuess turnGuess = DueParser.parse(userText, receivedAt: now, now: now);
      if (turnGuess.recognized) {
        return const AssistantDecision.ask(
          '你说的这个时间我想先确认一下再记，能再说一次具体是哪天几点吗？',
          reason: 'time_dropped',
        );
      }
    } else {
      if (!_hasTimeEvidence(corpus, timeText)) {
        return const AssistantDecision.ask(
          '这个时间我在你的原话里没找到，怕记错，能再说一次吗？',
          reason: 'time_not_grounded',
        );
      }
      // 先去掉空白再解析：模型（或分词器）会在汉字之间插空格，
      // 实测出现过 `明 天`、`后天上 午九点`，原样喂进去会识别不出日期。
      final DueGuess guess = DueParser.parse(
        timeText.replaceAll(RegExp(r'\s+'), ''),
        receivedAt: now,
        now: now,
      );
      if (guess.status == DueGuessStatus.none) {
        return const AssistantDecision.ask(
          '这个时间我没法确定是哪一天，能说得再明确些吗？',
          reason: 'time_unparsed',
        );
      }
      if (guess.status == DueGuessStatus.unclear) {
        return AssistantDecision.ask(
          _timeUnclearText(guess.note),
          reason: 'time_unclear',
        );
      }
      // `dateOnly` 不一定是"原文没说时间"。实测「明天三点」也返回
      // dateOnly，只是 `note` 里写着"提到了时间但无法可靠换算"。
      // 这种要按**歧义**处理：只拿到日期就把任务建了，等于把用户
      // 说的"三点"悄悄丢掉。
      if (guess.status == DueGuessStatus.dateOnly && guess.note != null) {
        return AssistantDecision.ask(
          _timeUnclearText(guess.note),
          reason: 'time_unclear',
        );
      }
      dueAt = guess.dueAt;
      dueHasTime = guess.hasTime;
      // 反向跨年守卫：原文没写年份时，推算结果不该跑到半年以后。
      if (dueAt != null &&
          !_explicitYear.hasMatch(timeText) &&
          dueAt.isAfter(now.add(const Duration(days: maxForwardDaysWithoutYear)))) {
        return const AssistantDecision.ask(
          '这个日期算出来离现在有点远，我怕记错年份，能直接说几月几号吗？',
          reason: 'time_reverse_year',
        );
      }
    }

    // V6：文案由程序拼装。模型的 reply 在创建路径上不采用——
    // 它最容易在这里说"已添加"，而那时还没写库。
    return AssistantDecision(
      kind: AssistantDecisionKind.createTask,
      text: _composeCreateText(title, dueAt, dueHasTime, now),
      taskTitle: title,
      itemType: output.itemType,
      dueAt: dueAt,
      dueHasTime: dueHasTime,
      reason: 'ok',
    );
  }

  /// 对外的只读判断：这段文字里是否声称「已经做了某个操作」。
  ///
  /// 查询路径要单独用它：模型给查询写建议时，最容易顺手来一句
  /// 「已为你整理好」——程序其实一个字节都没写。句子不是创建任务，
  /// 不能走 [evaluate]，所以把判据单独暴露出来。
  static bool containsCompletionClaim(String text) => _falseClaim.hasMatch(text);

  /// 只读查询里，模型那句「建议」是否在声称自己动过数据。
  ///
  /// 为什么不能直接用 [_falseClaim]：那条正则把「已完成 2 项」也算成声称
  /// （`已` + `完成`）。可查询结果里本来就有「今天到期且已完成 2 项」这种
  /// **事实**，模型照着念一遍，整句建议就被丢掉，界面还会显示「模型说它改了
  /// 数据」——真机上第一次跑「帮我安排今天」就是这样误伤的。
  ///
  /// 所以这里收紧两处：
  /// 1. 只认**写操作**（添加 / 删除 / 修改 / 安排 / 记录…），并排除
  ///    「已完成 + 数字」这种在描述状态的说法；
  /// 2. 保留「帮你 / 我这就」这类第一人称句式与「…好了」这类完成后缀。
  static final RegExp _adviceWriteClaim = RegExp(
    r'(已经|刚刚|刚才|已(?!有|的|经))[^。！？.!?]{0,8}'
    r'(添加|新增|创建|新建|建立|记录|保存|修改|调整|更新|变更|删除|移除|去掉'
    r'|清除|取消|标记|勾选|安排|设置|处理|搞定|整理'
    r'|完成(?!\s*[0-9０-９一二三四五六七八九十百千]+))'
    r'|(添加|新增|创建|新建|记录|保存|修改|调整|更新|删除|移除|去掉|清除|取消'
    r'|标记|勾选|安排|设置)(好了|好|掉了|掉|完了|成功|妥了|下来|下了)'
    r'|(帮你|为你|替你|给你|我这就|我马上|我立刻|这就|马上|立刻)[^。！？.!?]{0,8}'
    r'(添加|新增|创建|新建|记录|保存|修改|调整|更新|删除|移除|取消|标记'
    r'|安排|设置|处理|搞定|排好|排序|排列)',
  );

  /// 只读查询路径用的判据。见 [_adviceWriteClaim] 的注释。
  static bool containsWriteClaimInAdvice(String text) =>
      _adviceWriteClaim.hasMatch(text);

  /// 非创建路径上一律清洗掉"已添加 / 已删除"这类声称。
  ///
  /// 清洗后的文案按**用户实际要求的那件事**来选：要求改的就说没改，
  /// 要求删的就说没删。都换成同一句"清单没有变化"会让用户不知道到底
  /// 哪一步没做。
  AssistantDecision _sanitize(
    AssistantDecision decision, {
    required String userText,
  }) {
    if (!_falseClaim.hasMatch(decision.text)) {
      return decision;
    }
    return AssistantDecision(
      kind: decision.kind,
      text: _honestTextFor(userText),
      reason: decision.reason,
      note: 'false_claim_blocked',
    );
  }

  /// 这一次**没有执行**任何动作时，该对用户说什么。
  String _honestTextFor(String userText) {
    final String t = _normalize(userText);
    if (_completeIntent.hasMatch(t)) {
      return _cannotCompleteText;
    }
    if (_deleteIntent.hasMatch(t)) {
      return _cannotDeleteText;
    }
    if (_modifyIntent.hasMatch(t)) {
      return _cannotModifyText;
    }
    return _noWriteText;
  }

  /// 用户是不是在"想记点什么"，只是没说记什么。
  ///
  /// 只看形状，不做语义理解：
  ///
  /// - 句子里出现**请求记录**的词（记 / 加 / 提醒 / 待办 / 任务…）；
  /// - 或者整句剥完只剩一个时间（「明天下午三点」）。
  ///
  /// 这两种都不是闲聊，所以即便模型把它当成 chat，也要改口问"要记什么"。
  /// 反过来，「你好」「算了不用了」这类没有请求词、也没有孤立时间的句子，
  /// 仍然按闲聊原样回——不能把所有 chat 都变成追问。
  static bool _looksLikeRecordAttempt(String text) {
    final String t = _normalize(text);
    if (t.isEmpty) {
      return false;
    }
    final bool recordWord =
        RegExp(r'记|添加|加个|加一|加下|提醒|待办|任务|事项|安排|新建|创建')
            .hasMatch(t);
    if (recordWord) {
      return true;
    }
    // 整句只有一个时间：说明用户在想"某个时刻要做点什么"，只是没说做什么。
    return _timePhrase.hasMatch(t) && _taskRemainder(t).isEmpty;
  }

  /// 用户要的是哪种"助手做不到"的改动；不是这类请求就返回 null。
  ///
  /// ## 判据
  ///
  /// - 命中改 / 删 / 勾完成任一类说法；
  /// - 且**不是**在明确要求"再新建一条"（"再加一条明天的会"）；
  /// - 且不是软否定（"算了不用删了"）；
  /// - 且整句不长。「把文档改成 PDF 发我」这种，`改成` 只是事项内容的一部分，
  ///   句子一长就交回正常流程——即便模型这时乱许诺，[_sanitize] 还会兜一层。
  ///
  /// 这条闸门的意义：**动作集合是固定的**（只有 create）。模型给什么 action
  /// 都不能让一个"改"的请求变成一次写入，也不能让回复里出现"已改好"。
  AssistantDecision? _unsupportedMutation(String userText) {
    final String t = _normalize(userText);
    if (t.isEmpty) {
      return null;
    }
    if (_explicitNew.hasMatch(t) || _softCancel.hasMatch(t)) {
      return null;
    }
    final bool modify = _modifyIntent.hasMatch(t);
    final bool remove = _deleteIntent.hasMatch(t);
    final bool complete = _completeIntent.hasMatch(t);
    if (!modify && !remove && !complete) {
      return null;
    }
    if (t.length > 12) {
      return null;
    }
    if (complete) {
      return const AssistantDecision.ask(
        _cannotCompleteText,
        reason: 'unsupported_complete',
      );
    }
    if (remove) {
      return const AssistantDecision.ask(
        _cannotDeleteText,
        reason: 'unsupported_delete',
      );
    }
    return const AssistantDecision.ask(
      _cannotModifyText,
      reason: 'unsupported_modify',
    );
  }

  static bool _looksLikeTitle(String value) {
    final String trimmed = value.trim();
    if (trimmed.length < 2) {
      return false;
    }
    if (_genericTitles.contains(trimmed)) {
      return false;
    }
    // 只剩一层"帮我记一下"的壳，没有事项。
    // 设备实测（独立复核集 I3）：模型把 `task_text` 填成「提醒我」，
    // 它长度够、也在原文里找得到，于是三层校验全放过，落库成一条空待办。
    // 判据不能只看"有没有字"，还要看"这些字是不是都在说'帮我记'"。
    if (_isShellOnly(trimmed)) {
      return false;
    }
    // 纯标点 / 纯符号不算事项。「交表」「开会」这种两个字的是有效任务，
    // 不能按字数一刀切——只排除"一个有效字符都没有"的情况。
    return RegExp(r'[\u4e00-\u9fa5A-Za-z0-9]').hasMatch(trimmed);
  }

  /// 剥掉"帮我添加一个任务"这层外壳，剩下真正的事项。
  ///
  /// 剥完必须**仍然能在原文里找到**才会被采用（见调用点），所以这里
  /// 剥错了也不会造出一条没依据的任务。
  static String _stripRequestPrefix(String value) {
    final String stripped = value.replaceFirst(_requestPrefix, '');
    return stripped.trim();
  }

  static String _composeCreateText(
    String title,
    DateTime? dueAt,
    bool dueHasTime,
    DateTime now,
  ) {
    if (dueAt == null) {
      return '已添加到清单：$title（没有设时间）';
    }
    final String day = AppDateUtils.dayOnlyLabel(dueAt, now);
    final String clock = dueHasTime ? ' ${AppDateUtils.timeLabel(dueAt)}' : '';
    return '已添加到清单：$title（$day$clock）';
  }

  /// 归一化：去掉所有空白，统一全半角标点。
  ///
  /// 必须去空白：分词器会在汉字之间插空格，实测出现过 `明 天`、
  /// `后天上 午九点` 这样的 "evidence"，直接 `contains` 会全部失败。
  static bool _hasTimeEvidence(String corpus, String timeText) {
    final String source = _normalizeTimeDigits(corpus);
    final String needle = _normalizeTimeDigits(timeText);
    if (needle.isEmpty) return false;
    final RegExp numeric = RegExp(r'[0-9十百千万]');
    int at = source.indexOf(needle);
    while (at >= 0) {
      final int end = at + needle.length;
      final bool cutsStart = numeric.hasMatch(needle[0]) && at > 0 &&
          numeric.hasMatch(source[at - 1]);
      final bool cutsEnd = numeric.hasMatch(needle[needle.length - 1]) &&
          end < source.length && numeric.hasMatch(source[end]);
      if (!cutsStart && !cutsEnd) return true;
      at = source.indexOf(needle, at + 1);
    }
    // 模型可能把“今天计划下午三点”整理成“今天下午三点”。仅允许
    // 时间片段间存在少量明确的连接词，不跨标点、否定词或其他时间。
    final parts = _timePhrase.allMatches(timeText).map((m) => m.group(0)!).toList();
    if (parts.length < 2 || parts.join() != timeText.replaceAll(RegExp(r'\s+'), '')) {
      return false;
    }
    final dates = parts.where((part) => RegExp(r'今天|明天|后天|昨天|前天|周|星期|礼拜|月').hasMatch(part));
    if (dates.length > 1) return false;
    final pattern = parts.map((part) => RegExp.escape(_normalizeTimeDigits(part)))
        .join(r'(?:的|计划|安排|在|于|要|将|我|有|准备){0,3}');
    return RegExp(pattern).hasMatch(source);
  }

  /// 对时间证据仅统一单个数字的中阿写法，不做时间换算或近似匹配。
  static String _normalizeTimeDigits(String value) {
    const digits = <String, String>{
      '零': '0', '〇': '0', '一': '1', '二': '2', '两': '2', '三': '3',
      '四': '4', '五': '5', '六': '6', '七': '7', '八': '8', '九': '9',
    };
    return _normalize(value).replaceAllMapped(
      RegExp(r'[零〇一二两三四五六七八九]'), (match) => digits[match[0]]!,
    );
  }

  static String _normalize(String value) {
    return value
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('，', ',')
        .replaceAll('。', '.')
        .replaceAll('、', ',')
        .replaceAll('！', '!')
        .replaceAll('？', '?')
        .replaceAll('：', ':')
        .replaceAll('；', ';')
        .replaceAll('（', '(')
        .replaceAll('）', ')');
  }
}
