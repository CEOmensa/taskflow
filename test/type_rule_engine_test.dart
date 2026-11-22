import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_takeover/domain/arrangement_classifier.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 类型规则引擎（V2.7 B9）。
///
/// 这个文件只测**规则**：输入一句话，输出类型与依据。界面（快速添加面板、
/// AI 接管）只是把这份结果画出来，两处共用同一个分类器——所以这里的
/// 每一条都等于同时约束了两个入口。
///
/// 优先级（指令第三节）：**考试 > 任务 > 个人安排**；
/// 判不了就 `type = null` + 置信度 < 0.8，绝不兜底成任务。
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

  void expectType(String text, ArrangementType? expected, {String? reason}) {
    final ClassificationResult result = classify(text);
    expect(result.type, expected,
        reason: reason == null ? '「$text」→ ${result.reason}' : '「$text」：$reason');
  }

  group('指令第八节：十二条必测', () {
    test('① 明天晚上和同学吃饭 → 个人安排', () async {
      final ClassificationResult result = classify('明天晚上和同学吃饭');
      expect(result.type, ArrangementType.personal);
      expect(result.isHighConfidence, isTrue);
      expect(result.dueAt, isNotNull, reason: '「明天」要能落成日期');
    });

    test('② 明天和同学约饭 → 个人安排', () async {
      expectType('明天和同学约饭', ArrangementType.personal);
    });

    test('③ 我报名参加辩论赛 → 个人安排', () async {
      expectType('我报名参加辩论赛', ArrangementType.personal);
    });

    test('④ 老师安排我代表班级参加辩论赛 → 任务', () async {
      expectType('老师安排我代表班级参加辩论赛', ArrangementType.task);
    });

    test('⑤ 社团活动策划 → 任务', () async {
      // 旧实现会判不了：「社团」是任务线索、「活动」是个人线索。
      // 现在「策划」是要交出去的工作，强度压过中性的「活动」。
      expectType('社团活动策划', ArrangementType.task);
    });

    test('⑥ 学校要求全体参加讲座 → 任务', () async {
      expectType('学校要求全体参加讲座', ArrangementType.task);
    });

    test('⑦ 我自己报名参加学校讲座 → 个人安排', () async {
      // 句子里有「学校」，但那是活动归属，不是「谁要求你」。
      expectType('我自己报名参加学校讲座', ArrangementType.personal);
    });

    test('⑧ 明天参加体测 → 考试', () async {
      expectType('明天参加体测', ArrangementType.exam);
    });

    test('⑨ 老师要求明天交实验报告 → 任务', () async {
      expectType('老师要求明天交实验报告', ArrangementType.task);
    });

    test('⑩ 我今晚复习高数 → 个人安排', () async {
      expectType('我今晚复习高数', ArrangementType.personal);
    });

    test('⑪ 只输入「参加活动」→ 不擅自判断', () async {
      final ClassificationResult result = classify('参加活动');
      expect(result.type, isNull);
      expect(result.confidence, lessThan(ArrangementClassifier.highConfidence));
      expect(result.needsManualChoice, isTrue);
    });

    test('⑫ 同时命中任务与个人安排 → 要求人工选择', () async {
      // 「提交活动策划」= 承担工作；「约饭」= 个人安排。两边都够强。
      final ClassificationResult result = classify('周五前提交活动策划，顺便约饭');
      expect(result.type, isNull);
      expect(result.confidence, ArrangementClassifier.ambiguousConfidence);
      expect(result.matched.keys, containsAll(<ArrangementType>[
        ArrangementType.task,
        ArrangementType.personal,
      ]));
      expect(result.reason, contains('无法只归一类'));
    });
  });

  group('优先级：考试 > 任务 > 个人安排', () {
    test('老师 / 学校安排的考试仍然是考试', () async {
      expectType('老师要求明天参加高数期中考试', ArrangementType.exam);
      expectType('学校统一安排 12 月 20 日的英语四级考试', ArrangementType.exam);
    });

    test('考试类词：测验 / 模拟考 / 答辩 / 补测 / 考核', () async {
      for (final String text in <String>[
        '下周三随堂测验',
        '英语四级模拟考',
        '下周五开题答辩',
        '体育课补测',
        '课程资格考核',
      ]) {
        expectType(text, ArrangementType.exam);
      }
    });

    test('「为考试复习」不是考试', () async {
      // 句子里有「考试」，但用户做的是复习——判成考试会让清单里
      // 多出一场根本不存在的考试。
      expectType('为明天考试复习', ArrangementType.personal);
      expectType('为了明天的考试做准备，今晚复习', ArrangementType.personal);
    });

    test('「参加考试」是考试，不是复习', () async {
      expectType('明天参加高数考试', ArrangementType.exam);
    });
  });

  group('任务：要有「谁要求」或「承担了什么」', () {
    test('强制 / 派发说法 → 任务', () async {
      for (final String text in <String>[
        '老师要求明天提交实验报告',
        '学校要求填写课程反馈',
        '社团部长让我写活动策划',
        '部门安排我制作宣传海报',
        '班级要求统计报名名单',
        '辅导员通知必须参加宣讲会',
        '学院选派我参加比赛',
        '辩论赛报名材料由老师统一收集',
      ]) {
        expectType(text, ArrangementType.task);
      }
    });

    test('「截止」单独出现不决定类型', () async {
      expectType('周五截止', null);
      expectType('截止到 11 月 30 日', null);
    });

    test('「截止」+ 具体材料 + 收件人 → 任务', () async {
      expectType('截止周五前把材料发给负责人', ArrangementType.task);
    });

    test('「提交」单独出现不决定类型', () async {
      // 「我提交了报名表」是个人行为，不是被派的工作。
      expectType('我提交了报名表', ArrangementType.personal);
    });
  });

  group('个人安排：要能看出「我自己决定的」', () {
    test('主动 / 自愿说法 → 个人安排', () async {
      for (final String text in <String>[
        '我想参加校园歌手比赛',
        '我打算周末去图书馆学习',
        '有兴趣可以参加学校讲座',
        '自己去听学校讲座',
        '我报名参加社团活动',
        '和室友约饭',
        '周末和朋友出去玩',
        '周末去图书馆学习',
      ]) {
        expectType(text, ArrangementType.personal);
      }
    });

    test('比赛 / 竞赛：自己报名是个人安排，老师选派是任务', () async {
      expectType('我报名参加校数学竞赛', ArrangementType.personal);
      expectType('个人兴趣的业余比赛', ArrangementType.personal);
      expectType('老师选派参加比赛', ArrangementType.task);
      expectType('学校要求代表学院参赛', ArrangementType.task);
      expectType('比赛本身属于课程资格考核', ArrangementType.exam);
    });

    test('辩论赛：看「谁安排的」', () async {
      expectType('参加辩论赛', null, reason: '没说强制也没说自己报名');
      expectType('辩论赛决赛', null);
      expectType('学院要求我参加辩论赛', ArrangementType.task);
    });

    test('复习 / 学习：自己复习是个人安排，老师布置的是任务', () async {
      expectType('老师要求完成高数复习题', ArrangementType.task);
      expectType('完成老师布置的复习任务', ArrangementType.task);
      expectType('我想去图书馆学习', ArrangementType.personal);
    });

    test('讲座 / 宣讲：看是否强制、是否主动', () async {
      expectType('周三参加讲座', null);
      expectType('学校要求全体参加讲座', ArrangementType.task);
      expectType('老师通知必须参加宣讲会', ArrangementType.task);
      expectType('参加讲座并提交心得', ArrangementType.task);
    });
  });

  group('来源只解释、不决定', () {
    test('传了群名/发送人也不改变结论', () async {
      final ClassificationResult result = ArrangementClassifier.classify(
        text: '我自己报名参加讲座',
        summary: '我自己报名参加讲座',
        receivedAt: receivedAt,
        now: now,
        sender: '辅导员',
        groupName: '学院通知群',
      );
      expect(result.type, ArrangementType.personal,
          reason: '群名是「学院通知群」，但原文是「我自己报名」，不能改判任务');
      expect(result.contextNote, isNotNull);
      expect(result.contextNote, contains('学院通知群'));
      expect(result.contextNote, contains('辅导员'));
    });

    test('不传来源时不产生上下文说明', () async {
      expect(classify('明天参加体测').contextNote, isNull);
    });
  });

  group('时间 / 耗时 / 名称仍然照旧', () {
    test('时间来自同一套 DueParser', () async {
      final ClassificationResult result = classify('明天晚上和同学吃饭');
      expect(result.dueAt!.day, 22);
      // 「晚上」不带具体钟点时只落日期，不补 18:00——补了就等于替用户
      // 编了一个开始时间，日历上那条块的位置会说谎。
      expect(result.dueHasTime, isFalse);
      expect(classify('明天晚上八点和同学吃饭').dueAt!.hour, 20);
    });

    test('耗时读不出来就留空，不补 60 分钟', () async {
      expect(classify('明天参加体测').durationMinutes, isNull);
      expect(classify('明天参加体测，大约两小时').durationMinutes, 120);
    });

    test('名称去掉【】与「说话人：」前缀', () async {
      expect(
        classify('原文', summary: '【教务通知】关于第 10 周课程调整的说明').title,
        '关于第 10 周课程调整的说明',
      );
    });
  });
}
