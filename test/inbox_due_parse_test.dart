import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/inbox/domain/due_parser.dart';

/// 本地规则截止时间识别。
///
/// 这一组用例是「不编造时间」这条要求的底线：认得出就给出值，
/// 认不准就必须留空并说明原因，任何情况下都不许凭空补一个时刻。
void main() {
  // 2026-11-15 是周日，方便验证「周三 / 周六 / 下周二」。
  final DateTime now = DateTime(2026, 11, 15, 15, 30);

  DateTime received([Duration ago = const Duration(hours: 2)]) =>
      now.subtract(ago);

  DueGuess parse(String text, [Duration ago = const Duration(hours: 2)]) =>
      DueParser.parse(text, receivedAt: received(ago), now: now);

  group('日期 + 时间', () {
    test('明天下午五点 → 明天 17:00', () async {
      final DueGuess guess = parse('社团部长：明天下午五点前把活动策划发我');
      expect(guess.status, DueGuessStatus.dateTime);
      expect(guess.date, DateTime(2026, 11, 16));
      expect(guess.hour, 17);
      expect(guess.minute, 0);
      expect(guess.dueAt, DateTime(2026, 11, 16, 17));
      expect(guess.evidence, contains('明天下午五点'));
    });

    test('周六早上九点 → 周六 09:00（按接收时间推算）', () async {
      final DueGuess guess =
          parse('实验小组：周六早上九点实验室集合', const Duration(hours: 5));
      expect(guess.status, DueGuessStatus.dateTime);
      expect(guess.dueAt, DateTime(2026, 11, 21, 9));
    });

    test('下周二 → 下周二 00:00 开始的那一天（只到日）', () async {
      final DueGuess guess =
          parse('手动录入：下周二之前买一块面包板', const Duration(days: 2));
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 17));
      expect(guess.hour, isNull);
    });

    test('明天中午十二点 → 12:00', () async {
      final DueGuess guess = parse('明天中午12点开会');
      expect(guess.dueAt, DateTime(2026, 11, 16, 12));
    });

    test('后天上午十点 → 10:00', () async {
      final DueGuess guess = parse('后天上午十点交材料');
      expect(guess.dueAt, DateTime(2026, 11, 17, 10));
    });

    test('明晚八点 → 明天 20:00（借「明晚」的晚上含义）', () async {
      final DueGuess guess = parse('明晚8点群里开个短会');
      expect(guess.dueAt, DateTime(2026, 11, 16, 20));
    });

    test('今天下午四点半 → 16:30', () async {
      final DueGuess guess = parse('今天下午四点半去打疫苗');
      expect(guess.dueAt, DateTime(2026, 11, 15, 16, 30));
    });

    test('全角冒号与全角数字也能识别', () async {
      final DueGuess guess = parse('研讨间预约到１８：３０');
      expect(guess.status, DueGuessStatus.dateTime);
      expect(guess.hour, 18);
      expect(guess.minute, 30);
    });
  });

  group('只认出日期：不补时刻', () {
    test('明天上课前交 → 只给日期，绝不给 23:59', () async {
      final DueGuess guess = parse('学习委员：高数作业明天上课前交，别忘啦');
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 16));
      expect(guess.hasTime, isFalse);
      // 关键：dueAt 落在当天 00:00，且 hasTime 为 false，界面不会显示时刻
      expect(guess.dueAt, DateTime(2026, 11, 16));
      expect(guess.dueAt!.hour, 0);
    });

    test('11月18日前交 → 11 月 18 日', () async {
      final DueGuess guess = parse('11月18日前把实验报告交了');
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 18));
    });

    test('本月18号 → 本月 18 日', () async {
      final DueGuess guess = parse('本月18号之前把材料补齐');
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 18));
    });

    test('月底 → 当月最后一天', () async {
      final DueGuess guess = parse('月底前交社会实践表');
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 30));
    });

    test('只说「8 点」没说上午下午 → 日期照填，时间留空并说明', () async {
      final DueGuess guess = parse('明天8点在校门口集合');
      expect(guess.status, DueGuessStatus.dateOnly);
      expect(guess.date, DateTime(2026, 11, 16));
      expect(guess.hasTime, isFalse);
      expect(guess.note, contains('无法可靠换算'));
    });
  });

  group('认不准就留空（不猜测）', () {
    test('没提时间 → none', () async {
      final DueGuess guess = parse('班长：四级模拟考准考证记得打印');
      expect(guess.status, DueGuessStatus.none);
      expect(guess.dueAt, isNull);
    });

    test('空文本 → none', () async {
      final DueGuess guess = parse('   ');
      expect(guess.status, DueGuessStatus.none);
    });

    test('同时出现两个日期（原时间 + 调整后时间）→ unclear', () async {
      final DueGuess guess = parse(
        '因运动会场地占用，11 月 18 日（周三）下午第 5-6 节课程调整至周六上午，请相互转告。',
        const Duration(minutes: 26),
      );
      expect(guess.status, DueGuessStatus.unclear);
      expect(guess.dueAt, isNull);
      expect(guess.note, contains('多个不同的日期'));
    });

    test('只有时间没有日期，且按接收当天已过 → unclear', () async {
      final DueGuess guess = parse(
        '【图书馆】您预约的研讨间 2 将于 19:30 到期，如需续用请在小程序内操作。',
        const Duration(days: 1, hours: 3),
      );
      expect(guess.status, DueGuessStatus.unclear);
      expect(guess.dueAt, isNull);
      expect(guess.note, contains('已经过去'));
    });

    test('只有时间没有日期，但还没过 → 用接收当天并提示核对', () async {
      // 「今晚」本身已经说明了哪一天，所以这里走的是「日期 + 时间」分支。
      final DueGuess guess = parse('19:30 开始值班');
      expect(guess.status, DueGuessStatus.dateTime);
      expect(guess.dueAt, DateTime(2026, 11, 15, 19, 30));
      expect(guess.note, contains('按消息接收当天推算'));
    });

    test('今晚八点 → 今天 20:00', () async {
      final DueGuess guess = parse('今晚八点开会');
      expect(guess.status, DueGuessStatus.dateTime);
      expect(guess.dueAt, DateTime(2026, 11, 15, 20));
    });

    test('明确日期但已经过去 → unclear', () async {
      final DueGuess guess = parse('11月10日交实验报告');
      expect(guess.status, DueGuessStatus.unclear);
      expect(guess.note, contains('已经过去'));
    });

    test('只有「八点」没有日期也没有时段 → unclear', () async {
      final DueGuess guess = parse('8点开个短会');
      expect(guess.status, DueGuessStatus.unclear);
      expect(guess.dueAt, isNull);
    });

    test('「下周」「尽快」这类模糊说法 → 不填', () async {
      expect(parse('下周找时间把报告写完').status, DueGuessStatus.none);
      expect(parse('尽快把报名表交了').status, DueGuessStatus.none);
      expect(parse('过几天再说').status, DueGuessStatus.none);
    });

    test('不存在的日期（2 月 30 日）→ 不填', () async {
      final DueGuess guess = parse('2月30日之前交表');
      expect(guess.status, DueGuessStatus.none);
      expect(guess.dueAt, isNull);
    });
  });

  group('跨午夜的边界', () {
    test('23:50 收到「明天下午五点」→ 仍按接收日推算', () async {
      final DateTime late = DateTime(2026, 11, 15, 23, 50);
      final DueGuess guess = DueParser.parse(
        '明天下午五点前交',
        receivedAt: late,
        now: late,
      );
      expect(guess.dueAt, DateTime(2026, 11, 16, 17));
    });

    test('「本周三」已经过去 → 不悄悄挪到下周', () async {
      final DueGuess guess = parse('本周三的例会纪要发一下');
      expect(guess.status, DueGuessStatus.unclear);
      expect(guess.dueAt, isNull);
    });
  });
}
