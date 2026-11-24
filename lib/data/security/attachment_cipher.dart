/// 图片附件的文件级加密（项目二，P4a）。
///
/// ## 加的是什么，不加的是什么
///
/// 加密对象是**文件本体**。数据库只存元数据（谁、多大、哈希、nonce）。
///
/// ```
/// 用户选的图片（明文）
///        │ 读进内存
///        ▼
/// Android Keystore 里的 AES-256 密钥（不可导出）
///        │ GCM 加密，每次新随机 IV
///        ▼
/// {appSupport}/attachments/<id>.enc
///        │ 数据库另存 nonce + 明文 sha256
///        ▼
/// 显示时才解密 → 只在内存里存在一次，不落临时文件
/// ```
///
/// ## 关于"密钥托管在 Keystore 里"
///
/// 代码层面确实只交给 `AndroidKeyStore` 托管、应用拿不到 `getEncoded()`。
/// 但**这不能等同于"密钥一定在硬件安全模块里"**：本项目的验证环境是
/// Android 模拟器，模拟器的 Keystore 通常是软件实现。物理手机是否
/// 落到 TEE / StrongBox，需要在真机上用 `KeyInfo` 单独确认，本轮没做。
///
/// ## 密钥生命周期
///
/// 创建密钥需要显式许可（[AttachmentCipher.encryptFile] 的 `allowCreateKey`）。
/// 是否许可由 `AttachmentService` 判断：**只有确认"从来没有任何附件"才允许**。
/// 这样密钥意外丢失时不会悄悄建一把新的，把"旧附件全部解不开"伪装成
/// "某张图片损坏"。
library;

import 'package:flutter/services.dart';

/// 与 Kotlin 侧约定的通道名。改名字要同时改 `AttachmentCipherBridge.kt`。
const String kAttachmentCipherChannel = 'cn.edu.cumt.taskflow/attachment-cipher';

/// 单文件大小上限，与 Kotlin 侧 `MAX_BYTES` 必须保持一致。
const int kMaxAttachmentBytes = 20 * 1024 * 1024;

/// 附件密钥在 Keystore 里的状态。
enum AttachmentKeyStatus {
  /// 别名不存在。可能是首次使用，也可能是被系统清掉了。
  absent,

  /// 能取出来，可正常加解密。
  available,

  /// 条目在但取不出密钥材料（永久失效）。
  invalid,
}

/// 附件出错的分类。
///
/// 每一类对应完全不同的用户动作，混成一个"操作失败"等于什么都没说：
///
/// | 分类 | 用户能做什么 |
/// |---|---|
/// | [keyMissing] | 历史图片永久打不开；需恢复备份，或清空附件后重建 |
/// | [keyInvalid] | 同上，且重试无用 |
/// | [authTagFailed] | 内容被改过 / 与密钥不匹配，只能删掉这张 |
/// | [corrupt] | 文件结构坏了，删掉重传 |
/// | [notFound] | 文件被清理了，重新添加 |
/// | [tooLarge] | 换一张更小的 |
/// | [io] | 可能是瞬时的，可重试 |
/// | [database] | 元数据没写进去，这次没生效 |
/// | [unsupportedType] | 不是支持的图片格式 |
enum AttachmentFailure {
  keyMissing,
  keyInvalid,
  authTagFailed,
  corrupt,
  tooLarge,
  io,
  notFound,
  database,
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
  bool get retryable =>
      failure == AttachmentFailure.io || failure == AttachmentFailure.database;

  /// 是否属于"密钥层面的问题"——这类问题影响的是**全部**历史附件，
  /// 不是单张图片，UI 应该给出不同量级的提示。
  bool get isKeyProblem =>
      failure == AttachmentFailure.keyMissing ||
      failure == AttachmentFailure.keyInvalid;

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
/// 单独抽出来是为了让 `AttachmentService` 能在 `flutter test` 里被完整测试：
/// 测试环境没有 Android Keystore，只能注入一个假的实现。
abstract class AttachmentCipher {
  /// 把 [sourcePath] 加密写到 [targetPath]。
  ///
  /// [allowCreateKey] 为 false 时，密钥不存在必须**直接失败**（抛
  /// [AttachmentFailure.keyMissing]），不允许顺手建一把新的。
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
    required bool allowCreateKey,
  });

  /// 解密 [path] 并返回字节 + 自校验信息。**不产生任何临时明文文件。**
  Future<DecryptedAttachment> decryptFile(String path);

  /// 查询密钥状态。
  Future<AttachmentKeyStatus> keyStatus();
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
    required bool allowCreateKey,
  }) async {
    final Map<String, Object?>? raw = await _invoke(
      'encryptFile',
      <String, Object?>{
        'sourcePath': sourcePath,
        'targetPath': targetPath,
        'allowCreateKey': allowCreateKey,
      },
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

  @override
  Future<AttachmentKeyStatus> keyStatus() async {
    try {
      final String? status = await _channel.invokeMethod<String>('keyStatus');
      switch (status) {
        case 'available':
          return AttachmentKeyStatus.available;
        case 'invalid':
          return AttachmentKeyStatus.invalid;
        default:
          return AttachmentKeyStatus.absent;
      }
    } on MissingPluginException {
      // 非 Android 环境：当作"没有密钥"，由上层结合历史记录再决定要不要建。
      return AttachmentKeyStatus.absent;
    } on PlatformException {
      return AttachmentKeyStatus.absent;
    }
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
      // 密钥层面：影响全部历史附件，文案必须说明影响范围与"数据被保留"。
      case 'KEY_MISSING':
        return AttachmentException(
          AttachmentFailure.keyMissing,
          '本机的附件密钥已不存在，历史图片无法解密。'
          '为避免新建密钥让旧图片永久失去恢复可能，本次操作已被拒绝，'
          '旧记录和密文都保留着。',
          cause: error,
        );
      case 'KEY_INVALID':
        return AttachmentException(
          AttachmentFailure.keyInvalid,
          '本机的附件密钥已失效（通常是系统重置或清除凭据导致），'
          '历史图片无法解密。旧记录和密文都保留着。',
          cause: error,
        );
      // 认证标签失败：内容被改过，或这段密文不是当前密钥加的。
      case 'AUTH_TAG_FAILED':
        return AttachmentException(
          AttachmentFailure.authTagFailed,
          '这张图片的解密校验没有通过：数据可能被修改过，'
          '或者它与当前的密钥不匹配。',
          cause: error,
        );
      // 结构损坏：头部魔数/版本/长度不对，或 IV 参数非法。
      case 'CORRUPT':
        return AttachmentException(
          AttachmentFailure.corrupt,
          '这张图片的加密文件结构不完整，无法打开。',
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
