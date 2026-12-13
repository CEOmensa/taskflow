import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/inbox/domain/due_parser.dart';

/// P8 的真实缺口：模型吐出来的 `time_text`，`DueParser` 到底认不认。
///
/// 这里喂的是三个模型在助手对话集里实际输出的 29 种时间表述（去重后），
/// 不是手写的理想输入。目的有三：
/// 1. 量出「模型给的说法能解析的比例」；
/// 2. 确认非时间字符串（例如「你是什么模型」）不会被误当成时间；
/// 3. 确认解析出的日期不会越过 收到时间 + 180 天（跨年 bug 的兜底）。
void main() {
  final DateTime base = DateTime(2027, 1, 15, 10, 0);

  /// 模型实际输出过的全部 time_text
  const List<String> modelTimeTexts = <String>[
    '本周',
    '后天',
    '后天上午九点',
    '后天上午九点半',
    '后天下午三点',
    '今天',
    '明天',
    '明天三点',
    '明天上午十点',
    '明天下午两点半',
    '明天下午三点',
    '下个月5号',
    '下午三点',
    '下周二',
    '下周三上午',
    '下周三上午十点',
    '下周一',
    '月底前',
    '周日下午四点',
    '周五',
    '周五下班前',
    '周五下午',
    '周五之前',
  ];

  /// 模型把整句/非时间内容塞进 time_text 的情况
  const List<String> notTimeAtAll = <String>[
    '你是什么模型',
    '提醒小王明天下午三点开会',
    '上午交表，下午三点开会',
    '明天五点见',
    '明天的会议',
    '周三的答辩',
  ];

  test('模型输出的时间表述 → DueParser 实际解析结果', () {
    int recognized = 0;
    for (final String text in modelTimeTexts) {
      final DueGuess g = DueParser.parse(text, receivedAt: base, now: base);
      final String when = g.date == null
          ? '—'
          : '${g.date!.year}-${g.date!.month.toString().padLeft(2, '0')}-'
              '${g.date!.day.toString().padLeft(2, '0')}'
              '${g.hour == null ? '' : ' ${g.hour}:${g.minute?.toString().padLeft(2, '0') ?? '00'}'}';
      // ignore: avoid_print
      print('  [${text.padRight(12)}] status=${g.status.name.padRight(9)} '
          'when=${when.padRight(18)} evidence=${g.evidence ?? '-'} note=${g.note ?? '-'}');
      if (g.recognized) recognized++;
    }
    // ignore: avoid_print
    print('  → 可解析 $recognized / ${modelTimeTexts.length}');
  });

  test('非时间字符串不得被当成时间', () {
    for (final String text in notTimeAtAll) {
      final DueGuess g = DueParser.parse(text, receivedAt: base, now: base);
      // ignore: avoid_print
      print('  [${text.padRight(16)}] status=${g.status.name.padRight(9)} '
          'evidence=${g.evidence ?? '-'}');
    }
    // 「你是什么模型」这类没有任何日期字眼的，必须判 none
    final DueGuess pureChat =
        DueParser.parse('你是什么模型', receivedAt: base, now: base);
    expect(pureChat.status, DueGuessStatus.none,
        reason: '纯聊天内容不应被识别成时间');
  });

  test('解析结果不得越过 收到时间 + 180 天（跨年 bug 兜底）', () {
    final DateTime horizon = base.add(const Duration(days: 180));
    for (final String text in <String>[...modelTimeTexts, ...notTimeAtAll]) {
      final DueGuess g = DueParser.parse(text, receivedAt: base, now: base);
      if (g.date == null) continue;
      expect(g.date!.isAfter(horizon), isFalse,
          reason: '「$text」解析到 ${g.date}，超出 ${horizon.toIso8601String()}');
    }
  });

  test('识别成功时 evidence 必须能在原文中找到', () {
    for (final String text in modelTimeTexts) {
      final DueGuess g = DueParser.parse(text, receivedAt: base, now: base);
      if (!g.recognized) continue;
      final String? ev = g.evidence;
      if (ev == null) continue;
      // 解析器内部会做归一化（全角、空白），这里按去空白后比较
      final String a = text.replaceAll(RegExp(r'\s'), '');
      final String b = ev.replaceAll(RegExp(r'\s'), '');
      expect(a.contains(b) || b.contains(a), isTrue,
          reason: '「$text」的 evidence=「$ev」不在原文中');
    }
  });
}
