import 'dart:convert';

import '../../ai_local/domain/local_inference.dart';
import '../../ai_cloud/data/cloud_inference_engine.dart';

/// The model makes a semantic decision; rules and source checks still gate writes.
class TakeoverModelResult {
  const TakeoverModelResult(this.decision, this.evidence);
  final String decision;
  final String evidence;
}

class TakeoverModelClassifier {
  TakeoverModelClassifier(this.engine, {this.shouldContinue});
  final LocalInferenceEngine engine;
  final bool Function()? shouldContinue;
  String? failureReason;

  static const String _grammar = '''
root ::= "{" ws "\\\"decision\\\"" ws ":" ws decision ws "," ws "\\\"evidence\\\"" ws ":" ws string ws "}"
decision ::= "\\\"task\\\"" | "\\\"exam\\\"" | "\\\"personal\\\"" | "\\\"none\\\"" | "\\\"uncertain\\\""
string ::= "\\\"" ([^"\\\\\\x00-\\x1F] | "\\\\" ["\\\\/bfnrt])* "\\\""
ws ::= [ \\t\\n\\r]*
''';

  Future<TakeoverModelResult?> classify(String body) async {
    failureReason = null;
    if (!engine.isLoaded || body.trim().isEmpty) {
      failureReason = '本地模型未加载或消息内容为空';
      return null;
    }
    final text = body.length > 1600 ? body.substring(0, 1600) : body;
    final turns = <ChatTurn>[
      const ChatTurn.system(
        '判断通知是否包含具体任务、考试、课程、活动或个人安排。任务用 task，参加考试用 exam，课程、活动或个人安排用 personal；考试准备使用 task。没有准确时间也可识别。闲聊、已完成、否定、疑问和猜测不可作为待办；调整、取消和信息不足用 uncertain。只输出 JSON，decision 为 task、exam、personal、none 或 uncertain；evidence 必须逐字引用原文中的具体事项，不得编造。',
      ),
      ChatTurn.user(text),
    ];
    for (var attempt = 0; attempt < 2; attempt++) {
      if (shouldContinue?.call() == false) return null;
      final result = await engine.generate(
        turns,
        const GenerateOptions(
          grammar: _grammar,
          maxTokens: 160,
          temperature: 0,
          stream: false,
        ),
      );
      if (result.failed || result.stopped || result.text.trim().isEmpty) {
        failureReason = result.failed && engine is CloudInferenceEngine
            ? result.error
            : '模型未能返回有效内容，请重试';
        return null;
      }
      try {
        final response = result.text
            .trim()
            .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
            .replaceFirst(RegExp(r'\s*```$'), '');
        final value = jsonDecode(response);
        if (value is! Map ||
            value['decision'] is! String ||
            value['evidence'] is! String) {
          failureReason = '模型结果缺少必要字段';
        } else {
          final decision = value['decision'] as String;
          final evidence = (value['evidence'] as String).trim();
          if (!<String>{
            'task',
            'exam',
            'personal',
            'none',
            'uncertain',
          }.contains(decision))
            failureReason = '模型结果类别不符合要求';
          else if ((decision == 'task' ||
                  decision == 'exam' ||
                  decision == 'personal') &&
              (evidence.runes.length < 2 || !text.contains(evidence)))
            failureReason = '模型提供的依据不在原文中';
          else
            return TakeoverModelResult(decision, evidence);
        }
      } on FormatException {
        failureReason = '模型结果不是有效的 JSON';
      }
      if (attempt == 0) {
        turns.add(
          const ChatTurn.system(
            '上次结果校验失败。请重新检查分类和原文依据，只返回包含 decision 与 evidence 的 JSON，evidence 必须逐字引用用户原文。',
          ),
        );
      }
    }
    return null;
  }
}
