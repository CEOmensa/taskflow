import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/local_inference.dart';

/// 平台本地推理引擎：走 `cn.edu.cumt.taskflow/local-llm` 通道。
///
/// ## 这一层只做翻译，不做判断
///
/// 原生层返回的是**返回码 + 计时 + token 计数**，这里把它们翻成领域对象，
/// 不额外推断"大概能用"。特别是：`load` 只有在原生层给出非 0 句柄之后
/// 才把 [isLoaded] 置真——文件存在、GGUF 头合法，都不在这一层考虑。
///
/// ## 流式与最终结果的关系
///
/// 原生层在生成过程中会反向调用本通道的 `token` 方法。这些片段只用于
/// 让界面"边生成边显示"，**成败以 [generate] 的返回为准**：中途停止时
/// 已经显示出去的文字是不完整的，调用方必须看 [GenerateResult.stopped]。
class PlatformLocalEngine implements LocalInferenceEngine {
  PlatformLocalEngine({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_onPlatformCall);
  }

  static const String channelName = 'cn.edu.cumt.taskflow/local-llm';

  /// 与 `llama_jni.cpp` 的 `GenStatus` 一一对应。
  static const int statusOk = 0;
  static const int statusStopped = 1;
  static const int statusNotLoaded = -1;
  static const int statusBusy = -2;
  static const int statusTokenizeFailed = -3;
  static const int statusPromptTooLong = -4;
  static const int statusDecodeFailed = -5;
  static const int statusGrammarFailed = -6;
  static const int statusInternal = -7;

  final MethodChannel _channel;

  bool _loaded = false;
  int _contextLength = 0;
  void Function(String piece)? _listener;

  @override
  bool get isLoaded => _loaded;

  /// 原生层实际生效的上下文长度（加载后才有意义）。
  int get contextLength => _contextLength;

  @override
  void setTokenListener(void Function(String piece)? listener) {
    _listener = listener;
  }

  Future<Object?> _onPlatformCall(MethodCall call) async {
    if (call.method == 'token') {
      final Object? args = call.arguments;
      if (args is Map) {
        final Object? piece = args['piece'];
        if (piece is String && piece.isNotEmpty) {
          _listener?.call(piece);
        }
      }
    }
    return null;
  }

  @override
  Future<EngineLoadResult> load(File model, {int contextLength = 4096}) async {
    if (_loaded) {
      // 换模型前必须先把旧的吐出来：两个引擎同时驻留会把内存翻倍，
      // 在 2.5 GB 的模拟器上直接就是 OOM。
      await unload();
    }
    try {
      final Map<Object?, Object?>? result = await _channel
          .invokeMethod<Map<Object?, Object?>>('load', <String, Object?>{
            'path': model.path,
            'contextLength': contextLength,
          });
      if (result == null) {
        _loaded = false;
        return const EngineLoadResult.failure('原生层没有返回加载结果');
      }
      if (result['ok'] != true) {
        _loaded = false;
        return EngineLoadResult.failure(_text(result['error']) ?? '模型加载失败');
      }
      _loaded = true;
      _contextLength = (result['contextLength'] as num?)?.toInt() ?? 0;
      return EngineLoadResult.ok(
        millis: (result['millis'] as num?)?.toInt() ?? 0,
        contextLength: _contextLength,
      );
    } on MissingPluginException {
      _loaded = false;
      return const EngineLoadResult.failure('这台设备上没有本地推理引擎（当前平台不支持，或安装包缺少原生库）');
    } on PlatformException catch (error) {
      _loaded = false;
      return EngineLoadResult.failure(
        _text(error.message) ?? '模型加载失败（${error.code}）',
      );
    }
  }

  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    if (!_loaded) {
      return const GenerateResult.failure('引擎还没加载，不能生成');
    }
    try {
      final Map<Object?, Object?>? result = await _channel
          .invokeMethod<Map<Object?, Object?>>('generate', <String, Object?>{
            'messages': messages.map((ChatTurn t) => t.toJson()).toList(),
            'maxTokens': options.maxTokens,
            'temperature': options.temperature,
            'grammar': options.grammar,
            'stream': options.stream,
          });
      if (result == null) {
        return const GenerateResult.failure('原生层没有返回生成结果');
      }
      final int status = (result['status'] as num?)?.toInt() ?? statusInternal;
      final String text = _text(result['text']) ?? '';
      if (status < 0) {
        // 原生层可能已经在失败前吐了一部分字。那部分不可信，但也不该假装
        // 没发生——一起带出去，由调用方决定是否展示。
        return GenerateResult(
          text: text,
          stopped: false,
          promptTokens: (result['promptTokens'] as num?)?.toInt() ?? 0,
          completionTokens: (result['completionTokens'] as num?)?.toInt() ?? 0,
          millis: (result['millis'] as num?)?.toInt() ?? 0,
          error: _statusMessage(status),
        );
      }
      return GenerateResult(
        text: text,
        stopped: status == statusStopped,
        promptTokens: (result['promptTokens'] as num?)?.toInt() ?? 0,
        completionTokens: (result['completionTokens'] as num?)?.toInt() ?? 0,
        millis: (result['millis'] as num?)?.toInt() ?? 0,
      );
    } on MissingPluginException {
      return const GenerateResult.failure('这台设备上没有本地推理引擎');
    } on PlatformException catch (error) {
      return GenerateResult.failure(
        _text(error.message) ?? '推理失败（${error.code}）',
      );
    }
  }

  @override
  Future<void> stopGeneration() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // 没有原生层就没有在跑的东西，不需要处理。
    } on PlatformException {
      // 停止是"尽力而为"：拿不到就算了，界面会看到 generate 正常返回。
    }
  }

  @override
  Future<void> unload() async {
    if (!_loaded) {
      return;
    }
    // 先停再卸：单线程原生池里 unload 排在 generate 后面，
    // 不停的话调用方要干等整段生成结束。
    await stopGeneration();
    try {
      final bool? freed = await _channel.invokeMethod<bool>('unload');
      if (freed == false) {
        // 原生层拒绝：说明还有生成在跑。状态保持"已加载"，不能假装卸掉了。
        return;
      }
      _loaded = false;
      _contextLength = 0;
    } on MissingPluginException {
      _loaded = false;
    } on PlatformException {
      // 卸不掉时保留 _loaded=true，让上层知道模型还占着内存。
    }
  }

  /// 与原生层对齐一次状态。用于"界面重建时原生还活着"的场景。
  Future<bool> refreshStatus() async {
    try {
      final Map<Object?, Object?>? result = await _channel
          .invokeMethod<Map<Object?, Object?>>('status');
      _loaded = result?['loaded'] == true;
      return _loaded;
    } on MissingPluginException {
      _loaded = false;
      return false;
    } on PlatformException {
      return _loaded;
    }
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;

  static String _statusMessage(int status) {
    switch (status) {
      case statusNotLoaded:
        return '引擎未加载';
      case statusBusy:
        return '上一次生成还没结束';
      case statusTokenizeFailed:
        return '提示词无法切分成 token';
      case statusPromptTooLong:
        return '对话超过模型上下文长度，请缩短后再试';
      case statusDecodeFailed:
        return '推理中断（解码失败，可能是内存不足）';
      case statusGrammarFailed:
        return '输出格式约束无法解析';
      case statusInternal:
        return '推理内部错误';
      default:
        return '推理失败（$status）';
    }
  }
}

/// 仅供测试与调试：一个不依赖原生层的引擎，用来验证上层状态机。
///
/// 它**不会**被正式界面使用；放在同一文件是为了让"真实实现"和"替身"
/// 的返回码口径写在一起，改一处能立刻看到另一处。
@visibleForTesting
class FakeLocalInferenceEngine implements LocalInferenceEngine {
  FakeLocalInferenceEngine({
    this.loadFailure,
    this.generateTokens = const <String>['好', '的'],
    this.generateFailure,
    this.stopWorks = true,
    this.loadMillis = 1,
  });

  final String? loadFailure;
  final List<String> generateTokens;
  final String? generateFailure;
  final bool stopWorks;
  final int loadMillis;

  bool _loaded = false;
  bool stopRequested = false;
  int loadCount = 0;
  int unloadCount = 0;
  int generateCount = 0;
  void Function(String piece)? _listener;

  @override
  bool get isLoaded => _loaded;

  int get contextLength => 2048;

  @override
  void setTokenListener(void Function(String piece)? listener) {
    _listener = listener;
  }

  @override
  Future<EngineLoadResult> load(File model, {int contextLength = 4096}) async {
    loadCount++;
    final String? failure = loadFailure;
    if (failure != null) {
      _loaded = false;
      return EngineLoadResult.failure(failure);
    }
    _loaded = true;
    return EngineLoadResult.ok(millis: loadMillis, contextLength: 2048);
  }

  @override
  Future<GenerateResult> generate(
    List<ChatTurn> messages,
    GenerateOptions options,
  ) async {
    generateCount++;
    if (!_loaded) {
      return const GenerateResult.failure('引擎未加载');
    }
    final String? failure = generateFailure;
    if (failure != null) {
      return GenerateResult.failure(failure);
    }
    final StringBuffer buffer = StringBuffer();
    for (final String piece in generateTokens) {
      if (stopRequested && stopWorks) {
        return GenerateResult(
          text: buffer.toString(),
          stopped: true,
          promptTokens: 8,
          completionTokens: buffer.length,
          millis: 1,
        );
      }
      _listener?.call(piece);
      buffer.write(piece);
    }
    return GenerateResult(
      text: buffer.toString(),
      stopped: false,
      promptTokens: 8,
      completionTokens: generateTokens.length,
      millis: 1,
    );
  }

  @override
  Future<void> stopGeneration() async {
    stopRequested = true;
  }

  @override
  Future<void> unload() async {
    unloadCount++;
    _loaded = false;
  }

  @override
  Future<bool> refreshStatus() async => _loaded;

  /// 测试用：模拟 Activity 销毁后原生把模型释放了，而 Dart 侧的状态
  /// 还停在「已加载」。上层必须能靠 [refreshStatus] 发现这件事。
  @visibleForTesting
  void detachForTest() {
    _loaded = false;
  }
}
