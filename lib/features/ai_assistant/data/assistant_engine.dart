import '../../../shared/models/task_item.dart';
import '../../../shared/models/arrangement_type.dart';
import '../../ai_local/domain/local_inference.dart';
import '../domain/assistant_contract.dart';
import '../domain/task_intent_validator.dart';
import '../mock/ai_mock_data.dart';

/// 助手回复的产出方。
///
/// 抽出接口是为了两件事：
/// 1. 没有模型时页面仍然能用（走演示规则），但**界面必须标明来源**；
/// 2. 页面测试可以塞假实现，覆盖"推理失败 / 输出不可解析 / 被停止"这些
///    真机上很难稳定复现的分支。
///
/// 不管哪个实现，返回的都是**[AssistantDecision] 而不是文本**：
/// 校验必须在文本进入界面之前完成，页面没有机会拿到未经校验的模型输出。
abstract class AssistantReplyEngine {
  /// 回复来源的展示名，直接显示在页头与页脚。
  String get label;

  /// 是否真的在用本地模型。演示引擎为 false。
  bool get isLocalModel;

  /// 上一次调用的原始错误（引擎层面，不是"模型答得不好"）。
  String? get lastError;

  /// 普通对话 / 创建任务路径。
  ///
  /// [previousAssistantReplies] 最多只带最近一条，且由调用方截断长度——
  /// 小模型的上下文很窄，把整段历史灌进去只会挤掉规则本身。
  Future<AssistantDecision> respond({
    required String userText,
    required List<String> previousUserTurns,
    required DateTime now,
    List<String> previousAssistantReplies = const <String>[],
    String planningFacts = '',
    String planningFallback = '',
  });

  /// 查询路径的「模型建议」。
  ///
  /// 事实由程序算好并通过 [QuerySuggestionRequest.facts] 传入；模型只补一句
  /// 建议。它拿不到写库能力，返回的文本也不会被当成事实。
  Future<QuerySuggestion> suggestForQuery(QuerySuggestionRequest request);

  /// 请求停止当前生成。
  Future<void> stop();
}

/// 一次查询给模型的输入。
///
/// 只放回答这条问题所需的字段：意图名 + 程序算出的紧凑事实 + 用户原话。
/// 不传聊天历史、不传个人资料。
class QuerySuggestionRequest {
  const QuerySuggestionRequest({
    required this.userText,
    required this.intentLabel,
    required this.facts,
  });

  final String userText;
  final String intentLabel;

  /// 程序算出的紧凑事实（已格式化、已截断）。
  final String facts;
}

/// 模型对一次查询给出的建议。
///
/// [text] 为 null 表示这次没有可用建议，[reason] 说明原因码，页面据此决定
/// 那句「模型建议未生成」的诚实说明。**查询结果本身永远照常展示**。
class QuerySuggestion {
  const QuerySuggestion.available(String this.text) : reason = null;

  const QuerySuggestion.none(this.reason) : text = null;

  final String? text;
  final String? reason;

  bool get available => text != null && text!.trim().isNotEmpty;
}

/// 预设规则引擎：没有本地模型时使用。
///
/// **它永远不会创建任务**——演示规则没有能力判断"该不该建"，
/// 让它建就等于把关键词匹配的结果写进用户的清单。
class DemoAssistantReplyEngine implements AssistantReplyEngine {
  DemoAssistantReplyEngine({required this.tasksProvider});

  /// 让演示回复能引用到现有清单（与改造前行为一致）。
  final List<TaskItem> Function() tasksProvider;

  @override
  String get label => '预设规则 · 演示';

  @override
  bool get isLocalModel => false;

  @override
  String? get lastError => null;

  @override
  Future<AssistantDecision> respond({
    required String userText,
    required List<String> previousUserTurns,
    required DateTime now,
    List<String> previousAssistantReplies = const <String>[],
    String planningFacts = '',
    String planningFallback = '',
  }) async {
    final AiReply reply = AiMockData.reply(
      input: userText,
      now: now,
      tasks: tasksProvider(),
    );
    return AssistantDecision.chat(reply.text);
  }

  /// 演示模式没有模型，也就不存在「模型建议」。
  ///
  /// 页面在模型不可用时根本不会走到这里；即便走到，也只能如实说没有建议，
  /// 不能拿固定文案冒充模型输出。
  @override
  Future<QuerySuggestion> suggestForQuery(
    QuerySuggestionRequest request,
  ) async => const QuerySuggestion.none('demo_mode');

  @override
  Future<void> stop() async {}
}

/// 本地模型引擎：推理 → 解析 → 校验，一步都不能省。
class LocalAssistantReplyEngine implements AssistantReplyEngine {
  LocalAssistantReplyEngine({
    required LocalInferenceEngine engine,
    this.cloud = false,
    TaskIntentValidator validator = const TaskIntentValidator(),
  }) : _engine = engine,
       _validator = validator;

  final LocalInferenceEngine _engine;
  final bool cloud;
  final TaskIntentValidator _validator;

  String? _lastError;

  @override
  String get label => cloud ? '云端模型' : '本地模型';

  @override
  bool get isLocalModel => true;

  @override
  String? get lastError => _lastError;

  /// 生成预算。
  ///
  /// 0.8B 在这台真机上生成一段带思考的 JSON 要约 200 秒，而创建任务路径有
  /// 30 秒硬上限，等不到那么长。降预算能少算一些 token；但 Qwen3.5 的思考
  /// 关不掉（见 [GenerateOptions.thinking] 的说明），给太小会被思考段吃光、
  /// 过滤后正文为空——实测 2B 用 24 个 token 时 24 个全花在 think 里。
  /// 256 是「尽量短」与「还能吐出一段 JSON」之间的折中；配合 30 秒超时与
  /// 严格校验，宁可如实说没创建，也不吐半截就宣称成功。
  static const int maxTokens = 256;

  /// 查询建议的预算。它只需要一句 60 字以内的话，给小一点更快。
  static const int maxSuggestionTokens = 96;

  /// 建议正文的长度上限（字符）。超出就截断——一串没完没了的复述
  /// 比没有建议更糟。
  static const int maxSuggestionChars = 120;

  @override
  Future<AssistantDecision> respond({
    required String userText,
    required List<String> previousUserTurns,
    required DateTime now,
    List<String> previousAssistantReplies = const <String>[],
    String planningFacts = '',
    String planningFallback = '',
  }) async {
    _lastError = null;
    if (!_engine.isLoaded) {
      _lastError = '本地模型还没有加载';
      return AssistantDecision.unusable(
        '本地模型还没有加载，先在「AI 模型管理」里导入并加载一个模型。',
        reason: 'engine_not_loaded',
      );
    }

    if (planningFacts.isNotEmpty) {
      final suggestion = await suggestForQuery(
        QuerySuggestionRequest(
          userText: userText,
          intentLabel: '日程规划',
          facts: planningFacts,
        ),
      );
      if (suggestion.available) return AssistantDecision.chat(suggestion.text!);
      if (planningFallback.isNotEmpty && suggestion.reason != 'stopped') {
        return AssistantDecision.chat(
          '模型这次没有生成可用建议。以下顺序由程序根据已登记事项给出：\n$planningFallback',
        );
      }
      return AssistantDecision.unusable(
        '这次没有生成可用的规划建议，请换一种说法再试。',
        reason: suggestion.reason ?? 'unusable',
      );
    }

    final GenerateResult result = await _engine.generate(
      buildAssistantMessages(
        userText: userText,
        previousUserTurns: previousUserTurns,
        previousAssistantReplies: previousAssistantReplies,
        planningFacts: planningFacts,
      ),
      const GenerateOptions(
        grammar: assistantCreationGrammar,
        maxTokens: maxTokens,
        temperature: 0,
      ),
    );

    if (result.failed) {
      _lastError = result.error;
      return AssistantDecision.unusable(
        '${cloud ? '云端请求' : '本地推理'}没跑起来：${result.error}',
        reason: 'engine_failed',
      );
    }
    if (result.stopped) {
      return const AssistantDecision.unusable('已停止生成。', reason: 'stopped');
    }
    if (result.isEmpty) {
      return const AssistantDecision.unusable(
        '模型这次没有输出内容，请再说一次。',
        reason: 'empty_output',
      );
    }

    // 仅当上一轮明确询问时间、本轮只是时间时，把上一句事项与补充放在
    // 同一轮依据里；其他情况下不能借历史消息替用户补事项。
    final bool timeFollowUp =
        previousUserTurns.isNotEmpty &&
        previousAssistantReplies.isNotEmpty &&
        RegExp(r'时间|几点|什么时候|哪天').hasMatch(previousAssistantReplies.last) &&
        RegExp(
          r'^(今天|明天|后天)?(上午|下午|晚上|中午|早上)?[0-9一二三四五六七八九十两]{1,3}[点时](半|[0-9一二三四五六七八九十]{1,2}分?)?$',
        ).hasMatch(userText.replaceAll(RegExp(r'\s+'), ''));
    final bool typeFollowUp =
        previousUserTurns.isNotEmpty &&
        previousAssistantReplies.isNotEmpty &&
        previousAssistantReplies.last.contains('任务、个人安排还是考试') &&
        const <String>{'任务', '个人安排', '考试'}.contains(userText.trim());
    final bool usePrevious = timeFollowUp || typeFollowUp;
    var decision = evaluateModelText(
      raw: result.text,
      userText: usePrevious ? '${previousUserTurns.last}，$userText' : userText,
      previousUserTurns: usePrevious
          ? previousUserTurns.sublist(0, previousUserTurns.length - 1)
          : previousUserTurns,
      now: now,
    );
    if (decision.canCreate && typeFollowUp) {
      final chosen = switch (userText.trim()) {
        '任务' => ArrangementType.task,
        '个人安排' => ArrangementType.personal,
        _ => ArrangementType.exam,
      };
      decision = AssistantDecision(
        kind: decision.kind,
        text: decision.text,
        taskTitle: decision.taskTitle,
        itemType: chosen,
        dueAt: decision.dueAt,
        dueHasTime: decision.dueHasTime,
        reason: decision.reason,
        note: decision.note,
      );
    }
    if (decision.canCreate && decision.itemType == null) {
      return const AssistantDecision.ask(
        '这件事应该记为任务、个人安排还是考试？',
        reason: 'category_unclear',
      );
    }
    return decision;
  }

  /// 解析 + 校验，抽出来是为了能单独测"模型输出什么样会被拦"。
  AssistantDecision evaluateModelText({
    required String raw,
    required String userText,
    required List<String> previousUserTurns,
    required DateTime now,
  }) {
    final AssistantModelOutput output = AssistantModelOutput.parse(raw);
    return _validator.evaluate(
      userText: userText,
      previousUserTurns: previousUserTurns,
      output: output,
      now: now,
    );
  }

  /// 查询路径：只要一句建议，**不要任何动作**。
  ///
  /// 这里刻意只接受 `action == chat`：
  /// - 模型若给了 `create_task`，说明它把查询当成了记录请求——这句建议直接丢；
  /// - 模型若说"已为你整理好"，那是谎话（程序一个字节都没写），也丢掉。
  ///
  /// 无论哪种情况，页面都会照常展示程序算出的查询结果。
  @override
  Future<QuerySuggestion> suggestForQuery(
    QuerySuggestionRequest request,
  ) async {
    _lastError = null;
    if (!_engine.isLoaded) {
      _lastError = '本地模型还没有加载';
      return const QuerySuggestion.none('engine_not_loaded');
    }
    final GenerateResult result = await _engine.generate(
      buildQuerySuggestionMessages(request),
      const GenerateOptions(
        grammar: assistantJsonGrammar,
        maxTokens: maxSuggestionTokens,
        temperature: 0,
      ),
    );
    if (result.failed) {
      _lastError = result.error;
      return const QuerySuggestion.none('engine_failed');
    }
    if (result.stopped) {
      return const QuerySuggestion.none('stopped');
    }
    if (result.isEmpty) {
      return const QuerySuggestion.none('empty_output');
    }
    final AssistantModelOutput output = AssistantModelOutput.parse(result.text);
    if (!output.usable) {
      return const QuerySuggestion.none('unusable');
    }
    if (output.action != AssistantAction.chat) {
      return const QuerySuggestion.none('bad_action');
    }
    final String reply = output.reply.trim();
    if (reply.isEmpty) {
      return const QuerySuggestion.none('empty_reply');
    }
    if (TaskIntentValidator.containsWriteClaimInAdvice(reply)) {
      return const QuerySuggestion.none('false_claim');
    }
    final String clipped = reply.length > maxSuggestionChars
        ? '${reply.substring(0, maxSuggestionChars)}…'
        : reply;
    return QuerySuggestion.available(clipped);
  }

  @override
  Future<void> stop() => _engine.stopGeneration();
}

/// 组装给模型的输入。
///
/// 历史用户话语放进 system 段而不是做成多个 user 轮次：连续两条 user 消息
/// 在部分 chat template 里会被拼成一条，模型会以为自己在被追问两次。
///
/// **不把当前时间写进提示词**。实测过：只要提示词里出现时间戳，小模型就会
/// 把它抄进 `time_text`，于是"明天下午三点"变成"2026-12-04 09:00"，
/// 原文依据校验必然失败。时间换算交给 `DueParser`，模型只负责照抄。
///
/// 多轮上下文**有上限**：用户话语最多 4 句、每句 60 字；助手上一轮回答
/// 最多 1 条、120 字。上下文不是越多越好——0.8B 的窗口装不下整段会话，
/// 挤掉规则之后它就开始乱填字段。
List<ChatTurn> buildAssistantMessages({
  required String userText,
  required List<String> previousUserTurns,
  List<String> previousAssistantReplies = const <String>[],
  String planningFacts = '',
}) {
  final StringBuffer system = StringBuffer(kAssistantRules);
  if (planningFacts.isNotEmpty) {
    system.writeln();
    system.writeln('【程序查询的日程事实，仅供规划】');
    system.writeln(planningFacts);
    system.writeln('只可使用这里给出的事实；没有空闲时间和任务耗时数据，不能编造。规划只是建议，不能声称已保存。');
  }
  final List<String> turns = previousUserTurns.length > 4
      ? previousUserTurns.sublist(previousUserTurns.length - 4)
      : previousUserTurns;
  if (turns.isNotEmpty) {
    system.writeln();
    system.writeln('【之前的对话，仅供理解指代，不要重复处理】');
    for (final String turn in turns) {
      system.writeln('用户：${_clip(turn, 60)}');
    }
  }
  if (previousAssistantReplies.isNotEmpty) {
    final String last = previousAssistantReplies.last;
    system.writeln();
    system.writeln('【你上一轮的回答，遇到追问时作为依据】');
    system.writeln(_clip(last, 120));
  }
  return <ChatTurn>[
    ChatTurn.system(system.toString().trim()),
    ChatTurn.user(userText),
  ];
}

/// 组装查询建议的输入。
///
/// 事实全部来自程序，模型只能在此基础上写一句建议。
List<ChatTurn> buildQuerySuggestionMessages(QuerySuggestionRequest request) {
  final StringBuffer system = StringBuffer(kQuerySuggestionRules);
  system
    ..writeln()
    ..writeln('【程序算出的情况】')
    ..writeln('意图：${request.intentLabel}')
    ..write(request.facts.trim());
  return <ChatTurn>[
    ChatTurn.system(system.toString().trim()),
    ChatTurn.user(request.userText),
  ];
}

String _clip(String value, int max) {
  final String text = value.trim();
  return text.length <= max ? text : '${text.substring(0, max)}…';
}

const String kAssistantRules = '''
你是手机待办应用里的助手。只输出一个 JSON 对象，不要解释，不要代码块。

字段：
action: "chat" 或 "create_task" 或 "ask"
task_text: 要办的具体事项，只写事项本身，必须从用户原话里原样摘出；不创建任务时写 ""
time_text: 用户原话里的时间说法，原样抄下来，例如"明天下午三点"；没有就写 ""
category: 事项类型：task（要完成的任务），personal（会面、活动等有开始时间的个人安排），exam（参加考试、测验或答辩），unknown（不确定）；不是创建事项时用 unknown
multi: 这一句里是否有多个互不相关的事项，true 或 false
reply: 给用户看的一句话

规则：
1. 用户说出了一件要办的事，并让你记下来，action 就是 create_task。带"提醒我""到点提醒""记得""别忘了"的说法都算记下来，例如"明天下午三点提醒我交实验报告""帮我记一下周五交表"。只有寒暄、提问、让你分析时才是 chat。
1b. 平铺直叙地说一件具体要做的事，可以记下来：
    "明天下午三点开会""周五交表""明天下午三点我有一场数学考试"都是 create_task。
    用户问建议、复习计划或聊天时用 chat；只是给建议，不要声称已经创建或修改。
    前面已经聊过几件事也不影响：这一句说了要做什么，就还是 create_task。
2. 缺什么问什么，一次只问一项：
   - 没说清要做什么（"帮我记个事""提醒我一下""明天下午三点"），action 用 ask，
     只问要做什么，**不要先问时间**——连事项都还没有，问时间没有意义；
   - 事项有了、时间不清楚（例如只说了"三点"没说上午下午），action 用 ask，问清时间；
   - 用户明确说"不用设时间""没有具体时间"，就按"没有时间"记，不要追问时间。
3. 不要换算时间，不要补用户没说过的时间，不要写日期数字。
4. task_text 和 time_text 必须是用户原话里的连续片段，一个字都不要改。
4b. **task_text 只写事项，不要把时间抄进去**。"明天下午三点开会"要拆成
    task_text="开会"、time_text="明天下午三点"，不能把整句都塞进 task_text。
5. 不要声称已经完成了任何操作。
6. 不要因为字数少就否定一件事："交表""开会""取快递"都是有效事项。
7. 按整句话含义判断 category：参加考试是 exam；复习考试、报名考试是 task；开会和体检是 personal。不能确定类型就用 unknown。

例子（只学格式，不要照抄内容）：
用户：周五下午两点提醒我交周报
{"action":"create_task","task_text":"交周报","time_text":"周五下午两点","category":"task","multi":false,"reply":"好，我按这个时间记下来。"}
用户：明天下午三点开会
{"action":"create_task","task_text":"开会","time_text":"明天下午三点","category":"personal","multi":false,"reply":"好，我按这个时间记下来。"}
用户：帮我加个任务
{"action":"ask","task_text":"","time_text":"","category":"unknown","multi":false,"reply":"要加什么事？大概什么时候做？"}
用户：你好
{"action":"chat","task_text":"","time_text":"","category":"unknown","multi":false,"reply":"在的，需要记点什么吗？"}
''';

/// 查询建议的提示词。
///
/// 与 [kAssistantRules] 完全分开：那份提示词的核心是「把话变成一条待办」，
/// 用它处理查询，模型十有八九会给出 `create_task` 或者反问"要记什么"。
const String kQuerySuggestionRules = '''
你是手机待办应用里的助手。用户这次问的是一次查询：程序已经从他的本机数据里
查出结果，并会原样展示给他。你只负责补一句建议。

只输出一个 JSON 对象，不要解释，不要代码块。字段：
action: 固定写 "chat"
task_text: 固定写 ""
time_text: 固定写 ""
multi: false
reply: 一到两句中文建议，60 字以内

规则：
1. 只能引用【程序算出的情况】里出现的事实。里面没有的任务、时间、数字，一律不许写。
2. 不许写"已添加""已修改""已删除""已完成""已排好"这类话——你没有写入能力，程序也没有执行任何写入。
3. 不要编造具体时间段（例如"晚上七点到八点"）：应用没有空闲时段数据。
4. 数据不足时直接说看不出来，不要下"效率高 / 低"的结论。
5. 不要复述全部数字，只给一句可执行的建议。
''';

/// 约束输出形状的 GBNF。
///
/// 只保证"是个带这五个字段的 JSON"，**不保证内容对**：`action` 之外的
/// 字段仍是自由字符串，仍然要过 `TaskIntentValidator`。
///
/// 形态上是 `{"action": "...", "task_text": "...", "time_text": "...",
/// "multi": true/false, "reply": "..."}`，键的顺序固定在语法里，
/// 这样模型不必猜该先写哪个。
const String assistantJsonGrammar = r'''
root ::= "{" ws "\"action\"" ws ":" ws action ws "," ws "\"task_text\"" ws ":" ws str ws "," ws "\"time_text\"" ws ":" ws str ws "," ws "\"multi\"" ws ":" ws bool ws "," ws "\"reply\"" ws ":" ws str ws "}"
action ::= "\"chat\"" | "\"create_task\"" | "\"ask\""
bool ::= "true" | "false"
str ::= "\"" strchar* "\""
strchar ::= [^"\\] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F])
ws ::= [ \t\n\r]*
''';

/// 创建路径要求模型给出类型；查询建议继续使用原有语法。
const String assistantCreationGrammar = r'''
root ::= "{" ws "\"action\"" ws ":" ws action ws "," ws "\"task_text\"" ws ":" ws str ws "," ws "\"time_text\"" ws ":" ws str ws "," ws "\"category\"" ws ":" ws category ws "," ws "\"multi\"" ws ":" ws bool ws "," ws "\"reply\"" ws ":" ws str ws "}"
action ::= "\"chat\"" | "\"create_task\"" | "\"ask\""
category ::= "\"task\"" | "\"personal\"" | "\"exam\"" | "\"unknown\""
bool ::= "true" | "false"
str ::= "\"" strchar* "\""
strchar ::= [^"\\] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F] [0-9a-fA-F])
ws ::= [ \t\n\r]*
''';
