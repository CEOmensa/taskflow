import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/inbox/domain/due_parser.dart';

/// DueParser 在跨年 / 跨月 / 闰年 / 时区边界上的**实测行为**。
///
/// ## 这组测试为什么这么写
///
/// 本项目不允许声称「时间交给程序算，错误就被结构性排除了」——那是错的。
/// 下面是 2026-12-03 对现有解析器的实测结果，分三类：
///
/// 1. [正确行为]：跨年、闰年、无时段词留空都按预期工作 → 写断言守住；
/// 2. [已知缺陷]：反向跨年给出错误的未来日期 → **断言锁定当前行为**，
///    命名与注释都标明「待修」，修复时这条会红，正好提醒同步改；
/// 3. [能力缺失]：「明年」「12月底收到1月2日」→ 保守留空，会漏建。
///
/// 结论会写进 docs/v2.19_due_parser_capability.md，并决定 AI 校验层
/// 必须加哪些兜底。测试通过 ≠ 解析器没问题。
void main() {
  DueGuess parseAt(String text, DateTime receivedAt, DateTime now) =>
      DueParser.parse(text, receivedAt: receivedAt, now: now);

  group('正确行为：跨年与闰年', () {
    test('12 月底收到「下个月5号」→ 次年 1 月 5 日', () {
      final DueGuess g = parseAt(
        '下个月5号交表',
        DateTime(2026, 12, 30, 8, 0),
        DateTime(2026, 12, 30, 10, 0),
      );
      expect(g.status, DueGuessStatus.dateOnly);
      expect(g.date, DateTime(2027, 1, 5));
      expect(g.hour, isNull, reason: '原文没写钟点，不能补');
    });

    test('12/31 23:30 收到「明天下午三点」→ 次年 1/1 15:00', () {
      final DueGuess g = parseAt(
        '明天下午三点开研讨会',
        DateTime(2026, 12, 31, 23, 30),
        DateTime(2027, 1, 1, 0, 10),
      );
      expect(g.status, DueGuessStatus.dateTime);
      expect(g.dueAt, DateTime(2027, 1, 1, 15, 0));
    });

    test('年末当天说「12月31日下午三点」→ 当天 15:00', () {
      final DueGuess g = parseAt(
        '12月31日下午三点开会',
        DateTime(2026, 12, 30, 8, 0),
        DateTime(2026, 12, 30, 10, 0),
      );
      expect(g.dueAt, DateTime(2026, 12, 31, 15, 0));
    });

    test('2 月「月底」→ 非闰年 28 日', () {
      final DueGuess g = parseAt(
        '月底前提交',
        DateTime(2027, 2, 20, 9, 0),
        DateTime(2027, 2, 20, 11, 0),
      );
      expect(g.date, DateTime(2027, 2, 28));
    });

    test('闰年「2月29日」→ 2028-02-29', () {
      final DueGuess g = parseAt(
        '2月29日交表',
        DateTime(2028, 2, 20, 9, 0),
        DateTime(2028, 2, 20, 11, 0),
      );
      expect(g.date, DateTime(2028, 2, 29));
    });

    test('非闰年「2月29日」→ 静默 none（不伪造日期）', () {
      final DueGuess g = parseAt(
        '2月29日交表',
        DateTime(2027, 2, 20, 9, 0),
        DateTime(2027, 2, 20, 11, 0),
      );
      expect(g.status, DueGuessStatus.none);
      expect(g.dueAt, isNull);
    });

    test('「周五之前」→ 周五当天，且不编造钟点', () {
      // 2026-12-02 是周三。
      final DueGuess g = parseAt(
        '周五之前交报名表',
        DateTime(2026, 12, 2, 9, 0),
        DateTime(2026, 12, 2, 11, 0),
      );
      expect(g.status, DueGuessStatus.dateOnly);
      expect(g.date, DateTime(2026, 12, 4));
      expect(g.hour, isNull);
      expect(g.evidence, contains('周五'));
    });

    test('「明天三点」无时段词 → 日期照填，钟点留空并说明', () {
      final DueGuess g = parseAt(
        '明天三点见',
        DateTime(2026, 12, 2, 9, 0),
        DateTime(2026, 12, 2, 11, 0),
      );
      expect(g.status, DueGuessStatus.dateOnly);
      expect(g.date, DateTime(2026, 12, 3));
      expect(g.hour, isNull, reason: '上午还是下午不明确，不许猜');
      expect(g.note, isNotNull);
    });
  });

  group('已知缺陷（锁定当前行为，修复时此组会红）', () {
    test('【待修】1 月初收到「12月30日」→ 错误地给出 2027-12-30', () {
      // 语义上这是「上个月 30 号」的事，应该判为已过去 / 不填；
      // 实测却把年缺省成 receivedDate.year = 2027，给了 11 个月后的日期。
      // 危险点：它不留空，给的是「看起来完全合理的未来时间」。
      final DueGuess g = parseAt(
        '12月30日的材料补交一下',
        DateTime(2027, 1, 3, 9, 0),
        DateTime(2027, 1, 3, 11, 0),
      );
      expect(g.status, DueGuessStatus.dateOnly);
      expect(g.date, DateTime(2027, 12, 30),
          reason: '这是缺陷现状，不是期望行为。修复后本断言应改为 unclear。');
    });

    test('【能力缺失】12 月底收到「1月2日」→ 留空（保守，会漏建）', () {
      final DueGuess g = parseAt(
        '1月2日交材料',
        DateTime(2026, 12, 30, 8, 0),
        DateTime(2026, 12, 30, 10, 0),
      );
      expect(g.status, DueGuessStatus.unclear);
      expect(g.dueAt, isNull);
    });

    test('【能力缺失】「明年1月5日」→ 留空（不认「明年」）', () {
      final DueGuess g = parseAt(
        '明年1月5日交报告',
        DateTime(2026, 12, 30, 8, 0),
        DateTime(2026, 12, 30, 10, 0),
      );
      expect(g.status, DueGuessStatus.unclear);
      expect(g.dueAt, isNull);
    });
  });

  group('时区：UTC 接收时间与本地 now 混用的当前行为', () {
    test('receivedAt 为 UTC 时，相对日按 UTC 日期推算', () {
      // 东八区本地 2026-12-31 00:00 == UTC 2026-12-30 16:00。
      // 实测：按 UTC 的 12-30 推「明天」→ 12-31。
      // 若按本地日期推，结果同样是 12-31，此样例无法区分；
      // 真正危险的区间是 UTC 与本地跨日的那几小时，需在设备上另测。
      final DueGuess g = parseAt(
        '明天下午三点开会',
        DateTime.utc(2026, 12, 30, 16, 0),
        DateTime(2026, 12, 31, 2, 0),
      );
      expect(g.date, DateTime(2026, 12, 31));
      expect(g.hour, 15);
    });
  });
}
