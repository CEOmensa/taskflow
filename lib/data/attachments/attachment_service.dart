/// 图片附件的存储编排（项目二，P4a）。
///
/// ## 这一层解决的问题
///
/// 附件一旦要同时管"文件"和"数据库行"，就必然出现两者不一致。
/// 这里只做一件事：**把不一致的可能压缩到"多余的孤儿文件"，
/// 绝不允许出现"有记录但文件没了"或"文件在但没有记录"的常态**。
///
/// ```
/// 导入：加密 → 落盘 → 写库 ──失败──> 删文件（回滚）
/// 删除：删库 → 删文件 ──失败──> 记日志，交给下次启动的孤儿扫描
/// 读取：解密 → 比对 nonce + sha256 ──不符──> 报"损坏"，不显示错图
/// ```
///
/// ## 为什么删除是"先删库再删文件"
///
/// 反过来做（先删文件再删库）只要删库失败，就会留下一条指向不存在文件的
/// 记录 —— 用户界面上会出现一张永远加载失败的破图，而且没有任何自愈路径。
/// 先删库则最坏情况只是多出一个没人引用的文件，孤儿扫描会清掉它。
///
/// ## storage_path 存相对路径
///
/// 应用私有目录的绝对路径在不同安装、不同 Android 版本上都会变
/// （`/data/user/0/...` 与 `/data/data/...`）。存绝对路径 = 重装后全部失效。
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../../core/utils/app_clock.dart';
import '../models/persistence_models.dart';
import '../repositories/repositories.dart';
import '../security/attachment_cipher.dart';

/// 附件目录名（在应用支持目录之下）。
const String kAttachmentDirName = 'attachments';

/// 密文扩展名。
const String kAttachmentExtension = '.enc';

/// 附件存储服务。
class AttachmentService {
  AttachmentService({
    required AttachmentRepository repository,
    AttachmentCipher? cipher,
    Future<Directory> Function()? baseDirectory,
    DateTime Function()? clock,
    Directory? overrideAttachmentsDirectory,
  })  : _repository = repository,
        _cipher = cipher ?? PlatformAttachmentCipher(),
        _baseDirectory = baseDirectory ?? getApplicationSupportDirectory,
        _clock = clock ?? AppClock.now,
        _overrideDir = overrideAttachmentsDirectory;

  final AttachmentRepository _repository;
  final AttachmentCipher _cipher;
  final Future<Directory> Function() _baseDirectory;
  final DateTime Function() _clock;
  final Directory? _overrideDir;

  /// 列表：某条安排下的图片，按创建时间升序（就是用户添加的顺序）。
  Future<List<AttachmentRecord>> listFor(String arrangementId) {
    return _repository.forArrangement(arrangementId);
  }

  /// 把 [sourcePath] 处的图片加密保存并登记。
  ///
  /// [sourcePath] 通常是相册/缓存里的明文文件，**不会被删除**——
  /// 它可能还在系统缓存里被别处引用，删除是调用方的事。
  ///
  /// 成功后返回已入库的记录。任何一步失败都会把已写下的密文文件删掉，
  /// 不留孤儿。
  Future<AttachmentRecord> importImage({
    required String sourcePath,
    required String fileName,
    required String mimeType,
    String? arrangementId,
  }) async {
    if (!mimeType.startsWith('image/')) {
      throw AttachmentException(
        AttachmentFailure.unsupportedType,
        '目前只支持添加图片。',
      );
    }

    final File source = File(sourcePath);
    int sourceSize;
    try {
      if (!await source.exists()) {
        throw const AttachmentException(
          AttachmentFailure.notFound,
          '找不到这张图片，可能已被移动或删除。',
        );
      }
      sourceSize = await source.length();
    } on FileSystemException catch (error) {
      throw AttachmentException(
        AttachmentFailure.io,
        '无法读取图片，请检查存储权限后重试。',
        cause: error,
      );
    }

    if (sourceSize <= 0) {
      throw const AttachmentException(
        AttachmentFailure.corrupt,
        '这张图片是空文件，无法添加。',
      );
    }
    if (sourceSize > kMaxAttachmentBytes) {
      throw const AttachmentException(
        AttachmentFailure.tooLarge,
        '图片超过 20 MB，请压缩后再添加。',
      );
    }

    final Directory dir = await _attachmentsDirectory();
    final String id = _newId();
    final String relativePath = '$kAttachmentDirName/$id$kAttachmentExtension';
    final File target = File('${dir.path}/$id$kAttachmentExtension');

    final EncryptedAttachment encrypted;
    try {
      encrypted = await _cipher.encryptFile(
        sourcePath: sourcePath,
        targetPath: target.path,
      );
    } on AttachmentException {
      await _deleteQuietly(target);
      rethrow;
    } on FileSystemException catch (error) {
      await _deleteQuietly(target);
      throw AttachmentException(
        AttachmentFailure.io,
        '图片保存失败，请检查存储空间后重试。',
        cause: error,
      );
    }

    final AttachmentRecord record = AttachmentRecord(
      id: id,
      arrangementId: arrangementId,
      fileName: fileName,
      mimeType: mimeType,
      // 存**明文**大小，这才是用户理解的"图片多大"；密文大小没人关心。
      byteSize: encrypted.plainSize,
      sha256: encrypted.sha256,
      nonce: encrypted.nonce,
      cipherVersion: 1,
      storagePath: relativePath,
      createdAt: _clock(),
    );

    try {
      await _repository.save(record);
    } catch (error) {
      // 写库失败必须回滚文件，否则磁盘里会躺着一份没人认识的密文。
      await _deleteQuietly(target);
      throw AttachmentException(
        AttachmentFailure.database,
        '图片信息没有保存成功，这次添加没有生效。请重试。',
        cause: error,
      );
    }

    return record;
  }

  /// 解密读取。
  ///
  /// 除了依赖 GCM 的认证标签（防篡改），还额外比对 nonce 与 sha256：
  /// 这两个来自**文件自身**，与数据库里存的比对，可以抓出"记录和文件被错配"
  /// 的情况——那种情况下密文本身是合法的，GCM 会顺利解开，但内容是错的图。
  Future<Uint8List> readBytes(AttachmentRecord record) async {
    final File file = await _fileOf(record);
    if (!await file.exists()) {
      throw const AttachmentException(
        AttachmentFailure.notFound,
        '这张图片的文件已不在本机，可能已被清理。',
      );
    }

    DecryptedAttachment decrypted;
    try {
      decrypted = await _cipher.decryptFile(file.path);
    } on AttachmentException {
      rethrow;
    } on FileSystemException catch (error) {
      throw AttachmentException(
        AttachmentFailure.io,
        '图片读取失败，请重试。',
        cause: error,
      );
    }

    if (record.nonce.isNotEmpty && decrypted.nonce != record.nonce) {
      throw const AttachmentException(
        AttachmentFailure.corrupt,
        '这张图片的数据与记录不匹配，无法显示。',
      );
    }
    if (decrypted.sha256 != record.sha256) {
      throw const AttachmentException(
        AttachmentFailure.corrupt,
        '这张图片的数据已损坏，无法显示。',
      );
    }

    return decrypted.bytes;
  }

  /// 删除一条附件：先删记录，再删文件。
  ///
  /// 记录不存在时直接返回（幂等）——重复删除不该报错。
  Future<void> delete(AttachmentRecord record) async {
    final File file = await _fileOf(record);

    try {
      await _repository.delete(record.id);
    } catch (error) {
      throw AttachmentException(
        AttachmentFailure.database,
        '图片记录没有删除成功，请重试。',
        cause: error,
      );
    }

    // 记录已经没了，文件删不掉只是留下孤儿，不影响正确性。
    await _deleteQuietly(file);
  }

  /// 清理没人引用的文件。
  ///
  /// 触发时机：应用启动。删除文件本身失败不抛异常——
  /// 启动流程不该因为一个清不掉的旧文件就失败。
  ///
  /// [minAge] 是保护窗口：刚写下但还没入库的文件（比如用户正在导入）
  /// 不能被当成孤儿删掉，所以只清理"创建时间早于这个时长"的文件。
  Future<int> purgeOrphans({
    Duration minAge = const Duration(hours: 1),
  }) async {
    final Directory dir = await _attachmentsDirectory();
    final List<AttachmentRecord> records = await _repository.loadAll();

    // 只比文件名：所有附件都在同一个扁平目录里。
    final Set<String> referenced = <String>{
      for (final AttachmentRecord record in records) _baseName(record.storagePath),
    };

    final DateTime now = _clock();
    int removed = 0;

    final List<FileSystemEntity> entries;
    try {
      entries = await dir.list().toList();
    } on FileSystemException {
      return 0;
    }

    for (final FileSystemEntity entity in entries) {
      if (entity is! File) {
        continue;
      }
      final String name = _baseName(entity.path);
      if (referenced.contains(name)) {
        continue;
      }

      // 正在写入的 `.part` 与刚落盘待入库的文件都落在保护窗口内。
      final DateTime modified;
      try {
        modified = (await entity.stat()).modified;
      } on FileSystemException {
        continue;
      }
      if (now.difference(modified) < minAge) {
        continue;
      }

      if (await _deleteQuietly(entity)) {
        removed++;
      }
    }

    return removed;
  }

  /// 绝对路径（诊断与测试用）。
  Future<File> fileOf(AttachmentRecord record) => _fileOf(record);

  // ---------------------------------------------------------------------------
  // 内部
  // ---------------------------------------------------------------------------

  Future<Directory> _attachmentsDirectory() async {
    final Directory? override = _overrideDir;
    if (override != null) {
      if (!await override.exists()) {
        await override.create(recursive: true);
      }
      return override;
    }

    final Directory base = await _baseDirectory();
    final Directory dir = Directory('${base.path}/$kAttachmentDirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _fileOf(AttachmentRecord record) async {
    // 统一"目录 + 文件名"解析：storage_path 里存的 `attachments/` 前缀只是
    // 说明归属，真实位置始终由 `_attachmentsDirectory()` 决定。这样测试注入
    // 的临时目录和生产目录走的是同一条代码路径，不会有两套逻辑。
    final Directory dir = await _attachmentsDirectory();
    return File('${dir.path}/${_baseName(record.storagePath)}');
  }

  /// 删文件，失败当作"已删除"。用于清理路径，不能让清理动作本身阻断主流程。
  Future<bool> _deleteQuietly(File file) async {
    try {
      if (!await file.exists()) {
        return false;
      }
      await file.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  static String _baseName(String path) {
    final int index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }

  /// `att-<微秒>-<4位随机>`：微秒保证时间上单调，随机位防同一微秒内碰撞。
  static final Random _random = Random.secure();
  static String _newId() {
    final int micros = AppClock.now().microsecondsSinceEpoch;
    final String suffix =
        _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
    return 'att-$micros-$suffix';
  }
}
