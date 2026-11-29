import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_takeover/domain/arrangement_classifier.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.7 B7 第五节 + 第八节「分类识别」八条。
///
/// 这个文件只测**规则**，不测界面：分类器是一个纯函数，输入原文、
/// 输出类型与依据。界面上的「AI 判断」只是把这份结果画出来。
void main() {
  final DateTime now = DateTime(2026, 11, 21, 10, 0);
  final DateTime receivedAt = DateTime(2026, 11, 21, 9, 40);

  ClassificationResult classify(String text, {String? summary}) {
    return ArrangementClassifier.classify(
      text: text,
      summary: summary ?? text,
      receivedAt: receivedAt,
      now: now,
    );
  }

  group('三类识别', () {
    test('考试关键词 → 考试', () async {
      final ClassificationResult result =
          classify('下周三上午 9:00 在教三楼 401 参加高等数学期中考试，请带学生证。');

      expect(result.type, ArrangementType.exam);
      expect(result.isHighConfidence, isTrue);
      expect(result.reason, contains('考试'));
      // 时间由 DueParser 识别：下周三 09:00。
      expect(result.dueAt, isNotNull);
      expect(result.dueAt!.hour, 9);
      expect(result.dueAt!.minute, 0);
      expect(result.dueHasTime, isTrue);
    });

    test('体测 / 体能测试 → 考试', () async {
      expect(classify('体育委员：11 月 25 日上午进行体测。').type,
          ArrangementType.exam);
      expect(classify('体育委员：11 月 25 日上午 8:30 进行体能测试。').type,
          ArrangementType.exam);
      // 「答辩」也是要到场参加的考核。
      expect(classify('导师：下周五下午两点开题答辩。').type, ArrangementType.exam);
    });

    test('作业 / 提交 / 报告 → 任务', () async {
      final ClassificationResult homework =
          classify('学习委员：高数作业请在周五 17:00 前提交到学习通。');
      expect(homework.type, ArrangementType.task);
      expect(homework.isHighConfidence, isTrue);
      // 两个说法都命中 → 置信度更高。
      expect(homework.confidence,
          greaterThanOrEqualTo(ArrangementClassifier.multiHitConfidence));

      expect(classify('周三前把实验预习报告交到 3 号楼 205。').type,
          ArrangementType.task);
      expect(classify('实验室：周六前提交预习报告。').type, ArrangementType.task);
    });

    test('社团 / 老师 / 学校派发的工作 → 任务', () async {
      // 注意不能带「活动」二字：那是个人安排线索，会让这条变成低置信度
      // （「社团 + 活动」正是下面那条用例要考的组合）。
      expect(classify('社团部长：把策划发我，记得带预算表。').type,
          ArrangementType.task);
      expect(classify('老师布置的第三章习题下周一交。').type, ArrangementType.task);
      expect(classify('学校要求各班完成安全教育材料。').type, ArrangementType.task);
    });

    test('讲座 / 宣讲 / 聚会 / 约饭 → 个人安排', () async {
      for (final String text in <String>[
        '周六晚上一起去南门约饭。',
        '学院周五晚上有讲座，去听吗？',
        '下周三下午的宣讲会一起去看看。',
        '周日在宿舍楼下聚会，人不多。',
      ]) {
        expect(classify(text).type, ArrangementType.personal, reason: text);
      }
    });

    test('个人参加的竞赛 / 比赛 → 个人安排', () async {
      expect(classify('我报名了校数学竞赛，周日上午。').type,
          ArrangementType.personal);
      // B9 起要能看出「谁报的名」：只写「比赛」不说明是考试、学校派发
      // 还是个人报名，判不了（见「低置信度」一组）。
      expect(classify('我报名参加校园歌手比赛，周五晚上初赛。').type,
          ArrangementType.personal);
    });
  });

  group('低置信度', () {
    test('两类线索都只有名词、都不足以定类型 → 不静默选择', () async {
      // 「社团」是任务侧的角色词，「活动」是个人侧的活动词——两个都只是
      // 名词，既没有「谁要求」，也没有「我报名」，所以判不了。
      final ClassificationResult result =
          classify('社团活动：下周三下午在活动室。');

      expect(result.type, isNull, reason: '不能替用户在两类里挑一个');
      expect(result.isHighConfidence, isFalse);
      expect(result.confidence, lessThan(ArrangementClassifier.highConfidence));
      expect(result.reason, contains('不做猜测'));
      expect(result.matched.length, 2);
    });

    test('一边是工作、一边是个人安排 → 也算判不了', () async {
      // 「提交活动策划」确实是工作，「约饭」确实是个人安排，
      // 两边都够强，谁也不能压过谁 → 交给人选。
      final ClassificationResult result =
          classify('提交活动策划，晚上和室友约饭。');

      expect(result.type, isNull);
      expect(result.confidence, ArrangementClassifier.ambiguousConfidence);
      expect(result.reason, contains('无法只归一类'));
      expect(result.matched.length, 2);
    });

    test('一个关键词都没有 → 不编造类型', () async {
      final ClassificationResult result =
          classify('【图书馆】您预约的研讨间 2 将于 19:30 到期，如需续用请在小程序内操作。');

      expect(result.type, isNull);
      expect(result.confidence, ArrangementClassifier.unknownConfidence);
      expect(result.reason, contains('不做猜测'));
      expect(result.matched, isEmpty);
      // 名称照样能提出来，不能因为类型判不了就整条作废。
      expect(result.title, contains('研讨间'));
    });
  });

  group('名称 / 时间 / 耗时', () {
    test('名称去掉【】前缀与「说话人：」前缀', () async {
      expect(
        classify('原文', summary: '【教务通知】关于第 10 周课程调整的说明').title,
        '关于第 10 周课程调整的说明',
      );
      expect(
        classify('原文', summary: '学习委员：高数作业明天上课前交').title,
        '高数作业明天上课前交',
      );
      // 冒号前超过 8 个字时不当说话人，「19:30 到期」不能被切。
      expect(
        classify('原文', summary: '您预约的研讨间将于 19:30 到期').title,
        '您预约的研讨间将于 19:30 到期',
      );
    });

    test('时间里的冒号不当说话人：名称不会只剩「00 在 A101 集合」', () async {
      // 2026-11-29 转清单面板实见：摘要已是「明天上午 8:00 在 A101 集合」，
      // 但「冒号前不超过 8 个字」把「明天上午 8」当成说话人切掉了。
      expect(
        classify('原文', summary: '明天上午 8:00 在 A101 集合').title,
        '明天上午 8:00 在 A101 集合',
      );
      expect(
        classify('原文', summary: '19:30 开会').title,
        '19:30 开会',
      );
    });

    test('只识别出日期时不补时刻', () async {
      final ClassificationResult result = classify('学习委员：作业周三前交。');
      expect(result.dueAt, isNotNull);
      expect(result.dueHasTime, isFalse, reason: '原文没写几点，不能补 00:00');
    });

    test('预计耗时按原文读，读不出来就留空', () async {
      expect(
        classify('实验报告周五前提交，大约需要两小时。').durationMinutes,
        120,
      );
      expect(
        classify('实验报告周五前提交，预计 90 分钟。').durationMinutes,
        90,
      );
      expect(
        classify('实验报告周五前提交，大约一个半小时。').durationMinutes,
        90,
      );
      expect(
        classify('实验报告周五前提交。').durationMinutes,
        isNull,
        reason: '原文没提耗时，不能补默认 60 分钟',
      );
    });

    test('原文与摘要都空时，结果是「判不了」而不是异常', () async {
      final ClassificationResult result =
          classify('', summary: '');
      expect(result.type, isNull);
      expect(result.title, isEmpty);
      expect(result.dueAt, isNull);
    });
  });
}
