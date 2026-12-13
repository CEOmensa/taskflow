import '../data/task_commit_service.dart';
import 'task_intent_validator.dart';

/// 「这条回复最终显示什么」——**唯一实现**。
///
/// ## 为什么要单独一层
///
/// 规则只有一条，但很容易被写歪：
///
/// > 成功表述（"已添加""已保存"）**只能**出现在"写库真的成功"之后。
///
/// 这条规则以前散在页面里（`switch (outcome.status)`），测试只能另写一份
/// 推断——于是"页面说成功、测试以为失败"这种分叉没人发现。抽出来之后，
/// 页面和测试走同一个函数，规则被钉在一个地方。
///
/// 注意：创建成功时用 [AssistantDecision.text]，那是校验层**在写库之前**
/// 就拼好的「已添加到清单：…」。它不算谎话，因为走到这里的前提是
/// `outcome.status == created`——库里确实多了一条。保存失败时一律换成
/// 失败文案，绝不沿用那一句。
class AssistantReplyText {
  const AssistantReplyText._();

  static String resolve({
    required AssistantDecision decision,
    TaskCommitOutcome? outcome,
  }) {
    if (!decision.canCreate) {
      // 没有要执行的动作：文案由校验层决定（它已经清洗过假成功）。
      return decision.text;
    }
    final TaskCommitOutcome? result = outcome;
    if (result == null) {
      return '正在保存这一条，请稍等一下。';
    }
    switch (result.status) {
      case TaskCommitStatus.created:
        final type = decision.itemType;
        return type == null ? decision.text : '${decision.text}（类型：${type.label}）';
      case TaskCommitStatus.duplicate:
        // 之前已经写过（连点、界面重试）：说"加过了"，不说"又加了一条"。
        return result.message;
      case TaskCommitStatus.busy:
        return '正在保存这一条，请稍等一下。';
      case TaskCommitStatus.failed:
        // 写库真的失败了。**不能说"已添加"**，也不给"查看"入口。
        return '没能写进清单：${result.message}';
    }
  }
}
