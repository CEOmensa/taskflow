/// 数据库密钥管理（项目二，P3）。
///
/// ## "数据库加密"不等于"数据库有密码"
///
/// 如果直接把一个固定密码写进代码或配置文件，那么拿到 APK 的人就能打开
/// 任何一份数据库。真正的保护来自**密钥存在哪里**：
///
/// ```
/// 随机数据库密钥（32 字节，只在内存里出现）
///        │
///        ├─ 用 Android Keystore 里的 AES-256 密钥包裹（wrap）
///        │        │
///        │        └─ 密文写进应用私有目录的 taskflow.dbkey
///        │
///        └─ 每次启动：读密文 → Keystore 解包（unwrap）→ 得到密钥 → 开库
/// ```
///
/// ## 三条硬规矩
///
/// 1. **明文密钥不落盘**：磁盘上只有 Keystore 包裹后的密文。
///    不写 SharedPreferences、不写日志、不进崩溃上报。
/// 2. **Keystore 密钥不可导出**：`AndroidKeyStore` 里的密钥由系统托管，
///    应用只能"用它加密/解密"，拿不到密钥材料本身。
/// 3. **解不开就报错，不重建**：Keystore 密钥失效（系统重置、用户清除凭据）
///    意味着旧库永远打不开了。这时候必须明确告诉用户，而不是删库重建——
///    删库能"修好"启动，代价是用户所有任务消失。
///
/// ## 卸载重装
///
/// Android 卸载应用会同时删除私有目录与 Keystore 条目，所以重装后是
/// 全新初始化：新密钥、新库。这与"系统规则"一致，也不需要额外处理。
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../local/app_database.dart';

/// 与 Android 原生侧约定的通道名。改名字要同时改 Kotlin。
const String kKeystoreChannel = 'cn.edu.cumt.taskflow/keystore';

/// 包裹后的密钥文件名（应用私有目录内）。
const String kDatabaseKeyFileName = 'taskflow.dbkey';

/// 数据库密钥的获取与包裹。
class DatabaseKeyManager {
  DatabaseKeyManager({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(kKeystoreChannel);

  final MethodChannel _channel;

  /// 取得可以交给 SQLCipher 的数据库口令。
  ///
  /// 返回值是 64 个十六进制字符（32 字节随机数的 hex）。
  /// **调用方拿到后不要打印、不要持久化**，用完即弃。
  ///
  /// 失败时抛 [DatabaseOpenFailure]：
  /// - [DatabaseOpenReason.keyUnavailable]：Keystore 读不出密钥；
  /// - [DatabaseOpenReason.io]：密钥文件读写失败。
  Future<String> obtainDatabasePassword() async {
    final Directory dir = await _supportDirectory();
    final File keyFile = File('${dir.path}/$kDatabaseKeyFileName');

    if (await keyFile.exists()) {
      final String blob;
      try {
        blob = (await keyFile.readAsString()).trim();
      } on FileSystemException {
        throw const DatabaseOpenFailure(
          DatabaseOpenReason.io,
          '无法读取本地密钥文件，请检查存储空间后重试。',
        );
      }
      if (blob.isEmpty) {
        // 空文件通常是上次写入被中断留下的。它不是"新装"，不能静默覆盖：
        // 旁边的数据库文件可能已经用某个密钥加密过了。
        throw const DatabaseOpenFailure(
          DatabaseOpenReason.keyUnavailable,
          '本地密钥文件已损坏，数据库无法打开。原文件已保留。',
        );
      }
      return _unwrap(blob);
    }

    // 首次安装：生成新密钥、包裹、原子写入。
    final String plainKey = _randomHex(32);
    final String wrapped = await _wrap(plainKey);
    await _writeAtomically(keyFile, wrapped);
    return plainKey;
  }

  /// 仅诊断用：Keystore 里是否已有包裹密钥。
  ///
  /// 页面可以据此区分"没有密钥（新装）"和"有密钥但库坏了"。
  Future<bool> hasWrappingKey() async {
    try {
      final bool? exists = await _channel.invokeMethod<bool>('hasKey');
      return exists ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 平台调用
  // ---------------------------------------------------------------------------

  Future<String> _wrap(String plain) async {
    try {
      final String? blob = await _channel.invokeMethod<String>(
        'wrap',
        <String, Object?>{'plain': plain},
      );
      if (blob == null || blob.isEmpty) {
        throw const DatabaseOpenFailure(
          DatabaseOpenReason.keyUnavailable,
          '无法建立本地密钥保护，数据库未能创建。',
        );
      }
      return blob;
    } on PlatformException catch (error) {
      throw DatabaseOpenFailure(
        DatabaseOpenReason.keyUnavailable,
        '系统密钥服务不可用，无法创建加密数据库。',
        technicalDetail: 'PlatformException(${error.code})',
      );
    } on MissingPluginException {
      throw const DatabaseOpenFailure(
        DatabaseOpenReason.keyUnavailable,
        '当前运行环境不支持 Android Keystore，无法打开加密数据库。',
        technicalDetail: 'MissingPluginException',
      );
    }
  }

  Future<String> _unwrap(String blob) async {
    try {
      final String? plain = await _channel.invokeMethod<String>(
        'unwrap',
        <String, Object?>{'blob': blob},
      );
      if (plain == null || plain.isEmpty) {
        throw const DatabaseOpenFailure(
          DatabaseOpenReason.keyUnavailable,
          '本地密钥无法解开，数据库不能打开。原文件已保留，不会被覆盖。',
        );
      }
      return plain;
    } on PlatformException catch (error) {
      // 最常见的原因：Keystore 条目没了（系统重置、清除凭据、换机恢复备份）。
      throw DatabaseOpenFailure(
        DatabaseOpenReason.keyUnavailable,
        '系统安全密钥已失效，无法解开本地数据库。原文件已保留。',
        technicalDetail: 'PlatformException(${error.code})',
      );
    } on MissingPluginException {
      throw const DatabaseOpenFailure(
        DatabaseOpenReason.keyUnavailable,
        '当前运行环境不支持 Android Keystore，无法打开加密数据库。',
        technicalDetail: 'MissingPluginException',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  Future<Directory> _supportDirectory() async {
    try {
      final Directory dir = await getApplicationSupportDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } on FileSystemException {
      throw const DatabaseOpenFailure(
        DatabaseOpenReason.io,
        '无法访问应用私有目录，请检查存储空间后重试。',
      );
    }
  }

  /// 先写临时文件再 rename，避免"写到一半断电"留下半截密钥。
  Future<void> _writeAtomically(File target, String content) async {
    final File temp = File('${target.path}.tmp');
    try {
      await temp.writeAsString(content, flush: true);
      await temp.rename(target.path);
    } on FileSystemException {
      // 清理临时文件；失败也不影响主流程。
      try {
        if (await temp.exists()) {
          await temp.delete();
        }
      } on FileSystemException {
        // 忽略。
      }
      throw const DatabaseOpenFailure(
        DatabaseOpenReason.io,
        '无法保存本地密钥文件，请检查存储空间后重试。',
      );
    }
  }

  static String _randomHex(int bytes) {
    final Random random = Random.secure();
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < bytes; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }
}
