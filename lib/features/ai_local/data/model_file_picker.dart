import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 系统选中的模型文件（已被原生层写进应用私有目录的临时路径）。
@immutable
class PickedModelFile {
  const PickedModelFile({
    required this.path,
    required this.name,
    required this.bytes,
  });

  /// 临时文件的绝对路径，位于应用私有目录内。
  final String path;

  /// 展示用的原始文件名。
  final String name;

  /// 原生侧**实际写入**的字节数（不是文件提供方报告的大小）。
  final int bytes;
}

/// 选模型文件失败。[message] 可直接展示给用户。
class ModelPickerException implements Exception {
  const ModelPickerException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'ModelPickerException($code: $message)';
}

/// 一次选择的结局。
///
/// 三种情况必须分开，因为界面要说的三句话完全不同：
/// - [PickCancelled.beforeCopy]：用户在系统选择器里退出了，**没开始写**；
/// - [PickCancelled.duringCopy]：复制到一半用户点了取消，临时文件已删；
/// - [PickCopied]：文件已经在临时路径上，后面还要校验/落地。
///
/// 以前统一用 `null` 表示"没有文件"，于是"复制中被取消"和"没选"分不开，
/// 界面只能猜——猜错的后果是"取消了却说已就位"。
sealed class PickResult {
  const PickResult();
}

final class PickCopied extends PickResult {
  const PickCopied(this.file);
  final PickedModelFile file;
}

final class PickCancelled extends PickResult {
  const PickCancelled({required this.duringCopy});

  /// true = 复制过程中被取消（已经写了一半，临时文件已清理）。
  final bool duringCopy;
}

/// 复制进度。`total <= 0` 表示提供方没给大小，只能显示已复制的量。
@immutable
class ModelCopyProgress {
  const ModelCopyProgress({required this.copied, required this.total});

  final int copied;
  final int total;

  bool get hasTotal => total > 0;

  /// 0..1；没有总数时返回 null（不要伪造一个百分比）。
  double? get fraction =>
      hasTotal ? (copied / total).clamp(0.0, 1.0).toDouble() : null;

  String get label {
    final String done = _mb(copied);
    if (!hasTotal) {
      return '已复制 $done';
    }
    return '已复制 $done / ${_mb(total)}';
  }

  static String _mb(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// 选模型文件能力的抽象。
///
/// 抽成接口是为了 `flutter test` 里能塞假实现，把"用户取消 / 选错文件 /
/// 空间不足 / 设备不支持 / 复制中途取消"这些分支全覆盖掉——它们恰恰是最容易
/// 在真机上才暴露的分支。
abstract class ModelFilePicker {
  /// 弹系统文件选择器，把选中文件写入 [targetPath]。
  ///
  /// 返回 [PickCancelled] 不是错误。返回 [PickCopied] 时文件已经由原生层确认过
  /// 前 4 字节是 GGUF；但完整性仍要由调用方再校验一遍。
  Future<PickResult> pick({required String targetPath});

  /// 应用私有目录所在文件系统的可用字节数；读不到返回 null。
  Future<int?> freeBytes();

  /// 复制开始 / 进度的回调。假实现可以不实现（默认什么都不做）。
  void subscribeCopy({
    void Function(int total)? onStarted,
    void Function(ModelCopyProgress progress)? onProgress,
  }) {}

  /// 请求取消正在进行的复制。
  ///
  /// 返回 true 表示"复制正在进行、请求已受理"；false 表示当前没有在复制
  /// （已经拷完了，或还没开始）。**界面必须按这个返回值决定说什么**，
  /// 不能自己假设取消成功了。
  Future<bool> cancel() async => false;
}

/// 真实实现：走 `cn.edu.cumt.taskflow/model-file` 通道。
class PlatformModelFilePicker implements ModelFilePicker {
  PlatformModelFilePicker({@visibleForTesting MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(kModelFilePickerChannel) {
    _channel.setMethodCallHandler(_handleNativeEvent);
  }

  static const String kModelFilePickerChannel =
      'cn.edu.cumt.taskflow/model-file';

  final MethodChannel _channel;

  void Function(int total)? _onStarted;
  void Function(ModelCopyProgress progress)? _onProgress;

  /// 原生在复制开始时主动推一条 `copyStarted`，之后按节流推 `copyProgress`。
  ///
  /// 为什么用"原生推"而不是"Dart 猜"：`pick` 这一个调用会把系统选择器、
  /// 复制、返回全串起来，Dart 在拿到结果之前根本不知道复制有没有开始——
  /// 猜早了就是"选择器还开着却显示正在导入"。
  Future<Object?> _handleNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'copyStarted':
        final Object? total = (call.arguments as Map<Object?, Object?>?)?['total'];
        _onStarted?.call(total is num ? total.toInt() : -1);
      case 'copyProgress':
        final Map<Object?, Object?>? args =
            call.arguments as Map<Object?, Object?>?;
        _onProgress?.call(ModelCopyProgress(
          copied: (args?['copied'] as num?)?.toInt() ?? 0,
          total: (args?['total'] as num?)?.toInt() ?? -1,
        ));
      default:
        break;
    }
    return null;
  }

  @override
  void subscribeCopy({
    void Function(int total)? onStarted,
    void Function(ModelCopyProgress progress)? onProgress,
  }) {
    _onStarted = onStarted;
    _onProgress = onProgress;
  }

  @override
  Future<bool> cancel() async {
    try {
      return await _channel.invokeMethod<bool>('cancel') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<PickResult> pick({required String targetPath}) async {
    try {
      final Map<Object?, Object?>? result = await _channel
          .invokeMapMethod<Object?, Object?>('pick', <String, Object?>{
        'targetPath': targetPath,
      });
      if (result == null) {
        // 选择器里直接退出：一个字节都没写。
        return const PickCancelled(duringCopy: false);
      }
      if (result['cancelled'] == true) {
        // 复制中被取消：原生已经删掉半截临时文件。
        return const PickCancelled(duringCopy: true);
      }
      final Object? path = result['path'];
      if (path is! String || path.isEmpty) {
        throw const ModelPickerException('没能读到选中的文件，请重试。');
      }
      return PickCopied(PickedModelFile(
        path: path,
        name: result['name'] is String && (result['name'] as String).isNotEmpty
            ? result['name'] as String
            : 'model.gguf',
        bytes: (result['bytes'] as num?)?.toInt() ?? 0,
      ));
    } on PlatformException catch (error) {
      throw ModelPickerException(
        _messageOf(error.code, error.message),
        code: error.code,
      );
    } on MissingPluginException {
      // 非 Android 环境（桌面 / 测试 VM）：如实说"这台设备没有这个能力"，
      // 不要伪装成"用户取消"——那会让界面显示得像用户自己放弃的。
      throw const ModelPickerException(
        '当前平台不支持选择本地模型文件',
        code: 'unsupported_platform',
      );
    }
  }

  @override
  Future<int?> freeBytes() async {
    try {
      return await _channel.invokeMethod<int>('freeBytes');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 把原生错误码翻成用户能读的话。
  ///
  /// `not_gguf` 直接用原生那句（它已经说清了"文件头不匹配"），其余的给
  /// 一般性说明——不把 `PlatformException` 原文透出去，那里面可能带 URI。
  static String _messageOf(String code, String? nativeMessage) {
    switch (code) {
      case 'not_gguf':
        return nativeMessage ?? '选中的文件不是 GGUF 模型文件。';
      case 'too_large':
        return '文件超过 8 GB，当前不支持导入。';
      case 'busy':
        return '上一次选择还没结束，请稍候。';
      case 'no_activity':
        return '当前界面不可用，请返回后重试。';
      case 'unsupported':
        return '这台设备没有可用的文件选择器。';
      case 'launch_failed':
        return '打不开文件选择器。';
      case 'copy_failed':
        return '读取文件失败，请重试。';
      case 'bad_args':
        return '导入参数异常，请重试。';
      default:
        return '选择文件失败，请重试。';
    }
  }
}

/// 测试与开发用：不弹系统界面，直接给一个预置文件。
///
/// 只在 `flutter test` 和本地调试里使用；正式界面用的是
/// [PlatformModelFilePicker]。
///
/// 它还能模拟三件在真机上很难构造的事：复制进度、**复制中途取消**、
/// 复制失败——页面在这些分支上的提示是否如实，全靠它来测。
class FakeModelFilePicker implements ModelFilePicker {
  FakeModelFilePicker({
    this.source,
    this.availableBytes,
    this.throwsMessage,
    this.cancelDuringCopy = false,
    this.copyChunks = 1,
    this.failDuringCopy,
  });

  /// 要"选中"的文件。为 null 表示模拟用户取消（还没开始复制）。
  final File? source;
  final int? availableBytes;

  /// 非 null 时抛出 [ModelPickerException]，消息即此值。
  final String? throwsMessage;

  /// true = 复制到一半就"被取消"，返回 [PickCancelled.duringCopy]。
  final bool cancelDuringCopy;

  /// 复制分几段上报进度（1 段 = 一次到 100%）。
  final int copyChunks;

  /// 非 null 时在复制中途抛出该异常，模拟读失败。
  final String? failDuringCopy;

  int pickCount = 0;
  int cancelCount = 0;

  /// 复制期间是否"正在进行"，供 `cancel()` 判断该不该受理。
  bool _copying = false;
  void Function(int total)? _onStarted;
  void Function(ModelCopyProgress progress)? _onProgress;

  @override
  void subscribeCopy({
    void Function(int total)? onStarted,
    void Function(ModelCopyProgress progress)? onProgress,
  }) {
    _onStarted = onStarted;
    _onProgress = onProgress;
  }

  @override
  Future<bool> cancel() async {
    cancelCount++;
    if (cancelReturnsFalse) {
      return false;
    }
    if (!_copying) {
      return false;
    }
    // 取消一律受理；是否真的"停在半路"由 pick 里的 cancelDuringCopy 决定。
    return true;
  }

  @override
  Future<PickResult> pick({required String targetPath}) async {
    pickCount++;
    final String? message = throwsMessage;
    if (message != null) {
      throw ModelPickerException(message);
    }
    final File? file = source;
    if (file == null) {
      return const PickCancelled(duringCopy: false);
    }
    final List<int> bytes = await file.readAsBytes();
    final File target = File(targetPath);
    await target.parent.create(recursive: true);

    _copying = true;
    _onStarted?.call(bytes.length);
    try {
      final int chunks = copyChunks < 1 ? 1 : copyChunks;
      for (int i = 1; i <= chunks; i++) {
        // 让出一帧，页面才有机会把"正在导入"画出来。
        await Future<void>.delayed(Duration.zero);
        final int copied = (bytes.length * i / chunks).round();
        _onProgress?.call(
          ModelCopyProgress(copied: copied, total: bytes.length),
        );
        if (failDuringCopy != null && i == 1) {
          await target.writeAsBytes(bytes.sublist(0, copied), flush: true);
          throw ModelPickerException(failDuringCopy!);
        }
        if (cancelDuringCopy && i == 1) {
          // 真机上的取消也发生在"写了一半"的时候：临时文件已经有一截，
          // 必须由这里删掉，页面才有资格说"没有改动现有模型"。
          await target.writeAsBytes(bytes.sublist(0, copied), flush: true);
          return const PickCancelled(duringCopy: true);
        }
      }
      await target.writeAsBytes(bytes, flush: true);
      return PickCopied(PickedModelFile(
        path: target.path,
        name: file.uri.pathSegments.last,
        bytes: bytes.length,
      ));
    } finally {
      _copying = false;
    }
  }

  @override
  Future<int?> freeBytes() async => availableBytes;

  /// 仅测试用：直接触发"复制开始"。
  ///
  /// 页面把回调注册在这个假实现上，测试因此不需要真的走一遍文件 I/O
  /// （在 `testWidgets` 的假时钟里跑不动），也能验"复制期间界面长什么样"。
  void emitCopyStartedForTest(int total) {
    _copying = true;
    _onStarted?.call(total);
  }

  /// 仅测试用：直接触发一条进度。
  void emitCopyProgressForTest(int copied, int total) {
    _onProgress?.call(ModelCopyProgress(copied: copied, total: total));
  }

  /// 仅测试用：让下一次 `cancel()` 返回 false（模拟"已经拷完了"）。
  bool cancelReturnsFalse = false;
}
