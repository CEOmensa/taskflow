import '../../../shared/models/arrangement.dart';

/// Conservative eligibility for automatic creation. Classification scores alone
/// are not probabilities and do not prove that a message requires action.
class AutoTakeoverGate {
  static final RegExp _uncertain = RegExp(
    r'[?？]|可能|也许|或许|暂定|待定|不确定|调到|改到|换到|更改|调整|是否|是不是|会不会|吗(?:\s|$)|(?:不要|不用|无需|不需要|禁止|暂停)(?:再|在.{0,10})?(?:交|提交|上传|参加|完成|报名)|(?:已|已经)(?:提交|完成|交了|参加|报名)|(?:作业|报告|任务)(?:已|已经)(?:提交|完成|交了)|考试(?:已经|已)?结束|考试辛苦|考试加油|考完了|取消|延期|改期|推迟|提前至|调整至',
  );
  static final RegExp _examPreparation = RegExp(r'打印|领取|报名|缴费|查询成绩|查看成绩');

  static bool allows(Arrangement message, AiDraftLike draft, DateTime now) {
    return rejectionReason(message, draft, now) == null;
  }

  static String? rejectionReason(
    Arrangement message,
    AiDraftLike draft,
    DateTime now,
  ) {
    final body = message.originalText.trim();
    if (body.isEmpty || draft.title.trim().isEmpty) return '消息内容或标题为空';
    if (_uncertain.hasMatch(body)) return '原文含疑问、不确定、已完成或变更信息';
    final title = draft.title.trim();
    if (title == message.origin?.groupName?.trim() ||
        title == message.origin?.sender?.trim() ||
        !body.contains(title))
      return '标题缺少原文依据或与发送人、群名相同';
    if (RegExp(r'昨天|前天|上周|去年').hasMatch(body) &&
        !RegExp(r'今天|今晚|明天|明晚|后天|本周|下周|周[一二三四五六日天]|\d{1,2}月\d').hasMatch(body))
      return '事项时间可能已经过去';
    if (RegExp(r'(?:\d{1,2}\s*月\s*\d{1,2}日?).{0,10}(?:或|或者).{0,10}\d{1,2}\s*月')
        .hasMatch(body))
      return '原文包含冲突的日期';
    if (RegExp(r'^(?:请|务必|需要|记得)?(?:完成|提交|参加|报名|处理|准备)[。！!\s]*$')
        .hasMatch(body))
      return '事项内容不足，无法确定要做什么';
    if (draft.type == ArrangementType.task) return null;
    if (draft.type == ArrangementType.exam)
      return _examPreparation.hasMatch(body) ||
              RegExp(r'考试.{0,8}(?:很难|好难|太难)').hasMatch(body)
          ? '考试准备或评价需要确认具体类型'
          : null;
    if (draft.type == ArrangementType.personal) return null;
    return '无法确定事项类型';
  }
}

/// Narrow interface so the gate is independent of the state store.
abstract class AiDraftLike {
  ArrangementType? get type;
  String get title;
}
