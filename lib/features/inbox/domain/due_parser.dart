import '../../../core/utils/date_utils.dart';

/// 截止时间识别的可信程度。
enum DueGuessStatus {
  /// 原文里没有任何能落到某一天的说法。
  none,

  /// 有相关字眼，但冲突 / 只给了时间 / 已经过去，无法可靠判断。
  unclear,

  /// 只认出了日期，原文没有写具体几点。
  dateOnly,

  /// 日期和时间都认出来了。
  dateTime,
}

/// 一次截止时间识别的结果。
///
/// 设计上刻意区分「日期」和「时间」：[date] 永远只到日，[hour] / [minute]
/// 为 null 就表示原文没给时间。这样界面上可以如实显示「11 月 18 日」而不是
/// 偷偷补一个 `00:00` 或 `23:59` 出来。
class DueGuess {
  const DueGuess({
    required this.status,
    this.date,
    this.hour,
    this.minute,
    this.evidence,
    this.note,
  });

  final DueGuessStatus status;

  /// 识别出的日期（时分秒为 0）。
  final DateTime? date;

  /// 识别出的时间；null 表示原文没写或者写了但无法判定上午/下午。
  final int? hour;
  final int? minute;

  /// 命中的原文片段，用于在界面上告诉用户「为什么填了这个」。
  final String? evidence;

  /// 补充说明：为什么留空、哪一处说法不明确。不做识别的理由必须讲清楚。
  final String? note;

  /// 是否给出了可以直接填进表单的值。
  bool get recognized =>
      status == DueGuessStatus.dateOnly || status == DueGuessStatus.dateTime;

  /// 是否精确到分钟。
  bool get hasTime => status == DueGuessStatus.dateTime && hour != null;

  /// 用于写进任务数据的截止时间。
  ///
  /// 只有日期时返回当天 00:00，调用方必须同时看 [hasTime]：
  /// 这类任务的逾期判断按「日期」粒度走，不会在当天零点就被判成逾期。
  DateTime? get dueAt {
    final DateTime? day = date;
    if (day == null || !recognized) {
      return null;
    }
    if (!hasTime) {
      return DateTime(day.year, day.month, day.day);
    }
    return DateTime(day.year, day.month, day.day, hour!, minute ?? 0);
  }
}

/// 本地规则的截止时间识别器（**不是 AI，也没有联网**）。
///
/// 只覆盖中文消息里最常见的几类写法：
/// - 日期：`11月18日`、`2026年11月18日`、`本月 18 号`、`月底`、
///   `今天/明天/后天/大后天`、`周三`、`下周二`、`本周日`；
/// - 时间：`17:30`、`下午五点`、`晚上八点半`、`中午 12 点`、`早上 9 点 15 分`、
///   `今晚 8 点`（借「今晚」的晚上含义）。
///
/// 三条硬规则，全部围绕「宁可留空，不可编造」：
/// 1. **只认能落到具体某一天的说法**。「下周」「过几天」「尽快」一律不填。
/// 2. **冲突就留空**。同一句里出现两个不同日期（例如「11 月 18 日……
///    调整至周六上午」），判为无法确定，整条留空。
/// 3. **过去的、只剩半句的也留空**。推算结果早于当前时间，或原文只给了
///    「周三」却没说什么时刻、只有时间没有日期，都不猜，交给用户手动选择。
class DueParser {
  const DueParser._();

  /// 从 [text] 中识别截止时间。
  ///
  /// [receivedAt] 是消息的接收时间：`明天` `周三` 这类相对说法都相对它推算，
  /// 因为用户真正关心的语义是「收到这条消息时说的明天」。
  /// [now] 只用于判断推算结果是否已经过去。
  static DueGuess parse(
    String text, {
    required DateTime receivedAt,
    required DateTime now,
  }) {
    final String src = _normalize(text);
    if (src.trim().isEmpty) {
      return const DueGuess(
        status: DueGuessStatus.none,
        note: '原文是空的，没有可识别的时间。',
      );
    }

    final DateTime receivedDate = AppDateUtils.dateOnly(receivedAt);
    final List<_DateHit> dates = _dedupeDates(_findDates(src, receivedDate));
    final List<_TimeHit> rawTimes = _findTimes(src);
    final List<_ResolvedTime> times = <_ResolvedTime>[];
    bool ambiguousTime = false;
    for (final _TimeHit hit in rawTimes) {
      final _ResolvedTime? resolved = _resolveTime(hit, _periodHintFor(hit, dates));
      if (resolved == null) {
        ambiguousTime = true;
      } else if (!times.any((_ResolvedTime t) => t.sameClock(resolved))) {
        times.add(resolved);
      }
    }

    // 两个不同的日期 → 无法确定以哪个为准。这是演示数据里最常见的情况
    // （通知类消息同时提到原时间和调整后的时间），必须留空。
    if (dates.length > 1) {
      return DueGuess(
        status: DueGuessStatus.unclear,
        evidence: _evidence(src, dates.first.start,
            dates.map((_DateHit d) => d.end).reduce((int a, int b) => a > b ? a : b)),
        note: '原文提到了多个不同的日期（'
            '${dates.map((_DateHit d) => AppDateUtils.dayOnlyLabel(d.date, now)).join('、')}'
            '），无法确定以哪个为准，未自动填写。',
      );
    }

    // 只有时间、没有日期：按消息接收当天推算，但推算结果已经过去就不填。
    if (dates.isEmpty) {
      if (times.length > 1) {
        return DueGuess(
          status: DueGuessStatus.unclear,
          evidence: _evidence(src, times.first.start, times.last.end),
          note: '原文提到了多个不同的时间，无法确定以哪个为准，未自动填写。',
        );
      }
      if (times.isEmpty) {
        if (!ambiguousTime) {
          return const DueGuess(status: DueGuessStatus.none);
        }
        return const DueGuess(
          status: DueGuessStatus.unclear,
          note: '原文提到了时间，但无法可靠换算成具体时刻，未自动填写。',
        );
      }
      final _ResolvedTime only = times.single;
      final DateTime candidate = DateTime(
        receivedDate.year,
        receivedDate.month,
        receivedDate.day,
        only.hour,
        only.minute,
      );
      if (!only.explicit) {
        return DueGuess(
          status: DueGuessStatus.unclear,
          evidence: _evidence(src, only.start, only.end),
          note: '原文只说了时间、没说哪一天，未自动填写。',
        );
      }
      if (candidate.isBefore(now)) {
        return DueGuess(
          status: DueGuessStatus.unclear,
          evidence: _evidence(src, only.start, only.end),
          note: '原文只有时间，按消息接收当天推算已经过去，未自动填写。',
        );
      }
      return DueGuess(
        status: DueGuessStatus.dateTime,
        date: receivedDate,
        hour: only.hour,
        minute: only.minute,
        evidence: _evidence(src, only.start, only.end),
        note: '原文只给了时间，日期按消息接收当天推算，请核对。',
      );
    }

    final _DateHit dateHit = dates.single;
    final DateTime date = dateHit.date;

    // 日期明确，但没有可用时间：只填日期，绝不补 23:59 / 00:00。
    if (times.isEmpty) {
      if (AppDateUtils.dateOnly(date).isBefore(AppDateUtils.dateOnly(now))) {
        return DueGuess(
          status: DueGuessStatus.unclear,
          evidence: _evidence(src, dateHit.start, dateHit.end),
          note: '原文中的日期已经过去，未自动填写。',
        );
      }
      return DueGuess(
        status: DueGuessStatus.dateOnly,
        date: date,
        evidence: _evidence(src, dateHit.start, dateHit.end),
        note: ambiguousTime
            ? '原文还提到了时间，但无法可靠换算成具体时刻，时间留空待确认。'
            : null,
      );
    }

    // 日期 + 时间都有，但原文提了多个时刻 → 时间留空，日期照填。
    if (times.length > 1) {
      return DueGuess(
        status: DueGuessStatus.dateOnly,
        date: date,
        evidence: _evidence(src, dateHit.start, dateHit.end),
        note: '原文提到了多个不同的时间，无法确定以哪个为准，时间留空待确认。',
      );
    }

    final _ResolvedTime time = times.single;
    final DateTime due = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (due.isBefore(now)) {
      return DueGuess(
        status: DueGuessStatus.unclear,
        evidence: _evidence(src, dateHit.start, time.end),
        note: '原文中的时间已经过去，未自动填写。',
      );
    }
    return DueGuess(
      status: DueGuessStatus.dateTime,
      date: date,
      hour: time.hour,
      minute: time.minute,
      evidence: _evidence(
        src,
        dateHit.start < time.start ? dateHit.start : time.start,
        dateHit.end > time.end ? dateHit.end : time.end,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 预处理
  // ---------------------------------------------------------------------------

  /// 全角数字、全角冒号转半角，其余原样保留（证据片段要能对上原文）。
  static String _normalize(String input) {
    final StringBuffer buffer = StringBuffer();
    for (final int unit in input.codeUnits) {
      if (unit >= 0xFF10 && unit <= 0xFF19) {
        buffer.writeCharCode(unit - 0xFF10 + 0x30);
      } else if (unit == 0xFF1A) {
        buffer.writeCharCode(0x3A);
      } else {
        buffer.writeCharCode(unit);
      }
    }
    return buffer.toString();
  }

  static const Map<String, int> _cnDigits = <String, int>{
    '零': 0,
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

  /// 阿拉伯数字或中文数字转整数（支持 5 / 五 / 十二 / 二十 / 二十三）。
  static int? _toInt(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) {
      return null;
    }
    final int? direct = int.tryParse(text);
    if (direct != null) {
      return direct;
    }
    if (text == '十') {
      return 10;
    }
    final int tenIndex = text.indexOf('十');
    if (tenIndex >= 0) {
      final String left = text.substring(0, tenIndex);
      final String right = text.substring(tenIndex + 1);
      final int tens = left.isEmpty ? 1 : (_cnDigits[left] ?? -1);
      final int ones = right.isEmpty ? 0 : (_cnDigits[right] ?? -1);
      if (tens < 0 || ones < 0) {
        return null;
      }
      return tens * 10 + ones;
    }
    return _cnDigits[text];
  }

  // ---------------------------------------------------------------------------
  // 日期
  // ---------------------------------------------------------------------------

  static final RegExp _monthDay = RegExp(
    r'(?:(\d{4})\s*年\s*)?(\d{1,2}|[一二三四五六七八九十]{1,3})\s*月\s*'
    r'(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[日号]',
  );

  static final RegExp _monthRelativeDay = RegExp(
    r'(本月|这个月|下个月|下月)\s*(\d{1,2}|[一二三四五六七八九十]{1,3})\s*[日号]',
  );

  static final RegExp _monthEnd = RegExp(r'(本|下|这个|下个)?\s*月(?:底|末)');

  static final RegExp _weekday = RegExp(
    r'(下下|下|本|这)?\s*(?:周|星期|礼拜)\s*([一二三四五六日天])',
  );

  static const Map<String, int> _relativeDays = <String, int>{
    '大后天': 3,
    '后天': 2,
    '明天': 1,
    '明日': 1,
    '明晚': 1,
    '明早': 1,
    '今天': 0,
    '今日': 0,
    '今晚': 0,
    '今早': 0,
  };

  static final RegExp _relativeDay = RegExp(
    r'大后天|明晚|明早|明天|明日|后天|今晚|今早|今天|今日',
  );

  static List<_DateHit> _findDates(String src, DateTime receivedDate) {
    final List<_DateHit> hits = <_DateHit>[];

    for (final RegExpMatch match in _monthDay.allMatches(src)) {
      final int? year =
          match.group(1) == null ? receivedDate.year : _toInt(match.group(1)!);
      final int? month = _toInt(match.group(2)!);
      final int? day = _toInt(match.group(3)!);
      if (year == null || month == null || day == null) {
        continue;
      }
      final DateTime? value = _safeDate(year, month, day);
      if (value != null) {
        hits.add(_DateHit(match.start, match.end, value));
      }
    }

    for (final RegExpMatch match in _monthRelativeDay.allMatches(src)) {
      final int? day = _toInt(match.group(2)!);
      if (day == null) {
        continue;
      }
      final bool next = match.group(1)!.startsWith('下');
      final int month = receivedDate.month + (next ? 1 : 0);
      final DateTime? value =
          _safeDate(receivedDate.year, month > 12 ? month - 12 : month, day);
      if (value != null) {
        final DateTime normalized =
            month > 12 ? DateTime(value.year + 1, value.month, value.day) : value;
        hits.add(_DateHit(match.start, match.end, normalized));
      }
    }

    for (final RegExpMatch match in _monthEnd.allMatches(src)) {
      final bool next = match.group(1) == '下' || match.group(1) == '下个';
      final DateTime value =
          DateTime(receivedDate.year, receivedDate.month + (next ? 2 : 1), 0);
      hits.add(_DateHit(match.start, match.end, value));
    }

    for (final RegExpMatch match in _relativeDay.allMatches(src)) {
      final String word = match.group(0)!;
      final int? offset = _relativeDays[word];
      if (offset == null) {
        continue;
      }
      hits.add(_DateHit(
        match.start,
        match.end,
        receivedDate.add(Duration(days: offset)),
        periodHint: word == '今晚' || word == '明晚'
            ? _DayPeriod.evening
            : (word == '今早' || word == '明早' ? _DayPeriod.morning : null),
      ));
    }

    for (final RegExpMatch match in _weekday.allMatches(src)) {
      final String? prefix = match.group(1);
      final String word = match.group(2)!;
      final int target = '日天'.contains(word)
          ? DateTime.sunday
          : '一二三四五六'.indexOf(word) + 1;
      final DateTime monday =
          receivedDate.subtract(Duration(days: receivedDate.weekday - 1));
      final int weekOffset = prefix == '下下' ? 2 : (prefix == '下' ? 1 : 0);
      DateTime value = monday.add(
        Duration(days: weekOffset * 7 + target - 1),
      );
      // 没写「本周/下周」时取最近的那个未来日期；写了「本周」但那天已过就
      // 保持原样，交给「已过去」判断，绝不悄悄往后挪一周。
      if (prefix == null) {
        while (value.isBefore(receivedDate)) {
          value = value.add(const Duration(days: 7));
        }
      }
      hits.add(_DateHit(match.start, match.end, value));
    }

    return hits;
  }

  static DateTime? _safeDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    final DateTime value = DateTime(year, month, day);
    if (value.month != month || value.day != day) {
      return null; // 2 月 30 日这类不存在的日期直接丢弃
    }
    return value;
  }

  /// 同一个日期被多种写法命中（「11 月 18 日（周三）」）时只留第一条。
  static List<_DateHit> _dedupeDates(List<_DateHit> hits) {
    hits.sort((_DateHit a, _DateHit b) => a.start.compareTo(b.start));
    final List<_DateHit> result = <_DateHit>[];
    for (final _DateHit hit in hits) {
      if (result.any((_DateHit kept) => kept.date == hit.date)) {
        continue;
      }
      result.add(hit);
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // 时间
  // ---------------------------------------------------------------------------

  static final RegExp _colonTime = RegExp(r'(\d{1,2})\s*:\s*(\d{2})(?!\d)');

  static final RegExp _pointTime = RegExp(
    r'(凌晨|早上|早晨|清晨|上午|中午|下午|傍晚|晚上|夜间|夜里)?\s*'
    r'(\d{1,2}|[一二两三四五六七八九十]{1,3})\s*[点时]\s*'
    r'(半|一刻|三刻|(\d{1,2}|[一二三四五六七八九十]{1,3})\s*分)?',
  );

  static List<_TimeHit> _findTimes(String src) {
    final List<_TimeHit> hits = <_TimeHit>[];

    for (final RegExpMatch match in _colonTime.allMatches(src)) {
      final int? hour = _toInt(match.group(1)!);
      final int? minute = _toInt(match.group(2)!);
      if (hour == null || minute == null || hour > 23 || minute > 59) {
        continue;
      }
      hits.add(_TimeHit(
        match.start,
        match.end,
        hour: hour,
        minute: minute,
        colon: true,
      ));
    }

    for (final RegExpMatch match in _pointTime.allMatches(src)) {
      // 已经按 `17:30` 认过的位置不要重复解析。
      if (hits.any((_TimeHit h) =>
          h.colon && match.start >= h.start && match.start < h.end)) {
        continue;
      }
      final int? raw = _toInt(match.group(2)!);
      if (raw == null) {
        continue;
      }
      final String? suffix = match.group(3);
      int minute = 0;
      if (suffix != null) {
        if (suffix == '半') {
          minute = 30;
        } else if (suffix == '一刻') {
          minute = 15;
        } else if (suffix == '三刻') {
          minute = 45;
        } else {
          final int? parsed = _toInt(match.group(4) ?? '');
          if (parsed == null || parsed > 59) {
            continue;
          }
          minute = parsed;
        }
      }
      hits.add(_TimeHit(
        match.start,
        match.end,
        hour: raw,
        minute: minute,
        period: _periodOf(match.group(1)),
      ));
    }

    hits.sort((_TimeHit a, _TimeHit b) => a.start.compareTo(b.start));
    return hits;
  }

  static _DayPeriod? _periodOf(String? word) {
    switch (word) {
      case '凌晨':
        return _DayPeriod.dawn;
      case '早上':
      case '早晨':
      case '清晨':
        return _DayPeriod.morning;
      case '上午':
        return _DayPeriod.forenoon;
      case '中午':
        return _DayPeriod.noon;
      case '下午':
      case '傍晚':
        return _DayPeriod.afternoon;
      case '晚上':
      case '夜间':
      case '夜里':
        return _DayPeriod.evening;
      default:
        return null;
    }
  }

  /// 时间本身没写时段时，看前面紧邻的日期词有没有暗含时段（今晚 / 明早）。
  static _DayPeriod? _periodHintFor(_TimeHit hit, List<_DateHit> dates) {
    if (hit.colon || hit.period != null) {
      return null;
    }
    _DayPeriod? hint;
    for (final _DateHit date in dates) {
      if (date.periodHint == null) {
        continue;
      }
      if (date.end <= hit.start && hit.start - date.end <= 8) {
        hint = date.periodHint;
      }
    }
    return hint;
  }

  static _ResolvedTime? _resolveTime(_TimeHit hit, _DayPeriod? hint) {
    if (hit.colon) {
      return _ResolvedTime(
        hour: hit.hour!,
        minute: hit.minute,
        start: hit.start,
        end: hit.end,
        explicit: true,
      );
    }
    final int raw = hit.hour!;
    final _DayPeriod? period = hit.period ?? hint;
    int? hour;
    if (period == null) {
      // 没有时段词：「17 点」可以是 17:00，但「5 点」无法判断上午还是下午。
      if (raw >= 13 && raw <= 23) {
        hour = raw;
      }
    } else {
      switch (period) {
        case _DayPeriod.dawn:
          hour = raw == 12 ? 0 : raw;
        case _DayPeriod.morning:
        case _DayPeriod.forenoon:
          hour = raw == 12 ? 12 : raw;
        case _DayPeriod.noon:
          hour = raw == 12 ? 12 : (raw <= 5 ? raw + 12 : raw);
        case _DayPeriod.afternoon:
          hour = raw == 12 ? 12 : raw + 12;
        case _DayPeriod.evening:
          // 「晚上 12 点」跨天，容易和次日混淆，宁可留给用户自己选。
          hour = raw == 12 ? null : raw + 12;
      }
    }
    if (hour == null || hour < 0 || hour > 23) {
      return null;
    }
    return _ResolvedTime(
      hour: hour,
      minute: hit.minute,
      start: hit.start,
      end: hit.end,
      explicit: period != null,
    );
  }

  // ---------------------------------------------------------------------------
  // 证据片段
  // ---------------------------------------------------------------------------

  static String? _evidence(String src, int start, int end) {
    final int from = start.clamp(0, src.length);
    final int to = end.clamp(from, src.length);
    if (to <= from) {
      return null;
    }
    String snippet = src.substring(from, to).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (snippet.length > 24) {
      snippet = '${snippet.substring(0, 24)}…';
    }
    return snippet;
  }
}

/// 一天中的时段。
enum _DayPeriod { dawn, morning, forenoon, noon, afternoon, evening }

class _DateHit {
  const _DateHit(this.start, this.end, this.date, {this.periodHint});

  final int start;
  final int end;
  final DateTime date;

  /// 「今晚」「明早」这类既给日期又暗含时段的词。
  final _DayPeriod? periodHint;
}

class _TimeHit {
  const _TimeHit(
    this.start,
    this.end, {
    required this.hour,
    required this.minute,
    this.period,
    this.colon = false,
  });

  final int start;
  final int end;

  /// 原文写的数字（17 / 5 / 二十）。
  final int? hour;
  final int minute;
  final _DayPeriod? period;

  /// 是否是 `17:30` 这种 24 小时制写法（本身就是明确的）。
  final bool colon;
}

class _ResolvedTime {
  const _ResolvedTime({
    required this.hour,
    required this.minute,
    required this.start,
    required this.end,
    required this.explicit,
  });

  final int hour;
  final int minute;
  final int start;
  final int end;

  /// 是否自带能分清上午/下午的信息（24 小时制或时段词）。
  final bool explicit;

  bool sameClock(_ResolvedTime other) =>
      hour == other.hour && minute == other.minute;
}
