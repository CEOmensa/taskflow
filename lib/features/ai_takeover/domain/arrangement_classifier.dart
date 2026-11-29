import '../../../shared/models/arrangement_type.dart';
import '../../inbox/domain/due_parser.dart';

/// 一次类型识别的结果（V2.7 B7 建立，B9 扩展上下文）。
///
/// 六个字段对应用户指令第五节「分类器返回什么」：
/// [type]、[confidence]、[title]、[dueAt] / [dueHasTime]、
/// [durationMinutes]、[reason]。另加 [matched]、[timeEvidence]、[timeNote]、
/// [contextNote] 只用于**解释**——界面上要能说清「为什么判成这一类」
/// 「凭什么填了这个时间」「来源为什么没有参与决定」。
class ClassificationResult {
  const ClassificationResult({
    required this.type,
    required this.confidence,
    required this.title,
    required this.reason,
    this.dueAt,
    this.dueHasTime = true,
    this.durationMinutes,
    this.timeEvidence,
    this.timeNote,
    this.contextNote,
    this.matched = const <ArrangementType, List<String>>{},
  });

  /// 识别出的类型。**null 表示判断不了**——不猜、不兜底成「任务」。
  final ArrangementType? type;

  /// 置信度 0–1。[ArrangementClassifier.highConfidence] 以上才允许自动转换。
  final double confidence;

  /// 提取出来的名称（去掉了「【教务通知】」「学习委员：」这类前缀）。
  final String title;

  /// 给用户看的判定说明：命中哪些说法、为什么判不了。
  final String reason;

  /// 识别到的时间。null = 原文没有可落到某一天的说法。
  final DateTime? dueAt;

  /// [dueAt] 是否精确到分钟（false = 只知道哪一天）。
  final bool dueHasTime;

  /// 识别到的预计耗时（分钟）。null = 没提到，**不补默认值**。
  final int? durationMinutes;

  /// 时间识别命中的原文片段（「明天下午五点」），用于界面上「识别依据」。
  final String? timeEvidence;

  /// 没识别出时间时的原因（「原文只说了时间、没说哪一天」）。
  final String? timeNote;

  /// 来源上下文说明（群名 / 发送人 + 为什么它不参与决定）。
  ///
  /// 只在调用方真的传了 `sender` / `groupName` 时出现，界面可以照原样显示，
  /// 也可以不显示——它不含任何判定结论。
  final String? contextNote;

  /// 每类分别命中了哪些关键词。多类同时命中时界面要说清冲突在哪。
  final Map<ArrangementType, List<String>> matched;

  /// 是否高置信度。低置信度一律要用户自己决定。
  bool get isHighConfidence =>
      type != null && confidence >= ArrangementClassifier.highConfidence;

  /// 判断不了类型时的说明（给「无法确定」的标签用）。
  bool get hasType => type != null;

  /// 判断不了、必须让人来选。
  bool get needsManualChoice => type == null;
}

/// **本地演示分类器**（不是模型推理，也没有联网）。
///
/// ## 三条优先级（用户指令第三节）
///
/// 1. **考试**：原文明确表示考试 / 测验 / 体测 / 答辩 / 正式考核。
///    学校或老师安排的考试**仍然是考试**，不能因为「来源是学校」就改判任务。
/// 2. **任务**：学校、老师、班级、社团、部门要求用户**完成某项工作**。
///    关键不是出现「截止」「提交」，而是原文里有「谁要求」或「承担了什么」。
/// 3. **个人安排**：用户**主动**选择、计划或参加的活动。
///
/// ## 为什么不能只数关键词
///
/// 旧实现是「数命中个数、命中一类就定、命中两类就判不了」。它错在两处：
///
/// - 「社团活动策划」会同时命中「社团」（任务）和「活动」（个人），
///   于是判不了——可它明明是一件**要交出去的工作**；
/// - 「明天晚上和同学吃饭」一个词都不命中，于是也判不了——可它是
///   最典型的个人安排。
///
/// 现在按**信号强度**判：
///
/// | 强度 | 含义 | 例子 |
/// |---|---|---|
/// | 3（决定性） | 强制/派发，或明确的考试 | 要求、必须、安排我、让我、考试、体测 |
/// | 2（可决定） | 承担工作的动作 + 宾语/角色；主动或休闲表达 | 提交报告、策划；我报名、约饭 |
/// | 1（只解释） | 单独的「截止」「提交」「复习」 | 周五截止、复习 |
/// | 0（名词，不决定） | 活动、比赛、讲座、社团、学校 | 参加活动、周三参加讲座 |
///
/// 只有 ≥2 的信号能定类型；两类都 ≥2 且不互相压过 → **判不了，让人选**。
/// 这正好落实「不得强制归类为任务」：默认类型不是兜底，判不了就是判不了。
///
/// ## 来源字段为什么只解释、不决定
///
/// [classify] 接受 `sender` / `groupName`，但**不拿它定类型**：
/// 「社团部长群」里完全可能收到一条约饭消息。原文档里所有示例
/// （「我报名参加辩论赛」→ 个人安排、「学院要求我参加」→ 任务）的分歧
/// 都来自正文里的「报名 / 要求」，不来自群名。所以来源只写进
/// [ClassificationResult.contextNote]，让用户知道我们看过了、也知道
/// 我们没拿它替他做决定。
///
/// ## 它**不**做什么
///
/// - **不静默选择**：判不了就 `type = null` + 置信度 < 0.8。
/// - **不编造时间**：时间全部来自 [DueParser]（同一套规则、同一套证据），
///   认不出来就留空并说明原因。
/// - **不补默认耗时**：原文没写就留空，日历时间块会用一个明确的默认值，
///   而不是让一个假数字看起来像用户填的。
class ArrangementClassifier {
  const ArrangementClassifier._();

  /// 高置信度门槛。等于或高于它的自动模式才会直接转换。
  static const double highConfidence = 0.8;

  /// 只命中一类、且只命中一个说法：可信但不至于「无需核对」。
  static const double singleHitConfidence = 0.85;

  /// 只命中一类、命中两个及以上说法：这一类几乎确定。
  static const double multiHitConfidence = 0.92;

  /// 同时命中多类：判断不了，交给人选。
  static const double ambiguousConfidence = 0.45;

  /// 一个决定性信号都没有：判断不了。
  static const double unknownConfidence = 0.2;

  // ---------------------------------------------------------------------------
  // 词表（按优先级排列：考试 → 强制 → 工作 → 角色 → 主动 → 休闲 → 自习 → 中性）
  //
  // ⚠️ 改词表前先读上面「为什么不能只数关键词」：加一个词等于改一条判定规则，
  //    加完之后必须跑 test/ai_takeover_classifier_test.dart 与
  //    test/quick_add_type_recognition_test.dart 两个文件。
  // ---------------------------------------------------------------------------

  /// 考试（强度 3）：到场参加的正式考核。
  static const List<String> examKeywords = <String>[
    '考试',
    '测验',
    '小测',
    '模拟考',
    '统考',
    '机考',
    '笔试',
    '体测',
    '体能测试',
    '补测',
    '答辩',
    '考核',
    '期中',
    '期末',
  ];

  /// 强制 / 派发（强度 3）：原文里有「谁要求你做」。
  static const List<String> forcedKeywords = <String>[
    '要求',
    '必须',
    '务必',
    '需要提交',
    '需要完成',
    '请完成',
    '请提交',
    '请于',
    '统一收集',
    '统一提交',
    '统一收',
    '派发',
    '布置',
    '安排你',
    '安排我',
    '帮我',
    '让我',
    '叫你',
    '负责',
    '分工',
    '选派',
    '代表班级',
    '代表学院',
    '截止前交',
  ];

  /// 承担工作的动作（强度 2，需宾语或角色配合）。
  static const List<String> workActionKeywords = <String>[
    '提交',
    '上交',
    // 单独一个「交」也要算：`高数作业明天上课前交` 是种子消息里最典型的
    // 一条任务，没有它这条会被判成「认不出来」。它必须和宾语/角色同时
    // 出现才算强度 2，所以不会把「我交了个朋友」判成任务。
    '交',
    '交到',
    '补交',
    '发我',
    '发给',
    '撰写',
    '写一份',
    '填写',
    '填表',
    '制作',
    '整理',
    '统计',
    '收集',
    '汇总',
    '排版',
    '校对',
    '策划',
    '完成',
  ];

  /// 工作对象（把动作「落成一件具体的东西」）。
  ///
  /// 单独出现不决定类型（「材料」两个字可能是「材料课」），
  /// 只有和 [workActionKeywords] 一起才算强度 2。
  static const List<String> workObjectKeywords = <String>[
    '作业',
    '习题',
    '报告',
    '论文',
    '材料',
    '名单',
    '文案',
    '表格',
    '策划',
    '海报',
    '方案',
    '总结',
    '心得',
    '反馈',
  ];

  /// 角色（强度 0，只用来解释「这是谁的事」，不单独决定类型）。
  ///
  /// 为什么「学校」不能算强制：`我自己报名参加学校讲座` 里的「学校」
  /// 只是活动归属，用户是自己报名的——这正是个人安排。
  static const List<String> authorityKeywords = <String>[
    '老师',
    '教师',
    '辅导员',
    '班主任',
    '班长',
    '学委',
    '学习委员',
    '体育委员',
    '部长',
    '社长',
    '负责人',
    '教务处',
    '学院',
    '学校',
    '班级',
    '社团',
    '部门',
  ];

  /// 主动 / 自愿（强度 2）：用户自己决定要做这件事。
  static const List<String> selfKeywords = <String>[
    '我想',
    '我要',
    '我打算',
    '我准备',
    '我自己',
    '自己去',
    '我报名',
    '报名参加',
    '报名了',
    '报名',
    '自愿',
    '有兴趣',
    '感兴趣',
    '兴趣',
    '想去',
    '想参加',
    '打算去',
    '准备去',
    '自己安排',
    '主动参加',
    '约了',
  ];

  /// 休闲 / 陪伴（强度 2）：明显不是工作的事。
  static const List<String> leisureKeywords = <String>[
    '吃饭',
    '约饭',
    '聚餐',
    '聚会',
    '出去玩',
    '逛街',
    '看电影',
    '打球',
    '踢球',
    '跑步',
    '健身',
    '游泳',
    '旅游',
    '回家',
    '和同学',
    '和朋友',
    '和室友',
    '一起去',
    '去听',
  ];

  /// 自主学习（强度 1）：自己的学习安排，不是被派的工作。
  ///
  /// **不收「图书馆」**：它太常出现在纯通知里（「您预约的研讨间 19:30 到期」），
  /// 那是地点，不是「我要去学习」。真要表达学习，句子里本来就会有
  /// 「学习 / 复习 / 自习」。
  static const List<String> studyKeywords = <String>[
    '复习',
    '预习',
    '自习',
    '学习',
    '刷题',
    '背单词',
    '看书',
  ];

  /// 中性活动名词（强度 0）。
  ///
  /// 「参加活动」「周三参加讲座」都靠这一组：有活动、但**看不出是不是强制**，
  /// 所以判不了，必须问用户。
  static const List<String> neutralKeywords = <String>[
    '讲座',
    '宣讲会',
    '宣讲',
    '活动',
    '比赛',
    '竞赛',
    '辩论赛',
    '演出',
    '展览',
    '班会',
  ];

  /// 截止类（强度 1）：只是任务线索，不单独决定类型。
  static const List<String> deadlineKeywords = <String>['截止', 'ddl', 'DDL'];

  /// 任务侧的全部词（用于界面解释「命中了什么」，不参与强度计算）。
  static const List<String> taskKeywords = <String>[
    ...forcedKeywords,
    ...workActionKeywords,
    ...workObjectKeywords,
    ...authorityKeywords,
    ...deadlineKeywords,
  ];

  /// 个人安排侧的全部词（同上）。
  static const List<String> personalKeywords = <String>[
    ...selfKeywords,
    ...leisureKeywords,
    ...studyKeywords,
    ...neutralKeywords,
  ];

  /// 「为了考试而复习」的模式：「为 / 为了 / 因为」+ 八格以内 + 考试类词。
  ///
  /// 为什么需要它：`为明天考试复习` 里确实出现了「考试」，但用户做的是
  /// **复习**这件事——判成考试会让清单里多出一场根本不存在的考试。
  static final RegExp _purposePattern = RegExp(
    r'(为|为了|因为|准备)[^，。；！？\n]{0,8}(考试|考核|测验|体测|期末|期中)',
  );

  // ---------------------------------------------------------------------------
  // 识别
  // ---------------------------------------------------------------------------

  /// 识别一段文字属于哪类安排。
  ///
  /// [text] 是原文（为准），[summary] 只用来生成名称；
  /// [receivedAt] 是消息接收时间，`明天` `周三` 这类相对说法都相对它推算；
  /// [now] 只用于判断推算结果是否已经过去；
  /// [sender] / [groupName] 只用于生成 [ClassificationResult.contextNote]。
  static ClassificationResult classify({
    required String text,
    required String summary,
    required DateTime receivedAt,
    required DateTime now,
    String? sender,
    String? groupName,
  }) {
    final String body = text.trim().isEmpty ? summary.trim() : text.trim();
    final String title = suggestTitle(summary: summary, text: text);

    final List<String> examHits = _hits(body, examKeywords);
    final List<String> forcedHits = _hits(body, forcedKeywords);
    final List<String> actionHits = _hits(body, workActionKeywords);
    final List<String> objectHits = _hits(body, workObjectKeywords);
    final List<String> authorityHits = _hits(body, authorityKeywords);
    final List<String> selfHits = _hits(body, selfKeywords);
    final List<String> leisureHits = _hits(body, leisureKeywords);
    final List<String> studyHits = _hits(body, studyKeywords);
    final List<String> neutralHits = _hits(body, neutralKeywords);
    final List<String> deadlineHits = _hits(body, deadlineKeywords);

    final List<String> taskHits = _merge(<List<String>>[
      forcedHits,
      actionHits,
      objectHits,
      authorityHits,
      deadlineHits,
    ]);
    final List<String> personalHits = _merge(<List<String>>[
      selfHits,
      leisureHits,
      studyHits,
      neutralHits,
    ]);

    final Map<ArrangementType, List<String>> matched =
        <ArrangementType, List<String>>{
      if (examHits.isNotEmpty) ArrangementType.exam: examHits,
      if (taskHits.isNotEmpty) ArrangementType.task: taskHits,
      if (personalHits.isNotEmpty) ArrangementType.personal: personalHits,
    };

    // ---- 强度 ----
    //
    // 「工作动作」必须落到具体东西上（作业 / 报告 / 材料）或者有个「谁」，
    // 才算强度 2。单独一个「提交」不足以说明这是被派的任务——
    // 「我提交了报名表」是个人安排。
    final bool hasForced = forcedHits.isNotEmpty;
    final bool hasWorkContext = objectHits.isNotEmpty || authorityHits.isNotEmpty;
    final int taskLevel;
    if (hasForced) {
      taskLevel = 3;
    } else if (actionHits.isNotEmpty && hasWorkContext) {
      taskLevel = 2;
    } else if (actionHits.isNotEmpty || deadlineHits.isNotEmpty) {
      taskLevel = 1;
    } else {
      taskLevel = 0;
    }

    final int personalLevel;
    if (selfHits.isNotEmpty || leisureHits.isNotEmpty) {
      personalLevel = 2;
    } else if (studyHits.isNotEmpty) {
      // 「复习 / 学习」的强度取决于上下文：
      // - `我今晚复习高数`：没有任何工作线索，这就是自己安排的一件事 → 2；
      // - `把实验预习报告交到 3 号楼`：句子里有「报告」这种工作对象，
      //   「预习」只是报告的定语，不能把整件事拉成个人安排 → 1。
      personalLevel =
          objectHits.isEmpty && !hasForced ? 2 : 1;
    } else {
      personalLevel = 0;
    }

    // 「为考试复习」不是考试：「复习」在，且没人要求，且原文写的是
    // 「为了某场考试」——那件事是复习，不是去考。
    final bool selfDirectedStudy = studyHits.isNotEmpty && !hasForced;
    final bool examIsPurpose =
        selfDirectedStudy && _purposePattern.hasMatch(body);
    final int examLevel = examHits.isEmpty || examIsPurpose ? 0 : 3;

    // ---- 判定 ----
    //
    // 考试优先：老师 / 学校安排的考试仍然是考试（同强度时考试胜）。
    ArrangementType? type;
    if (examLevel >= 3 && examLevel >= taskLevel && examLevel >= personalLevel) {
      type = ArrangementType.exam;
    } else if (taskLevel >= 2 && taskLevel > personalLevel) {
      type = ArrangementType.task;
    } else if (personalLevel >= 2 && personalLevel > taskLevel) {
      type = ArrangementType.personal;
    }

    final double confidence;
    final String reason;
    if (type == null) {
      if (taskLevel >= 2 && personalLevel >= 2) {
        confidence = ambiguousConfidence;
        reason = '同时命中「${_sample(taskHits)}」（任务）与'
            '「${_sample(personalHits)}」（个人安排），无法只归一类，需要你手动选择。';
      } else {
        confidence = unknownConfidence;
        reason = examIsPurpose
            ? '原文是在为一场考试做准备，不是去参加考试；其余信息也不足以判断'
                '这是被要求的还是你自愿的，不做猜测，留给你手动选择。'
            : '原文里没有能判断类型的说法（考试 / 作业 / 约饭这类），'
                '不做猜测，留给你手动选择。';
      }
    } else {
      final List<String> hits = matched[type]!;
      confidence = hits.length >= 2 ? multiHitConfidence : singleHitConfidence;
      reason = _reasonFor(
        type,
        hits: hits,
        forced: hasForced,
      );
    }

    // 时间那一路与 B7 完全一致：仍由 [DueParser] 负责，这里不重算。
    final DueGuess guess = DueParser.parse(
      body,
      receivedAt: receivedAt,
      now: now,
    );

    return ClassificationResult(
      type: type,
      confidence: confidence,
      title: title,
      reason: reason,
      dueAt: guess.dueAt,
      dueHasTime: guess.hasTime,
      durationMinutes: parseDuration(body),
      timeEvidence: guess.evidence,
      timeNote: guess.note,
      contextNote: _contextNote(sender: sender, groupName: groupName),
      matched: matched,
    );
  }

  static String _reasonFor(
    ArrangementType type, {
    required List<String> hits,
    required bool forced,
  }) {
    final String quoted = '「${_sample(hits)}」';
    switch (type) {
      case ArrangementType.exam:
        return '原文命中$quoted，属于要到场参加的正式考核，按考试处理。';
      case ArrangementType.task:
        return forced
            ? '原文命中$quoted——有明确的「谁要求你做」，是在完成一项工作，按任务处理。'
            : '原文命中$quoted——是在承担一件要交出去的工作，按任务处理。';
      case ArrangementType.personal:
        return '原文命中$quoted——是你自己主动安排的，按个人安排处理。';
    }
  }

  /// 来源说明。**不参与判定**，只告诉用户我们看过来源、但没拿它替他决定。
  static String? _contextNote({String? sender, String? groupName}) {
    final String? group = _clean(groupName);
    final String? from = _clean(sender);
    if (group == null && from == null) {
      return null;
    }
    final List<String> parts = <String>[
      if (group != null) '群「$group」',
      if (from != null) '发送人「$from」',
    ];
    return '来源：${parts.join(' · ')}。来源只作参考——'
        '社团群里也可能收到约饭消息，类型只按原文判断。';
  }

  static String? _clean(String? raw) {
    final String value = (raw ?? '').trim();
    return value.isEmpty ? null : value;
  }

  /// 把命中列表压成一句「A、B」——最多三个，避免理由长到读不完。
  static String _sample(List<String> hits) {
    if (hits.length <= 3) {
      return hits.join('、');
    }
    return '${hits.take(3).join('、')} 等';
  }

  static List<String> _merge(List<List<String>> groups) {
    final List<String> merged = <String>[];
    for (final List<String> group in groups) {
      for (final String item in group) {
        if (!merged.contains(item)) {
          merged.add(item);
        }
      }
    }
    return merged;
  }

  static List<String> _hits(String text, List<String> keywords) {
    return <String>[
      for (final String keyword in keywords)
        if (text.contains(keyword)) keyword,
    ];
  }

  // ---------------------------------------------------------------------------
  // 名称
  // ---------------------------------------------------------------------------

  /// 预填名称：去掉「【教务通知】」「学习委员：」这类来源前缀。
  ///
  /// 纯字符串规则，可预测、可测试，也不会凭空生成内容。消息摘要为空时
  /// 退回原文首个非空行。
  static String suggestTitle({required String summary, required String text}) {
    String value = summary.trim();
    if (value.isEmpty) {
      for (final String line in text.split('\n')) {
        if (line.trim().isNotEmpty) {
          value = line.trim();
          break;
        }
      }
    }
    value = value.replaceFirst(RegExp(r'^【[^】]{0,12}】\s*'), '');
    // 「某某：」前缀，仅当冒号前不超过 8 个字、且不含数字时才当说话人处理，
    // 否则「19:30 到期」这种时间会被误切。
    //
    // 数字那一条是 2026-11-29 补的：`明天上午 8:00 在 A101 集合` 的冒号前
    // 只有「明天上午 8」六个字，旧规则照切不误，名称就变成了
    // 「00 在 A101 集合」——标题生成那边（notification_title.dart）同一处
    // 早已加了数字约束，这里对齐。
    value = value.replaceFirst(RegExp(r'^[^：:\d]{1,8}[：:]\s*'), '');
    value = value.trim();
    if (value.isEmpty) {
      return summary.trim();
    }
    return value;
  }

  // ---------------------------------------------------------------------------
  // 预计耗时
  // ---------------------------------------------------------------------------

  static final RegExp _hourUnit = RegExp(
    r'(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*个?\s*(半)?\s*(?:小时|钟头)',
  );

  static final RegExp _halfHour = RegExp(r'半小时');

  static final RegExp _minuteUnit = RegExp(
    r'(\d{1,3}|[一二两三四五六七八九十]{1,3})\s*分钟',
  );

  /// 从原文里读「两小时」「90 分钟」「一个半小时」这类说法。
  ///
  /// 读不出来返回 null——**不补 60 分钟**：一个凭空的数字会直接决定日历上
  /// 时间块的长度，用户会以为那是自己填的。
  static int? parseDuration(String text) {
    final RegExpMatch? hours = _hourUnit.firstMatch(text);
    if (hours != null) {
      final int? value = _toInt(hours.group(1)!);
      if (value != null) {
        final int minutes = value * 60 + (hours.group(2) == '半' ? 30 : 0);
        return _clampDuration(minutes);
      }
    }
    if (_halfHour.hasMatch(text)) {
      return 30;
    }
    final RegExpMatch? minutesMatch = _minuteUnit.firstMatch(text);
    if (minutesMatch != null) {
      final int? value = _toInt(minutesMatch.group(1)!);
      if (value != null) {
        return _clampDuration(value);
      }
    }
    return null;
  }

  static int? _clampDuration(int minutes) {
    if (minutes <= 0 || minutes > 12 * 60) {
      return null;
    }
    return minutes;
  }

  static const Map<String, int> _digits = <String, int>{
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };

  static int? _toInt(String raw) {
    final String value = raw.trim();
    if (value.isEmpty) {
      return null;
    }
    final int? direct = int.tryParse(value);
    if (direct != null) {
      return direct;
    }
    if (value == '十') {
      return 10;
    }
    final int ten = value.indexOf('十');
    if (ten >= 0) {
      final String left = value.substring(0, ten);
      final String right = value.substring(ten + 1);
      final int tens = left.isEmpty ? 1 : (_digits[left] ?? -1);
      final int ones = right.isEmpty ? 0 : (_digits[right] ?? -1);
      if (tens < 0 || ones < 0) {
        return null;
      }
      return tens * 10 + ones;
    }
    return _digits[value];
  }
}
