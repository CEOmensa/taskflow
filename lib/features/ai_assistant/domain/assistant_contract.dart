import '../../../shared/models/arrangement_type.dart';
import 'dart:convert';

/// 模型被允许输出的三种动作。
///
/// **这是白名单**，不是"枚举所有见过的值"。解析到任何别的东西
/// （`delete`、`modify`、`none`、拼错的 `creat_task`）一律当不可用，
/// 交给调用方按"模型这次没答对"处理——绝不能猜它想干什么。
enum AssistantAction {
  /// 普通聊天，不写数据。
  chat,

  /// 用户明确要求建立一条任务。
  createTask,

  /// 信息不足，需要向用户追问。
  ask,
}

/// 一次模型输出。字段一律可为空——**缺字段不是错误，是信息**。
///
/// 解析出来的东西只能当"候选"。真正的执行判断在
/// `TaskIntentValidator` 里，模型说什么都不算数。
class AssistantModelOutput {
  const AssistantModelOutput({
    required this.action,
    this.taskText = '',
    this.timeText = '',
    this.reply = '',
    this.multi = false,
    this.itemType,
    this.error,
    this.raw = '',
  });

  /// 解析失败。此时 [action] 保持 [AssistantAction.chat]，但**不可采信**：
  /// 调用方必须先看 [error]。
  const AssistantModelOutput.unusable(this.error, this.raw)
      : action = AssistantAction.chat,
        taskText = '',
        timeText = '',
        reply = '',
        multi = false,
        itemType = null;

  final AssistantAction action;

  /// 要创建的事项。**必须能在用户原话里找到**，否则会被校验层否决。
  final String taskText;

  /// 原文的时间说法（`明天下午三点`）。模型负责"照抄"，不负责换算。
  final String timeText;

  /// 给用户看的一句话。创建成功时的文案**不由模型决定**，见校验层。
  final String reply;

  /// 这一句里是否包含多个独立事项。
  final bool multi;

  /// 模型判断的类型；缺失或 unknown 不能驱动自动创建。
  final ArrangementType? itemType;

  /// 非 null 表示这次输出不可用（不是 JSON / 字段类型不对 / 动作不在白名单）。
  final String? error;

  /// 原始输出，排错用。不展示给用户。
  final String raw;

  bool get usable => error == null;

  /// 解析模型输出。
  ///
  /// 宽松到什么程度、严格到什么程度：
  /// - 允许外面包一层 ```json 代码块（小模型很爱这么干）；
  /// - 允许前后有其它字符，取第一个 `{` 到最后一个 `}`；
  /// - **不允许**字段类型错误：`"multi": "false"` 这种字符串布尔值会被
  ///   判为不可用。让它过去的话，"false" 是真值判断陷阱，会静默走错分支。
  static AssistantModelOutput parse(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const AssistantModelOutput.unusable('模型没有输出内容', '');
    }

    String body = trimmed;
    final RegExp fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```');
    final RegExpMatch? fenced = fence.firstMatch(body);
    if (fenced != null) {
      body = fenced.group(1) ?? body;
    }

    final int start = body.indexOf('{');
    final int end = body.lastIndexOf('}');
    if (start < 0 || end <= start) {
      return AssistantModelOutput.unusable('输出里找不到 JSON 对象', trimmed);
    }
    body = body.substring(start, end + 1);

    Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      return AssistantModelOutput.unusable('JSON 解析失败：${error.message}', trimmed);
    }
    if (decoded is! Map<String, Object?>) {
      return AssistantModelOutput.unusable('输出的不是 JSON 对象', trimmed);
    }

    final Object? rawAction = decoded['action'];
    if (rawAction is! String) {
      return AssistantModelOutput.unusable('缺少 action 字段', trimmed);
    }
    final AssistantAction? action = _actionOf(rawAction);
    if (action == null) {
      return AssistantModelOutput.unusable('action 不在允许范围内：$rawAction', trimmed);
    }

    final String? typeError =
        _checkString(decoded, 'task_text') ?? _checkString(decoded, 'time_text') ??
            _checkString(decoded, 'reply');
    if (typeError != null) {
      return AssistantModelOutput.unusable(typeError, trimmed);
    }

    final Object? rawType = decoded['category'];
    if (rawType != null && rawType is! String) {
      return AssistantModelOutput.unusable('category 不是字符串', trimmed);
    }
    if (rawType != null && !const <String>{'task', 'personal', 'exam', 'unknown'}.contains(rawType)) {
      return AssistantModelOutput.unusable('category 不在允许范围内', trimmed);
    }

    final Object? rawMulti = decoded['multi'];
    if (rawMulti != null && rawMulti is! bool) {
      // 字符串 "false" 在这里会被拦下：放过去就等于把"没有多事项"读成"有"。
      return AssistantModelOutput.unusable('multi 不是布尔值', trimmed);
    }

    return AssistantModelOutput(
      action: action,
      taskText: (decoded['task_text'] as String? ?? '').trim(),
      timeText: (decoded['time_text'] as String? ?? '').trim(),
      reply: (decoded['reply'] as String? ?? '').trim(),
      multi: rawMulti as bool? ?? false,
      itemType: switch (rawType) {
        'task' => ArrangementType.task,
        'personal' => ArrangementType.personal,
        'exam' => ArrangementType.exam,
        _ => null,
      },
      raw: trimmed,
    );
  }

  static AssistantAction? _actionOf(String value) {
    switch (value.trim()) {
      case 'chat':
        return AssistantAction.chat;
      case 'create_task':
        return AssistantAction.createTask;
      case 'ask':
        return AssistantAction.ask;
      default:
        return null;
    }
  }

  /// 字段存在但不是字符串 → 报错。字段缺失（null）是允许的。
  static String? _checkString(Map<String, Object?> json, String key) {
    final Object? value = json[key];
    if (value == null) {
      return null;
    }
    if (value is String) {
      return null;
    }
    return '$key 不是字符串';
  }

  @override
  String toString() =>
      'AssistantModelOutput(action=${action.name}, task=$taskText, '
      'time=$timeText, multi=$multi, error=$error)';
}
