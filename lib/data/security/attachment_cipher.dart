/// 图片附件的文件级加密（项目二，P4a）。
///
/// ## 加的是什么，不加的是什么
///
/// 加密对象是**文件本体**。数据库里只存"这张图是谁、多大、哈希多少、
/// nonce 是什么"，存的是元数据。
///
/// ```
/// 用户选的图片（明文，在相册或缓存里）
///        │  读进内存
///        ▼
/// Android Keystore 里的 AES-256 密钥（不可导出）
///        │  GCM 加密，每次新随机 IV
///        ▼
/// {appSupport}/attachments/<id>.enc
///        │  数据库另存 nonce + 明文 sha256
///        ▼
/// 显示时才解密 → 只在内存里存在一次，不落临时文件
/// ```
///
/// ## 为什么密钥不放 Dart 侧
///
/// 如果密钥由 Dart 派生并持有，反编译 APK + 拿到数据库就能重建密钥。
/// 放 Keystore 后，密钥材料连本应用都读不出来——只能"请求它加密"。
/// 代价是解密必须在 Android 原生层做，这是值得的。
///
/// ## 与数据库密钥的关系
///
/// 两把独立密钥、两套别名。重置附件不会牵连数据库，
/// 反之数据库密钥换了也不会让所有图片一起失效。
library;

import 'package:flutter/services.dart';

/// 与 Kotlin 侧约定的通道名。改名字要同时改 `AttachmentCipherBridge.kt`。
const String kAttachmentCipherChannel = 'cn.edu.cumt.taskflow/attachment-cipher';

/// 单文件大小上限，与 Kotlin 侧 `MAX_BYTES` 必须保持一致。
const int kMaxAttachmentBytes = 20 * 1024 * 1024;

/// 附件出错的分类。
///
/// 分类不是为了好看：每一类对应完全不同的用户操作建议。
/// 「密钥没了」要去恢复备份，「文件损坏」只能删掉重传，
/// 「超限」换张图就行——混成一个"操作失败"等于什么都没告诉用户。
enum AttachmentFailure {
  /// Keystore 里的附件密钥不存在（系统重置、清除凭据、换机恢复备份）。
  /// 后果：**所有**历史附件永久打不开，不是单个文件坏了。
  keyMissing,

  /// 密文损坏、被截断、被替换，或元数据与文件不匹配。
  corrupt,

  /// 超过 [kMaxAttachmentBytes]。
  tooLarge,

  /// 文件读写失败（空间不足、权限、路径不存在）。
  io,

  /// 数据库里没有这条附件记录，或文件已被清除。
  notFound,

  /// 元数据写库失败。文件会被回滚删除，不会留下"有文件没记录"的孤儿。
  database,

  /// 非图片类型（P4 只收图片）。
  unsupportedType,
}

/// 附件层统一异常。
///
/// **不把底层异常原文透给 UI**：`PlatformException` 的 message 里可能带
/// 文件路径或 Keystore 内部信息。原始异常放在 [cause] 里，只给日志用。
class AttachmentException implements Exception {
  const AttachmentException(this.failure, this.userMessage, {this.cause});

  final AttachmentFailure failure;

  /// 可直接展示给用户的中文说明。
  final String userMessage;

  final Object? cause;

  /// 是否值得让用户"重试一次"。
  ///
  /// 密钥缺失和损坏重试多少次都一样；io / database 可能是瞬时问题。
  bool get retryable =>
      failure == AttachmentFailure.io || failure == AttachmentFailure.database;

  @override
  String toString() => 'AttachmentException($failure)';
}

/// 加密完成后拿到的元数据。
class EncryptedAttachment {
  const EncryptedAttachment({
    required this.nonce,
    required this.sha256,
    required this.plainSize,
    required this.cipherSize,
  });

  /// Base64 的 12 字节 IV，原样存进 `attachments.nonce`。
  final String nonce;

  /// **明文**的 SHA-256（小写十六进制）。
  final String sha256;

  /// 明文字节数——这才是用户看到的"图片大小"。
  final int plainSize;

  /// 密文文件字节数 = 头部 14 + 明文 + tag 16。
  final int cipherSize;
}

/// 解密结果。
class DecryptedAttachment {
  const DecryptedAttachment({
    required this.bytes,
    required this.nonce,
    required this.sha256,
  });

  final Uint8List bytes;

  /// 从**文件头**读出来的 nonce，用于和数据库里存的比对。
  final String nonce;

  /// 明文的 SHA-256，用于和数据库里存的比对。
  final String sha256;
}

/// 文件加密器的抽象。
///
/// 单独抽出来是为了让 [AttachmentService] 能在 `flutter test` 里被完整测试：
/// 测试环境没有 Android Keystore，只能注入一个假的实现。
abstract class AttachmentCipher {
  /// 把 [sourcePath] 加密写到 [targetPath]。
  ///
  /// 返回成功即代表 [targetPath] 是一个完整、可解密的密文文件。
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
  });

  /// 解密 [path] 并返回字节 + 自校验信息。**不产生任何临时明文文件。**
  Future<DecryptedAttachment> decryptFile(String path);
}

/// 走 Android Keystore 的真实实现。
class PlatformAttachmentCipher implements AttachmentCipher {
  PlatformAttachmentCipher({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(kAttachmentCipherChannel);

  final MethodChannel _channel;

  @override
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
  }) async {
    final Map<String, Object?>? raw = await _invoke(
      'encryptFile',
      <String, Object?>{'sourcePath': sourcePath, 'targetPath': targetPath},
    );
    if (raw == null) {
      throw const AttachmentException(
        AttachmentFailure.io,
        '图片加密没有返回结果，这张图没有保存。',
      );
    }
    return EncryptedAttachment(
      nonce: raw['nonce']! as String,
      sha256: raw['sha256']! as String,
      plainSize: (raw['plainSize']! as num).toInt(),
      cipherSize: (raw['cipherSize']! as num).toInt(),
    );
  }

  @override
  Future<DecryptedAttachment> decryptFile(String path) async {
    final Map<String, Object?>? raw =
        await _invoke('decryptToBytes', <String, Object?>{'path': path});
    if (raw == null) {
      throw const AttachmentException(
        AttachmentFailure.corrupt,
        '图片数据无法读取。',
      );
    }
    return DecryptedAttachment(
      bytes: raw['bytes']! as Uint8List,
      nonce: raw['nonce']! as String,
      sha256: raw['sha256']! as String,
    );
  }

  /// 统一把平台异常翻译成 [AttachmentException]。
  Future<Map<String, Object?>?> _invoke(
    String method,
    Map<String, Object?> args,
  ) async {
    try {
      return await _channel.invokeMapMethod<String, Object?>(method, args);
    } on PlatformException catch (error) {
      throw _translate(error);
    } on MissingPluginException {
      throw const AttachmentException(
        AttachmentFailure.io,
        '当前运行环境不支持附件加密，图片功能不可用。',
      );
    }
  }

  AttachmentException _translate(PlatformException error) {
    switch (error.code) {
      case 'KEY_MISSING':
        return AttachmentException(
          AttachmentFailure.keyMissing,
          '本机的附件密钥已失效，历史图片无法打开。'
          '新建的图片不受影响，但旧的只能通过备份恢复。',
          cause: error,
        );
      case 'CORRUPT':
        return AttachmentException(
          AttachmentFailure.corrupt,
          '这张图片的加密数据已损坏，无法打开。可以删除后重新添加。',
          cause: error,
        );
      case 'TOO_LARGE':
        return AttachmentException(
          AttachmentFailure.tooLarge,
          '图片超过 20 MB，请压缩后再添加。',
          cause: error,
        );
      case 'IO':
      case 'BAD_ARGS':
        return AttachmentException(
          AttachmentFailure.io,
          '图片读写失败，请检查存储空间后重试。',
          cause: error,
        );
      default:
        return AttachmentException(
          AttachmentFailure.io,
          '图片处理失败，请重试。',
          cause: error,
        );
    }
  }
}
