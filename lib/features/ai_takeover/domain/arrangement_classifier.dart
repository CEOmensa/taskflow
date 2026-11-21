import '../../../shared/models/arrangement_type.dart';
import '../../inbox/domain/due_parser.dart';

/// 一次类型识别的结果（V2.7 B7）。
///
/// 六个字段对应用户指令第五节「分类器返回什么」，一个不多一个不少：
/// [type]、[confidence]、[title]、[dueAt] / [dueHasTime]、
/// [durationMinutes]、[reason]。另加 [matched] 与 [timeEvidence] 只用于
/// **解释**——界面上要能说清「为什么判成这一类」「凭什么填了这个时间」。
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

  /// 每类分别命中了哪些关键词。多类同时命中时界面要说清冲突在哪。
  final Map<ArrangementType, List<String>> matched;

  /// 是否高置信度。低置信度一律要用户自己决定。
  bool get isHighConfidence =>
      type != null && confidence >= ArrangementClassifier.highConfidence;

  /// 判断不了类型时的说明（给「无法确定」的标签用）。
  bool get hasType => type != null;
}

/// **本地演示分类器**（不是模型推理，也没有联网）。
///
/// ## 它做什么
///
/// 按用户指令第五节的词表，从消息**原文**里数关键词，落成三类之一：
///
/// | 类别 | 关键词（节选） |
/// |---|---|
/// | 考试 | 考试、期中、期末、测验、模拟考、体测、体能测试、答辩、考核 |
/// | 任务 | 作业、提交、上交、完成、报告、截止、老师、学校要求、社团、部门、派发… |
/// | 个人安排 | 约饭、出去玩、聚会、讲座、宣讲、活动、竞赛、比赛、报名、见面… |
///
/// ## 它**不**做什么
///
/// - **不看来源**。应用名、群名、发送人一律不参与判断：用户在「社团部长群」
///   里完全可能收到一条约饭消息，拿群名猜类型是在替用户做决定。
/// - **不静默选择**。一条消息同时命中两类（典型：「社团」+「活动」），
///   判为低置信度、`type` 留空，交给用户自己选——猜错会把一条待办变成
///   不进清单的私事，用户再也找不到它。
/// - **不编造时间**。时间全部来自 [DueParser]（同一套规则、同一套证据），
///   认不出来就留空并说明原因。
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

  /// 一个都没命中：判断不了。
  static const double unknownConfidence = 0.2;

  // ---------------------------------------------------------------------------
  // 词表（用户指令第五节，按顺序即优先级：考试 → 任务 → 个人安排）
  // ---------------------------------------------------------------------------

  static const List<String> examKeywords = <String>[
    '考试',
    '期中',
    '期末',
    '测验',
    '模拟考',
    '体测',
    '体能测试',
    '答辩',
    '考核',
  ];

  static const List<String> taskKeywords = <String>[
    '作业',
    '提交',
    '上交',
    '完成',
    '报告',
    '截止',
    '老师',
    '学校要求',
    '社团',
    '部门',
    '派发',
    '班级',
    '组织要求',
  ];

  static const List<String> personalKeywords = <String>[
    '约饭',
    '出去玩',
    '校园行走',
    '聚会',
    '讲座',
    '宣讲',
    '活动',
    '竞赛',
    '比赛',
    '报名',
    '见面',
  ];

  // ---------------------------------------------------------------------------
  // 识别
  // ---------------------------------------------------------------------------

  /// 识别一条消息。
  ///
  /// [text] 是原文（为准），[summary] 只用来生成名称；
  /// [receivedAt] 是消息接收时间，`明天` `周三` 这类相对说法都相对它推算；
  /// [now] 只用于判断推算结果是否已经过去。
  static ClassificationResult classify({
    required String text,
    required String summary,
    required DateTime receivedAt,
    required DateTime now,
  }) {
    final String body = text.trim().isEmpty ? summary.trim() : text.trim();
    final String title = suggestTitle(summary: summary, text: text);

    final Map<ArrangementType, List<String>> matched =
        <ArrangementType, List<String>>{
      for (final ArrangementType type in ArrangementType.values)
        if (_hits(body, _keywordsOf(type)).isNotEmpty)
          type: _hits(body, _keywordsOf(type)),
    };

    final DueGuess guess = DueParser.parse(
      body,
      receivedAt: receivedAt,
      now: now,
    );

    final ArrangementType? type = matched.length == 1 ? matched.keys.first : null;
    final double confidence;
    final String reason;
    if (matched.isEmpty) {
      confidence = unknownConfidence;
      reason = '原文里没有能判断类型的说法（考试 / 作业 / 约饭这类），'
          '不做猜测，留给你手动选择。';
    } else if (matched.length > 1) {
      confidence = ambiguousConfidence;
      reason = '同时命中 ${matched.entries.map((MapEntry<ArrangementType, List<String>> e) => '「${e.value.join('、')}」（${e.key.label}）').join(' 与 ')}，'
          '无法只归一类，需要你手动选择。';
    } else {
      final List<String> hits = matched.values.first;
      confidence =
          hits.length >= 2 ? multiHitConfidence : singleHitConfidence;
      reason = '原文命中「${hits.join('、')}」，按${type!.label}处理。';
    }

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
      matched: matched,
    );
  }

  static List<String> _keywordsOf(ArrangementType type) {
    switch (type) {
      case ArrangementType.exam:
        return examKeywords;
      case ArrangementType.task:
        return taskKeywords;
      case ArrangementType.personal:
        return personalKeywords;
    }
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
    // 「某某：」前缀，仅当冒号前不超过 8 个字时才当说话人处理，
    // 否则「19:30 到期」这种时间会被误切。
    value = value.replaceFirst(RegExp(r'^[^：:]{1,8}[：:]\s*'), '');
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
