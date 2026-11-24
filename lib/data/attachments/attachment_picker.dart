/// 选图（项目二，P4b）。
///
/// ## 这一层只做两件事
///
/// 1. 把"用户从系统界面挑了一张图"变成一个**可读的临时文件路径**；
/// 2. 把系统层抛回来的错误码翻译成能直接给用户看的中文。
///
/// 加密、校验、入库都不在这里——那是 [AttachmentService] 的事。这样分工的
/// 好处是：`flutter test` 里塞一个假的 picker 就能测完界面全部状态，
/// 不需要真的弹系统界面。
///
/// ## 临时文件的生命周期（谁负责删）
///
/// 原生层把选中的图拷到 `<cacheDir>/p4b-pick/`，因为加密层吃的是文件路径，
/// 而系统给的 `content://` 权限只在当前进程有效。**删的责任在调用方**：
/// 界面在 `importImage` 之后（无论成功失败）立刻删掉这份临时明文；
/// 复制超限或中途失败时原生层也会立刻删掉本次残片。崩溃漏删的由 [sweepCache]
/// 在**下一次启动**时兜底，且只删超过 1 小时保护窗口的文件——
/// 这不是"最多留一小时"，之后一直不启动就一直留着。
///
/// **用户的原图不受影响**：那是一份只读拷贝，删它不会动相册里的照片。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 系统返回的一张图（已拷进应用私有缓存）。
@immutable
class PickedImage {
  const PickedImage({
    required this.path,
    required this.fileName,
    required this.mimeType,
    required this.byteSize,
  });

  /// 临时明文文件的绝对路径。**只在此刻有效**，用完就该删。
  final String path;

  /// 展示用的原始文件名（可能为空串由原生层兜底成 `image.jpg`）。
  final String fileName;

  /// 系统报告的类型。加密层不信任它，只用来做第一道 `image/*` 判断。
  final String mimeType;

  /// 临时文件的字节数。
  final int byteSize;
}

/// 选图失败。[message] 可直接展示给用户。
///
/// 不把 `PlatformException` 原文透出去：那里面可能带 URI 片段或路径。
class AttachmentPickerException implements Exception {
  const AttachmentPickerException(this.message);

  final String message;

  @override
  String toString() => 'AttachmentPickerException($message)';
}

/// 选图能力的抽象。
///
/// 抽象成接口是为了测试：`flutter test` 里给一个立刻返回指定图片实现的
/// 假对象，就能覆盖"添加成功 / 用户取消 / 读图失败"全部分支。
abstract class AttachmentPicker {
  /// 弹系统选择器。**用户取消返回 `null`**，那不是错误。
  Future<PickedImage?> pickImage();

  /// 清理应用自己产生的过期临时文件，返回删掉的数量。
  Future<int> sweepCache();
}

/// 真实实现：走 `cn.edu.cumt.taskflow/image-picker` 通道。
class PlatformAttachmentPicker implements AttachmentPicker {
  PlatformAttachmentPicker({@visibleForTesting MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(kAttachmentPickerChannel);

  static const String kAttachmentPickerChannel =
      'cn.edu.cumt.taskflow/image-picker';

  final MethodChannel _channel;

  @override
  Future<PickedImage?> pickImage() async {
    try {
      final Map<Object?, Object?>? result = await _channel
          .invokeMapMethod<Object?, Object?>('pick');
      if (result == null) {
        return null;
      }
      final Object? path = result['path'];
      if (path is! String || path.isEmpty) {
        // 原生层说成功却没给路径，属于实现异常；当成失败，别让上层拿到半个对象。
        throw const AttachmentPickerException('没能读到这张图片，请重试。');
      }
      return PickedImage(
        path: path,
        fileName: (result['name'] as String?) ?? 'image',
        mimeType: (result['mime'] as String?) ?? 'image/*',
        byteSize: (result['bytes'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException catch (error) {
      throw AttachmentPickerException(_messageOf(error.code));
    }
  }

  @override
  Future<int> sweepCache() async {
    try {
      final int? removed = await _channel.invokeMethod<int>('sweepCache');
      return removed ?? 0;
    } on PlatformException {
      // 清理失败不该打断启动，静默返回 0；下次启动会再试。
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }

  /// 错误码 → 用户能看懂的话。
  ///
  /// 刻意不区分"哪一步失败"：用户不关心是 Intent 没发出去还是流读不了，
  /// 他只关心"这次没加成，要不要再试"。原始错误码留在原生日志里。
  static String _messageOf(String code) {
    switch (code) {
      case 'busy':
        return '上一次选图还没结束，请稍等一下。';
      case 'no_activity':
        return '当前界面不可用，请返回后重试。';
      case 'unsupported':
        return '这台设备没有可用的图片选择器。';
      case 'too_large':
        return '图片超过 20 MB，请压缩后再添加。';
      case 'copy_failed':
        return '读取这张图片失败，请换一张试试。';
      case 'launch_failed':
        return '打不开图片选择器，请重试。';
      default:
        return '没能读到这张图片，请重试。';
    }
  }
}

/// 判断一个路径是不是我们自己的临时文件，用来避免误删别的东西。
///
/// 界面删临时文件时先过这一道：万一将来原生层换了目录结构，这里会返回
/// false，宁可留一个文件也不乱删。
bool isPickedTempFile(String path) {
  final String normalized = path.replaceAll('\\', '/');
  return normalized.contains('/p4b-pick/pick-');
}

/// 尽力删除临时文件。**从不抛异常**：删不掉不影响已经入库的附件。
Future<void> deletePickedTempFile(String path) async {
  if (!isPickedTempFile(path)) {
    return;
  }
  try {
    final File file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } on FileSystemException {
    // 留着也无害，但**不保证**下次启动一定清：sweepCache 只在启动时跑，
    // 且只删超过 1 小时保护窗口的文件。之后一直不打开应用就有可能一直留着。
  }
}
