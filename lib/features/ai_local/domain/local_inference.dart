import 'dart:io';

/// 一轮对话消息。角色沿用 llama.cpp 模板约定的 `system` / `user` / `assistant`。
class ChatTurn {
  const ChatTurn(this.role, this.content);

  const ChatTurn.system(this.content) : role = 'system';
  const ChatTurn.user(this.content) : role = 'user';
  const ChatTurn.assistant(this.content) : role = 'assistant';

  final String role;
  final String content;

  Map<String, Object?> toJson() => <String, Object?>{
    'role': role,
    'content': content,
  };
}

/// 一次生成请求的参数。
///
/// [grammar] 传 GBNF 文本时，输出被约束成该语法的产语言；为 null 则是自由生成。
/// **这不是"保证输出合法"**：语法只管形状，字段语义仍然要由程序校验。
class GenerateOptions {
  const GenerateOptions({
    this.grammar,
    this.maxTokens = 512,
    this.temperature = 0.0,
    this.thinking = false,
    this.stream = true,
  });

  final String? grammar;
  final int maxTokens;
  final double temperature;
  final bool stream;

  /// 是否开启模型的思考模式。**注意：当前原生链路并不支持这个开关。**
  ///
  /// 这个字段会进 [toJson]，但平台实现 `PlatformLocalEngine.generate()` 没有
  /// 把它传给 MethodChannel；即使传了，本机固定的 llama.cpp 版本的
  /// `llama_chat_apply_template` 签名里也没有 `enable_thinking` 参数，内置模板
  /// 更没有 Qwen3 的思考开关分支。Kotlin 侧的 ThinkTagStripper 只过滤已生成的
  /// 思考文本，不能减少生成这些 token 的计算。是否实际生成思考内容还取决于
  /// 模板、模型和输出语法，不能单凭这个字段或过滤器判断。
  ///
  /// 保留字段是为了兼容调用方，不能把它当成"已关闭思考"。
  final bool thinking;

  Map<String, Object?> toJson() => <String, Object?>{
    if (grammar != null) 'grammar': grammar,
    'maxTokens': maxTokens,
    'temperature': temperature,
    'thinking': thinking,
  };
}

/// 生成结果。
class GenerateResult {
  const GenerateResult({
    required this.text,
    required this.stopped,
    required this.promptTokens,
    required this.completionTokens,
    required this.millis,
    this.error,
  });

  const GenerateResult.failure(this.text)
    : stopped = false,
      promptTokens = 0,
      completionTokens = 0,
      millis = 0,
      error = text;

  /// 模型吐出的原始文本。可能为空、可能被截断、可能格式合法但内容错。
  final String text;

  /// 是否被用户主动停止（此时 [text] 是不完整的）。
  final bool stopped;

  final int promptTokens;
  final int completionTokens;
  final int millis;

  /// 非 null 表示这次调用本身失败（不是"模型答得不好"）。
  ///
  /// 与"文本为空"是两件事：空文本可能是模型正常地无话可说，
  /// 失败则是引擎没跑起来。界面必须分开处理。
  final String? error;

  bool get isEmpty => text.trim().isEmpty;

  bool get failed => error != null;
}

/// 引擎加载结果。
class EngineLoadResult {
  const EngineLoadResult.ok({required this.millis, this.contextLength = 0})
    : failure = null;

  const EngineLoadResult.failure(this.failure) : millis = 0, contextLength = 0;

  final String? failure;
  final int millis;
  final int contextLength;

  bool get success => failure == null;
}

/// 本地推理引擎接口。
///
/// 这一层存在的意义：**把"模型到底能不能跑"与"界面怎么显示"彻底分开**。
/// 界面只认这个接口给的状态，不允许自己推断"文件导进来了 = 可以用"。
///
/// 实现方（原生层）必须保证：
/// - 所有方法都不在 UI 线程上做重活；
/// - 加载失败要返回**可读的原因**（内存不足 / 架构不支持 / 文件损坏），
///   不能统一成一句"加载失败"；
/// - [unload] 之后内存要真的释放，不是只改一个状态位。
abstract class LocalInferenceEngine {
  /// 加载模型。调用方必须先确认文件通过格式检查，但**通过检查不等于能加载**。
  Future<EngineLoadResult> load(File model, {int contextLength = 4096});

  /// 生成。返回时 [GenerateResult.stopped] 为真表示被 [stopGeneration] 打断。
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  );

  /// 请求停止当前生成。没有生成在进行时是空操作。
  Future<void> stopGeneration();

  /// 卸载模型并释放内存。
  Future<void> unload();

  /// 引擎是否已加载可用。
  bool get isLoaded;

  /// 与原生层对一次账：返回**此刻**引擎是否真的加载着。
  ///
  /// 默认实现信任本地标志，但平台实现必须真的去问原生：Activity 销毁时
  /// 原生桥会把模型释放掉，Dart 侧的 [isLoaded] 不会自己变成 false。
  /// 界面/控制器拿旧状态去决定"能不能推理"，就会得到一次必然失败的调用。
  Future<bool> refreshStatus() async => isLoaded;

  /// 逐段接收模型吐出的文本（流式界面用）。传 null 取消订阅。
  ///
  /// 流式只影响"什么时候看得到字"，**不影响成败判断**：最终仍以
  /// [generate] 的返回值为准。
  void setTokenListener(void Function(String piece)? listener);
}
