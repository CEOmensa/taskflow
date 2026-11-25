/// 日期计算工具（纯 Dart，无第三方依赖）。
///
/// 项目一不实现真实日历业务引擎，但月份 / 日期切换是真实可用的基础交互，
/// 网格计算集中在这里，页面只负责渲染。
class AppDateUtils {
  const AppDateUtils._();

  static const List<String> weekdayLabels = <String>[
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];

  /// 去掉时分秒，只保留日期，避免时间部分影响「同一天」判断。
  static DateTime dateOnly(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  static bool isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static DateTime addMonths(DateTime value, int delta) {
    final int total = value.year * 12 + (value.month - 1) + delta;
    final int year = total ~/ 12;
    final int month = total % 12 + 1;
    final int lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, value.day > lastDay ? lastDay : value.day);
  }

  /// 生成月视图网格：以周一为首列，固定 6 行 × 7 列 = 42 格。
  /// 前后月的日期也一并返回，用于灰显，保证网格不跳动。
  static List<DateTime> monthGrid(DateTime month) {
    final DateTime first = DateTime(month.year, month.month, 1);
    final int leading = first.weekday - 1; // DateTime.weekday: 周一=1
    final DateTime start = first.subtract(Duration(days: leading));
    return List<DateTime>.generate(42, (int i) => start.add(Duration(days: i)));
  }

  /// 返回包含 [day] 的那一周（周一 → 周日）。
  static List<DateTime> weekDays(DateTime day) {
    final DateTime monday = dateOnly(day).subtract(Duration(days: day.weekday - 1));
    return List<DateTime>.generate(7, (int i) => monday.add(Duration(days: i)));
  }

  static String monthLabel(DateTime value) => '${value.year}年${value.month}月';

  static String dayLabel(DateTime value) =>
      '${value.month}月${value.day}日 周${weekdayLabels[value.weekday - 1]}';

  static String shortDayLabel(DateTime value) =>
      '${value.month}/${value.day}';

  static String twoDigits(int value) => value.toString().padLeft(2, '0');

  static String timeLabel(DateTime value) =>
      '${twoDigits(value.hour)}:${twoDigits(value.minute)}';

  /// 相对日期文案：今天 / 明天 / 昨天 / M月D日。
  static String relativeLabel(DateTime value, DateTime now) {
    if (isSameDay(value, now)) {
      return '今天 ${timeLabel(value)}';
    }
    final DateTime tomorrow = dateOnly(now).add(const Duration(days: 1));
    if (isSameDay(value, tomorrow)) {
      return '明天 ${timeLabel(value)}';
    }
    final DateTime yesterday = dateOnly(now).subtract(const Duration(days: 1));
    if (isSameDay(value, yesterday)) {
      return '昨天 ${timeLabel(value)}';
    }
    return '${value.month}月${value.day}日 ${timeLabel(value)}';
  }

  /// 只到日、不带时刻的文案：今天 / 明天 / 昨天 / 11月18日 周三。
  ///
  /// 专门给「原文只说了日期、没说几点」的截止时间用：这时不能套
  /// [relativeLabel]，否则会凭空显示一个 `00:00`。
  static String dayOnlyLabel(DateTime value, DateTime now) {
    if (isSameDay(value, now)) {
      return '今天';
    }
    final DateTime tomorrow = dateOnly(now).add(const Duration(days: 1));
    if (isSameDay(value, tomorrow)) {
      return '明天';
    }
    final DateTime yesterday = dateOnly(now).subtract(const Duration(days: 1));
    if (isSameDay(value, yesterday)) {
      return '昨天';
    }
    return '${value.month}月${value.day}日 周${weekdayLabels[value.weekday - 1]}';
  }

  /// 完整日期文案（含星期），用于截止时间这类需要精确到日的场景。
  static String fullDayLabel(DateTime value) =>
      '${value.year}年${value.month}月${value.day}日 '
      '周${weekdayLabels[value.weekday - 1]}';

  /// 卡片左侧的日期文案：**同年省略年份，跨年补上年份**。
  ///
  /// 卡片左侧那一列只放绝对日期，不放「今天 / 明天」——相对词在跨日后会变，
  /// 和「星期三」放在一起容易让人误读成「今天就是周三」。相对词留在正文
  /// 下方的时间行（见 [relativeLabel]）。
  static String shortDateLabel(DateTime value, DateTime now) =>
      value.year == now.year
          ? '${value.month}月${value.day}日'
          : '${value.year}年${value.month}月${value.day}日';

  /// 完整的星期名（「星期四」）。
  ///
  /// 与 [weekdayLabels] 里的单字（「四」）分开：[weekdayLabels] 给月视图表头
  /// 和「11月18日 周三」这种紧凑写法用，卡片左侧空间够，写全更好认。
  static String weekdayName(DateTime value) =>
      '星期${weekdayLabels[value.weekday - 1]}';

  /// 距今天数（负数表示已过去）。用于考试倒计时。
  static int daysUntil(DateTime value, DateTime now) =>
      dateOnly(value).difference(dateOnly(now)).inDays;

  /// 当前时段问候语。
  static String greeting(DateTime now) {
    if (now.hour < 6) {
      return '夜深了，早点休息';
    }
    if (now.hour < 11) {
      return '早上好，今天也一起把节奏稳住';
    }
    if (now.hour < 14) {
      return '中午好，别忘了午休';
    }
    if (now.hour < 18) {
      return '下午好，来看看今天的安排';
    }
    return '晚上好，收个尾再放松';
  }
}
