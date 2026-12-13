import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/ai_takeover/domain/auto_takeover_gate.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

void main() {
  final now = DateTime(2026, 12, 7, 9);
  bool allowed(
    String text,
    ArrangementType type, {
    String? title,
    String? group,
  }) {
    final msg = Arrangement(
      id: 'id',
      messageId: 'id',
      originalText: text,
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
      receivedAt: now,
      origin: MessageOrigin(groupName: group),
    );
    return AutoTakeoverGate.allows(
      msg,
      AiDraft(
        messageId: 'id',
        type: type,
        confidence: 0.92,
        title: title ?? text,
        reason: 'test',
      ),
      now,
    );
  }

  test('明确任务与考试可自动创建', () {
    expect(allowed('请于12月10日前提交实验报告', ArrangementType.task), isTrue);
    expect(allowed('高等数学考试12月20日举行', ArrangementType.exam), isTrue);
  });
  test('否定、过去、问题、缺少对象不自动创建', () {
    for (final text in [
      '不要提交实验报告',
      '不需要交作业',
      '请不要在周五提交报告',
      '作业已经完成',
      '实验报告已经提交',
      '明天要提交作业吗？',
      '暂定周五提交实验报告',
      '实验报告待定周五提交',
      '实验报告提交地点调到博1C501',
      '实验报告提交地点改到博1C501',
      '请完成',
    ]) {
      expect(allowed(text, ArrangementType.task), isFalse, reason: text);
    }
  });
  test('具体提醒、课程和活动可创建，时间可以未设置', () {
    expect(allowed('记得明天带电脑', ArrangementType.task), isTrue);
    expect(allowed('昨天通知，明天交作业', ArrangementType.task), isTrue);
    expect(allowed('周六组织校园开放日', ArrangementType.personal), isTrue);
    expect(allowed('帮我带一份实验报告', ArrangementType.task), isTrue);
    expect(allowed('晚自习结束后先不要走，确定生活会时间', ArrangementType.task), isTrue);
    expect(allowed('下周有英语四级考试', ArrangementType.exam), isTrue);
    expect(
      allowed('英语四六级已开始试音，大家可以用自己的调频耳机进行试音', ArrangementType.task),
      isTrue,
    );
    expect(allowed('明天早上八点上高数课', ArrangementType.personal), isTrue);
    expect(allowed('明天晚上七点有联欢晚会', ArrangementType.personal), isTrue);
    expect(allowed('班级近期将组织一次生活会', ArrangementType.personal), isTrue);
    expect(allowed('今年元旦长跑活动是校级活动，请大家积极参与', ArrangementType.personal), isTrue);
    expect(allowed('可能下周有个活动', ArrangementType.personal), isFalse);
    expect(allowed('昨天的晚会真好看', ArrangementType.personal), isFalse);
    expect(allowed('明天的课程调到博1C501', ArrangementType.personal), isFalse);
  });
  test('考试闲聊、准备事项、未知时间及冲突时间不自动创建考试', () {
    for (final text in [
      '考试辛苦了',
      '考试加油',
      '期末考试很难',
      '四级模拟考准考证记得打印，考场在教三楼',
      '高数考试将在12月10日或12月12日举行',
      '明天考试可能会延期',
      '12月20日考试已取消',
      '考试从12月20日调整至12月21日',
    ]) {
      expect(allowed(text, ArrangementType.exam), isFalse, reason: text);
    }
  });
  test('摘要是群名或缺乏原文依据时不自动创建', () {
    expect(
      allowed('请提交实验报告', ArrangementType.task, title: '高数群', group: '高数群'),
      isFalse,
    );
    expect(
      allowed('请提交实验报告', ArrangementType.task, title: '提交课程设计报告'),
      isFalse,
    );
  });
}
