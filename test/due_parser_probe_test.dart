import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/inbox/domain/due_parser.dart';

/// 探测脚本（临时）：把 DueParser 在跨年 / 跨月 / 闰年 / 时区边界上的
/// **真实行为**打印出来，不写断言。
///
/// 目的：本项目不允许靠读代码推断「它能处理跨年」。先用事实说话，
/// 再把可接受的行为固化成断言（见 due_parser_boundary_test.dart）。
///
/// 跑法：flutter test test/due_parser_probe_test.dart
void main() {
  void probe(
    String label,
    String text, {
    required DateTime receivedAt,
    required DateTime now,
  }) {
    final DueGuess g = DueParser.parse(text, receivedAt: receivedAt, now: now);
    // ignore: avoid_print
    print(
      '[$label]\n'
      '  文本=$text\n'
      '  收到=${receivedAt.toIso8601String()}  now=${now.toIso8601String()}\n'
      '  status=${g.status.name}  date=${g.date}  h=${g.hour} m=${g.minute}\n'
      '  dueAt=${g.dueAt}\n'
      '  evidence=${g.evidence}\n'
      '  note=${g.note}\n',
    );
  }

  test('probe: 跨年 / 跨月 / 闰年 / 时区', () {
    // ---- 跨年：12 月底收到「1 月 2 日」----
    final DateTime y2026End = DateTime(2026, 12, 30, 10, 0);
    probe('A1 跨年显式月日',
        '1月2日交材料',
        receivedAt: y2026End.subtract(const Duration(hours: 2)),
        now: y2026End);

    probe('A2 跨年下个月',
        '下个月5号交表',
        receivedAt: y2026End.subtract(const Duration(hours: 2)),
        now: y2026End);

    probe('A3 跨年明天',
        '明天下午三点开研讨会',
        receivedAt: DateTime(2026, 12, 31, 23, 30),
        now: DateTime(2027, 1, 1, 0, 10));

    probe('A4 年末当天',
        '12月31日下午三点开会',
        receivedAt: y2026End.subtract(const Duration(hours: 2)),
        now: y2026End);

    probe('A5 明年字样',
        '明年1月5日交报告',
        receivedAt: y2026End.subtract(const Duration(hours: 2)),
        now: y2026End);

    // ---- 反向跨年：1 月初收到「12 月 30 日」----
    probe('B1 反向跨年',
        '12月30日的材料补交一下',
        receivedAt: DateTime(2027, 1, 3, 9, 0),
        now: DateTime(2027, 1, 3, 11, 0));

    // ---- 跨月 ----
    probe('C1 月末收到下月初',
        '下个月3号之前交',
        receivedAt: DateTime(2026, 11, 29, 9, 0),
        now: DateTime(2026, 11, 29, 11, 0));

    probe('C2 月底在 2 月',
        '月底前提交',
        receivedAt: DateTime(2027, 2, 20, 9, 0),
        now: DateTime(2027, 2, 20, 11, 0));

    // ---- 闰年 ----
    probe('D1 非闰年 2月29日',
        '2月29日交表',
        receivedAt: DateTime(2027, 2, 20, 9, 0),
        now: DateTime(2027, 2, 20, 11, 0));

    probe('D2 闰年 2月29日',
        '2月29日交表',
        receivedAt: DateTime(2028, 2, 20, 9, 0),
        now: DateTime(2028, 2, 20, 11, 0));

    // ---- 时区：receivedAt 是 UTC，now 是本地 ----
    probe('E1 UTC 收到时间',
        '明天下午三点开会',
        receivedAt: DateTime.utc(2026, 12, 30, 16, 0),
        now: DateTime(2026, 12, 31, 2, 0));

    // ---- 指令点名的模糊表达 ----
    probe('F1 周五之前',
        '周五之前交报名表',
        receivedAt: DateTime(2026, 12, 2, 9, 0),
        now: DateTime(2026, 12, 2, 11, 0));

    probe('F2 明天三点（无时段词）',
        '明天三点见',
        receivedAt: DateTime(2026, 12, 2, 9, 0),
        now: DateTime(2026, 12, 2, 11, 0));
  });
}
