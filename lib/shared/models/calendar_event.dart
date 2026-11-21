import '../../core/utils/date_utils.dart';
import 'arrangement_type.dart';

/// 日历事件 = **一条安排的日历投影**（只读视图模型，不落库）。
///
/// ## B6 前后最大的变化
///
/// 以前它有自己的类型枚举 `EventType`（四类，含「学习计划」），还有
/// `sourceTaskId` 与 `task-<id>` 的 id 前缀。现在：
///
/// - **类型就是 [ArrangementType]**（三类），全应用只有一个类型枚举；
/// - **id 就是安排 id**，没有前缀、没有第二套主键。日历上点开的那条、
///   清单里勾选的那条、概览里显示的那条是**同一个 arrangementId**；
/// - 「AI 建议」是 [isAiSuggested] 这个**状态**，不是第四种类型。
///
/// 时间仍然用三个字符串表示（`startLabel` / `endLabel` / `全天`），因为
/// 日历块要画「8:00-9:50」这种不依赖当天日期的紧凑文本；[date] 负责日期。
class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.date,
    required this.startLabel,
    required this.type,
    this.endLabel = '',
    this.location = '',
    this.note = '',
    this.isCompleted = false,
    this.isAiSuggested = false,
  });

  /// 安排 id。**就是** `Arrangement.id`，不是 `task-<id>`。
  final String id;

  final String title;
  final DateTime date;
  final String startLabel;
  final String endLabel;
  final String location;
  final String note;
  final ArrangementType type;

  /// 已经做过 / 已经考过 / 已经办完。
  final bool isCompleted;

  /// **尚未确认**的 AI 建议。
  ///
  /// 周视图与日视图对它用虚线边框 + 半透明底：AI 给的时间是建议，
  /// 没点「确认加入」之前不能画得跟已排定的安排一样实。
  /// 注意这是状态而不是类型——标签仍然写「任务」或「考试」。
  final bool isAiSuggested;

  String get timeRange =>
      endLabel.isEmpty ? startLabel : '$startLabel - $endLabel';

  /// 紧凑时间范围：「8:00-9:50」。
  ///
  /// 周视图一天只占 1/7 屏宽，`timeRange`（「08:00 - 09:50」，13 个字符）
  /// 在 30dp 的文字宽度里必然被截成一个省略号。去掉小时的前导零、
  /// 去掉空格，9 个字符刚好放得下。
  String get compactTimeRange =>
      endLabel.isEmpty ? compactStartLabel : '$compactStartLabel-$endLabel';

  /// 去掉前导零的开始时刻：「08:00」→「8:00」。
  String get compactStartLabel =>
      startLabel.length == 5 && startLabel.startsWith('0')
          ? startLabel.substring(1)
          : startLabel;

  String get dateLabel => AppDateUtils.dayLabel(date);

  /// 只有日期没有时刻（全天事件 / 只到日的截止任务）。
  bool get isAllDay => startLabel == '全天';

  /// 把 "HH:mm" 解析为「当天第几分钟」，解析失败时返回 null。
  static int? _minutesOf(String label) {
    final List<String> parts = label.split(':');
    if (parts.length != 2) {
      return null;
    }
    final int? hour = int.tryParse(parts[0]);
    final int? minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) {
      return null;
    }
    return hour * 60 + minute;
  }

  /// 事件结束时刻（当天第几分钟）。没有结束时间时按开始时间算，
  /// 例如「23:59 提交作业」这类只有截止点的条目。
  int? get endMinutes =>
      _minutesOf(endLabel.isEmpty ? startLabel : endLabel);

  /// 开始时刻。
  int? get startMinutes => _minutesOf(startLabel);

  /// 时间块跨度（分钟）。用于周/日视图按真实比例计算块高。
  ///
  /// 没有结束时间时给 30 分钟的最小可视高度，否则「09:00 交作业」这种
  /// 单点事件会算出 0 高度、在时间轴上看不见。
  int get durationMinutes {
    final int? start = startMinutes;
    final int? end = endMinutes;
    if (start == null) {
      return 30;
    }
    if (end == null || end <= start) {
      return 30;
    }
    return end - start;
  }
}

/// 把 "HH:mm" 与分钟数互转的小工具（周视图拖动时间块要用）。
class ClockLabel {
  const ClockLabel._();

  /// 分钟数 → "HH:mm"。允许跨过 24:00（拖动到次日），此时回绕。
  static String of(int minutes) {
    final int normalized = ((minutes % 1440) + 1440) % 1440;
    final String h = (normalized ~/ 60).toString().padLeft(2, '0');
    final String m = (normalized % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }
}
