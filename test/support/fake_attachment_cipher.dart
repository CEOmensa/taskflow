/// 测试用的假加密实现。
///
/// ## 为什么要有它
///
/// 真实加密走 Android Keystore + 原生 AES-GCM，`flutter test` 里没有这些。
/// 但除了密码学本身，附件层还有一大堆**编排逻辑**要守：孤儿怎么认、
/// 记录与文件怎么保持一致、删不掉怎么上报。这些不需要真加密就能测。
///
/// 密码学部分由 `integration_test/attachment_cipher_device_test.dart`
/// 在真实设备上验证，两者分工明确。
///
/// 这里是 [AttachmentStorageTest] 里那份实现的可复用版本：
/// 用 XOR 假装加密（能验证"密文里没有明文"），用 FNV-1a 代替 SHA-256
/// （零第三方依赖约定下，Dart 标准库没有 sha256）。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:taskflow/data/security/attachment_cipher.dart';

class FakeAttachmentCipher implements AttachmentCipher {
  static const int _key = 0x5A;

  AttachmentKeyStatus keyStatusValue = AttachmentKeyStatus.absent;

  bool failEncrypt = false;
  bool failDecrypt = false;
  bool lastAllowCreateKey = false;

  /// 指定其它失败类型（比如 `keyMissing`），用来测界面对"密钥问题"的说法。
  /// 优先于 [failEncrypt] / [failDecrypt]。
  AttachmentException? encryptError;
  AttachmentException? decryptError;

  /// 这些路径下的密文模拟"认证标签失败"。
  final Set<String> tamperedPaths = <String>{};

  /// 记录每个文件"应有的" nonce，用于模拟文件被替换。
  final Map<String, String> nonces = <String, String>{};

  int _seq = 0;

  /// 确定性的"摘要"：真实 SHA-256 在 Dart 标准库没有，
  /// 而本项目坚持零第三方依赖，所以用一个足够区分内容的替代品。
  static String digestOf(List<int> bytes) {
    int a = 0x811c9dc5;
    for (final int b in bytes) {
      a = ((a ^ b) * 0x01000193) & 0xFFFFFFFF;
    }
    return a.toRadixString(16).padLeft(8, '0') +
        bytes.length.toRadixString(16).padLeft(8, '0');
  }

  @override
  Future<AttachmentKeyStatus> keyStatus() async => keyStatusValue;

  @override
  Future<EncryptedAttachment> encryptFile({
    required String sourcePath,
    required String targetPath,
    required bool allowCreateKey,
  }) async {
    lastAllowCreateKey = allowCreateKey;

    if (keyStatusValue == AttachmentKeyStatus.invalid) {
      throw const AttachmentException(
          AttachmentFailure.keyInvalid, 'key invalid');
    }
    if (keyStatusValue == AttachmentKeyStatus.absent) {
      if (!allowCreateKey) {
        // 与原生层一致：没有许可就不建，直接报密钥缺失。
        throw const AttachmentException(
            AttachmentFailure.keyMissing, 'key missing');
      }
      keyStatusValue = AttachmentKeyStatus.available;
    }
    if (encryptError != null) {
      throw encryptError!;
    }
    if (failEncrypt) {
      throw const AttachmentException(AttachmentFailure.io, 'encrypt failed');
    }

    final Uint8List plain = await File(sourcePath).readAsBytes();
    final Uint8List cipherBytes = Uint8List(plain.length);
    for (int i = 0; i < plain.length; i++) {
      cipherBytes[i] = plain[i] ^ _key;
    }
    await File(targetPath).writeAsBytes(cipherBytes, flush: true);

    _seq++;
    final String nonce = base64Encode(List<int>.filled(12, _seq & 0xFF));
    nonces[targetPath] = nonce;

    return EncryptedAttachment(
      nonce: nonce,
      sha256: digestOf(plain),
      plainSize: plain.length,
      cipherSize: cipherBytes.length,
    );
  }

  @override
  Future<DecryptedAttachment> decryptFile(String path) async {
    if (keyStatusValue == AttachmentKeyStatus.invalid) {
      throw const AttachmentException(
          AttachmentFailure.keyInvalid, 'key invalid');
    }
    if (keyStatusValue == AttachmentKeyStatus.absent) {
      throw const AttachmentException(
          AttachmentFailure.keyMissing, 'key missing');
    }
    if (decryptError != null) {
      throw decryptError!;
    }
    if (failDecrypt || tamperedPaths.contains(path)) {
      throw const AttachmentException(
          AttachmentFailure.authTagFailed, 'tag mismatch');
    }

    final Uint8List cipherBytes = await File(path).readAsBytes();
    final Uint8List plain = Uint8List(cipherBytes.length);
    for (int i = 0; i < cipherBytes.length; i++) {
      plain[i] = cipherBytes[i] ^ _key;
    }
    return DecryptedAttachment(
      bytes: plain,
      nonce: nonces[path] ?? '',
      sha256: digestOf(plain),
    );
  }
}
