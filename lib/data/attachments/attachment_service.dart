/// 图片附件的存储编排（项目二，P4a）。
///
/// ## 这一层解决的问题
///
/// 附件同时管"文件"和"数据库行"，两者必然有不同步的可能。这里只允许一种
/// 残局：**多余的孤儿文件**（能被安全清理），绝不出现常态化的
/// "有记录但文件没了"或"文件在但没记录"。
///
/// ```
/// 导入：查密钥许可 → 校验文件头 → 加密 → 落盘 → 写库 ──失败──> 删文件
/// 读取：解密 → 比对文件头 nonce + 明文 sha256 ──不符──> 报错，不显示错图
/// 删除：删库 → 删文件 ──失败──> 报告待清理，由孤儿清理回收
/// ```
///
/// ## 顺序说明（落盘 / 重命名 / 提交）
///
/// | 步骤 | 动作 | 被杀之后的世界 |
/// |---|---|---|
/// | 1 | 原生层写 `<id>.enc.part` | 只有 `.part`，没记录 → 清理器回收 |
/// | 2 | `.part` 改名成 `<id>.enc` | 只有 `.enc`，没记录 → 清理器回收 |
/// | 3 | 数据库写入记录 | 记录 + 文件都在，一致 |
/// | 4 | 返回成功 | 调用方才开始显示"已添加" |
///
/// 第 2 步用 rename 而不是直接写目标文件名：同一文件系统内的 rename 是原子的，
/// 不会出现"目标文件存在但内容只有一半"。
///
/// ## 删除的三种语义
///
/// - **软删除**：只给安排打标记（进回收站），附件**不动**——安排还能恢复，
///   图片必须跟着回来；
/// - **可撤销删除**：同上，撤销时附件不需要做任何事；
/// - **永久删除**（"永久删除"、清空数据、安排真正消失）：由删除安排的事务
///   先写 `orphaned_at` 痕迹、再删行，启动时 [reconcileOrphans] 据此回收
///   附件行与密文，删不掉的记为待清理、下次启动重试。
///
/// **永久删除不要求调用方逐张删图片**：痕迹由数据库层（`deleteArrangement` /
/// `replaceAll`）自动写下，页面忘记调用也不会留下永久垃圾。
/// [deleteForArrangement] 只是"想立刻腾空间"时的可选加速，不是正确性依赖。
///
/// [delete]、[deleteForArrangement]、[deleteAll] 只服务第三种。
/// **不要在软删除路径上调用它们。**
///
/// ## storage_path 存相对路径
///
/// 应用私有目录的绝对路径在不同安装、不同 Android 版本上都会变
/// （`/data/user/0/...` 与 `/data/data/...`）。存绝对路径 = 重装后全部失效。
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/app_clock.dart';
import '../models/persistence_models.dart';
import '../repositories/repositories.dart';
import '../security/attachment_cipher.dart';
import 'image_header.dart';

/// 附件目录名（在应用支持目录之下）。
const String kAttachmentDirName = 'attachments';

/// 密文扩展名。
const String kAttachmentExtension = '.enc';

/// 界面需要的附件能力（P4b）。
///
/// ## 为什么单独抽一个接口
///
/// [AttachmentService] 的每个方法背后都是**真实文件读写 + 原生加解密**。
/// `flutter test` 跑在 FakeAsync 里，真实 I/O 的 Future 永远不会完成，
/// 界面测试会直接挂住（不是失败，是卡死）。
///
/// 抽成接口之后，界面只依赖这四个方法，测试给一个纯内存实现就能覆盖
/// 全部状态分支；生产环境注入的仍然是 [AttachmentService]。
///
/// 接口刻意保持**窄**：只有界面真正用到的四个动作。清理、对账、扫文件
/// 这些运维动作不进来——界面不该有能力触发它们。
abstract class AttachmentGateway {
  /// 某条安排下的图片，按添加顺序。
  Future<List<AttachmentRecord>> listFor(String arrangementId);

  /// 把一张图加密入库并挂到 [arrangementId] 上。
  Future<AttachmentRecord> importImage({
    required String sourcePath,
    required String fileName,
    required String mimeType,
    String? arrangementId,
  });

  /// 解密读出明文。失败抛 [AttachmentException]，由界面按类型分流。
  Future<Uint8List> readBytes(AttachmentRecord record);

  /// 永久删除一条附件（记录 + 密文）。
  Future<AttachmentCleanupReport> delete(AttachmentRecord record);
}

/// 清理结果。
///
/// [pendingFiles] 非空表示**这次没有清理干净**。调用方必须把它当成
/// "待清理"而不是"已完成"：它们的数据库记录已经删掉了，只能靠启动时
/// 的孤儿清理扫目录回收，而且还要文件已过 1 小时保护窗口、那次删除又成功。
/// 之后一直不启动应用，这些文件就会一直留着——**没有滞留时间上界**。
class AttachmentCleanupReport {
  const AttachmentCleanupReport({
    required this.rowsRemoved,
    required this.filesRemoved,
    this.pendingFiles = const <String>[],
  });

  const AttachmentCleanupReport.empty()
      : rowsRemoved = 0,
        filesRemoved = 0,
        pendingFiles = const <String>[];

  final int rowsRemoved;
  final int filesRemoved;

  /// 本次删除失败的密文文件名（不含路径）。
  final List<String> pendingFiles;

  bool get complete => pendingFiles.isEmpty;

  @override
  String toString() =>
      'AttachmentCleanupReport(rows=$rowsRemoved, files=$filesRemoved, '
      'pending=${pendingFiles.length})';
}

/// 判断某条安排是否还存在。用来识别"安排已经没了、附件还挂着"的孤儿行。
typedef ArrangementExistsProbe = Future<bool> Function(String arrangementId);

/// 删一个文件。默认就是 `File.delete()`。
///
/// 单独抽出来是为了让"删文件失败"这条路径**可测**：Windows 与 Android 上
/// 都很难用跨平台方式稳定制造"文件被占用"，而"删不掉时不能假装删掉了"
/// 恰恰是清理器最需要守住的行为。测试注入一个总是抛
/// [FileSystemException] 的实现即可。
typedef AttachmentFileDeleter = Future<void> Function(File file);

/// 附件存储服务。
///
/// 实现 [AttachmentGateway]（界面用到的四个动作），另外还提供对账、扫文件、
/// 清空这些运维动作——那些只给启动流程与「数据管理」用，界面拿不到。
class AttachmentService implements AttachmentGateway {
  AttachmentService({
    required AttachmentRepository repository,
    AttachmentCipher? cipher,
    Future<Directory> Function()? baseDirectory,
    DateTime Function()? clock,
    Directory? overrideAttachmentsDirectory,
    AttachmentFileDeleter? fileDeleter,
  })  : _repository = repository,
        _cipher = cipher ?? PlatformAttachmentCipher(),
        _baseDirectory = baseDirectory ?? getApplicationSupportDirectory,
        _clock = clock ?? AppClock.now,
        _overrideDir = overrideAttachmentsDirectory,
        _fileDeleter = fileDeleter;

  final AttachmentRepository _repository;
  final AttachmentCipher _cipher;
  final Future<Directory> Function() _baseDirectory;
  final DateTime Function() _clock;
  final Directory? _overrideDir;
  final AttachmentFileDeleter? _fileDeleter;

  /// 只认自己写的文件名。
  ///
  /// 清理器**绝不能**删这个目录里的任意文件：目录里可能有人放别的临时文件，
  /// 或者将来别的功能共用这个目录。只删匹配 `att-<微秒>-<4位hex>.enc(.part)`
  /// 的文件，其余一律不动。
  static final RegExp _ownFilePattern =
      RegExp(r'^att-\d+-[0-9a-f]{4}\.enc(\.part)?$');

  /// 运行期实例。
  ///
  /// 与 `ArrangementStore.instance` 同一套思路：页面不自己造服务，
  /// 由启动流程注入一个配置好的实例。这样"清空数据"这类入口能拿到
  /// 同一个 service，不必层层传参。
  static AttachmentService? _runtime;

  static AttachmentService? get maybeRuntime => _runtime;

  static void attachRuntime(AttachmentService service) {
    _runtime = service;
  }

  @visibleForTesting
  static void detachRuntimeForTest() {
    _runtime = null;
  }

  /// 列表：某条安排下的图片，按创建时间升序（就是用户添加的顺序）。
  Future<List<AttachmentRecord>> listFor(String arrangementId) {
    return _repository.forArrangement(arrangementId);
  }

  /// 当前密钥状态。给"数据管理"页做诊断用。
  Future<AttachmentKeyStatus> keyStatus() => _cipher.keyStatus();

  /// 现在是否允许创建新的附件密钥。
  ///
  /// 只有**没有任何历史附件**时才算"首次使用"。判据三条，任一成立就不许建：
  ///
  /// 1. 密钥状态是 invalid（条目在但取不出材料，属于永久失效）；
  /// 2. 数据库里有附件记录；
  /// 3. 附件目录里已经有本功能的密文文件（记录可能被误删，但文件是证据）。
  ///
  /// 为什么这么保守：密钥一旦丢失，悄悄建一把新的会让"所有旧图片永久
  /// 解不开"变成"新图片好用、旧图片报损坏"。用户会以为是某张图片坏了，
  /// 实际是不可恢复的密钥丢失。宁可明确失败，也不能掩盖。
  Future<bool> canCreateKey() async {
    final AttachmentKeyStatus status = await _cipher.keyStatus();
    if (status == AttachmentKeyStatus.invalid) {
      return false;
    }
    if (status == AttachmentKeyStatus.available) {
      // 已有可用密钥，不存在"创建"这件事。
      return true;
    }

    if ((await _repository.loadAll()).isNotEmpty) {
      return false;
    }

    final Directory dir = await _attachmentsDirectory();
    try {
      await for (final FileSystemEntity entity in dir.list()) {
        if (entity is File && _ownFilePattern.hasMatch(_baseName(entity.path))) {
          return false;
        }
      }
    } on FileSystemException {
      // 读不了目录就不能断定"没有历史附件"，保守拒绝。
      return false;
    }
    return true;
  }

  /// 把 [sourcePath] 处的图片加密保存并登记。
  ///
  /// [sourcePath] 通常是相册/缓存里的明文文件，**不会被删除**。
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
      throw const AttachmentException(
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

    await _verifyImageHeader(source);

    final Directory dir = await _attachmentsDirectory();
    final String id = _newId();
    final String relativePath = '$kAttachmentDirName/$id$kAttachmentExtension';
    final File target = File('${dir.path}/$id$kAttachmentExtension');

    // 许可在这里一次性判定：允许才可能在原生层创建密钥。
    final bool allowCreateKey = await canCreateKey();

    final EncryptedAttachment encrypted;
    try {
      encrypted = await _cipher.encryptFile(
        sourcePath: sourcePath,
        targetPath: target.path,
        allowCreateKey: allowCreateKey,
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
      // 存**明文**大小，这才是用户理解的"图片多大"。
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
  /// 除了 GCM 认证标签（防篡改），还额外比对：
  /// - **文件头 nonce** 与记录里的 nonce：不一致说明记录指向了另一个文件；
  /// - **明文 sha256** 与记录里的哈希：不一致说明内容不是这条记录的图。
  ///
  /// 这两种情况下 GCM 都可能顺利解开（密文本身合法），所以必须单独比对，
  /// 否则用户会看到一张"别人的图"而毫无提示。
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
        '这张图片的加密参数与记录不一致，无法显示。',
      );
    }
    if (decrypted.sha256 != record.sha256) {
      throw const AttachmentException(
        AttachmentFailure.authTagFailed,
        '这张图片的内容与记录不一致，无法显示。',
      );
    }

    return decrypted.bytes;
  }

  /// 永久删除一条附件：先删记录，再删文件。
  ///
  /// 记录不存在时直接返回（幂等）——重复删除不该报错。
  /// 文件删不掉**不抛异常**，但会出现在 [AttachmentCleanupReport.pendingFiles]
  /// 里，调用方不能把它当成清理完成。
  Future<AttachmentCleanupReport> delete(AttachmentRecord record) async {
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

    final bool? removed = await _tryRemove(file);
    return AttachmentCleanupReport(
      rowsRemoved: 1,
      filesRemoved: removed == true ? 1 : 0,
      pendingFiles:
          removed == false ? <String>[_baseName(file.path)] : const <String>[],
    );
  }

  /// 永久删除某条安排下的全部附件（安排被真正删除时调用）。
  ///
  /// **软删除安排不能用这个**——回收站里的安排要能恢复，图片必须还在。
  Future<AttachmentCleanupReport> deleteForArrangement(String arrangementId) async {
    final List<AttachmentRecord> records =
        await _repository.forArrangement(arrangementId);
    return _deleteMany(records);
  }

  /// 永久删除全部附件（「清空数据」时调用）。
  Future<AttachmentCleanupReport> deleteAll() async {
    final List<AttachmentRecord> records = await _repository.loadAll();
    return _deleteMany(records);
  }

  /// 对账：把"已经失去归属"的附件连同密文一起回收。
  ///
  /// ## 两种"没有关联安排"必须分开
  ///
  /// `attachments.arrangement_id` 的外键是 `ON DELETE SET NULL`：安排被永久删除时
  /// 附件行不会消失，只把这一列置空。而"刚导入、还没决定挂哪条安排"也是空。
  /// 单看这一列**区分不出来**，早先的实现因此只能一律跳过，结果就是
  /// **永久删除安排后图片永远留在手机里**。
  ///
  /// 现在靠 `orphaned_at` 这个痕迹区分（见 [AttachmentRecord.orphanedAt]）：
  ///
  /// | arrangement_id | orphaned_at | 判定 |
  /// |---|---|---|
  /// | 非空 | — | 去问安排还在不在；不在就是孤儿（兜住绕过仓储的删除） |
  /// | 空 | 空 | **合法的未关联附件，保留** |
  /// | 空 | 非空 | 原安排已被永久删除，**回收** |
  ///
  /// 痕迹由删除安排的事务写下（先 UPDATE 再 DELETE），不依赖页面调用者
  /// 记得逐张删图片。所以调用方漏调多少次都不会留下永久垃圾。
  ///
  /// 探不明白（查询抛异常）时保守跳过：删错一个有主的附件，
  /// 比留一个孤儿严重得多。
  Future<AttachmentCleanupReport> reconcileOrphans({
    required ArrangementExistsProbe arrangementExists,
  }) async {
    final List<AttachmentRecord> records = await _repository.loadAll();
    final List<AttachmentRecord> orphans = <AttachmentRecord>[];

    for (final AttachmentRecord record in records) {
      final String? arrangementId = record.arrangementId;

      if (arrangementId == null) {
        // 关键判断：没有关联安排，但曾经有过 → 安排被永久删除了，回收。
        // 从未关联过 → 合法状态，必须保留（否则刚导入还没挂上去的图会被删）。
        if (record.orphanedAt != null) {
          orphans.add(record);
        }
        continue;
      }

      bool exists;
      try {
        exists = await arrangementExists(arrangementId);
      } catch (_) {
        // 探不明白就当它还在。删错一个有主的附件，比留一个孤儿严重得多。
        continue;
      }
      if (!exists) {
        orphans.add(record);
      }
    }

    if (orphans.isEmpty) {
      return const AttachmentCleanupReport.empty();
    }
    return _deleteMany(orphans);
  }

  /// 清理没人引用的文件。
  ///
  /// 触发时机：应用启动。单个文件删不掉不抛异常——启动流程不该因为
  /// 一个清不掉的旧文件就失败，但会记进 [AttachmentCleanupReport.pendingFiles]。
  ///
  /// [minAge] 是保护窗口：刚写下但还没入库的文件（正在导入）不能被当成
  /// 孤儿删掉，所以只清理"修改时间早于这个时长"的文件。
  Future<AttachmentCleanupReport> purgeOrphans({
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
    final List<String> pending = <String>[];

    final List<FileSystemEntity> entries;
    try {
      entries = await dir.list().toList();
    } on FileSystemException {
      return const AttachmentCleanupReport.empty();
    }

    for (final FileSystemEntity entity in entries) {
      if (entity is! File) {
        continue;
      }
      final String name = _baseName(entity.path);

      // 不是本功能写的文件 → 一律不碰。
      if (!_ownFilePattern.hasMatch(name)) {
        continue;
      }
      if (referenced.contains(name)) {
        continue;
      }

      final DateTime modified;
      try {
        modified = (await entity.stat()).modified;
      } on FileSystemException {
        continue;
      }
      if (now.difference(modified) < minAge) {
        // 可能是正在导入的半成品，留着。
        continue;
      }

      if (await _deleteQuietly(entity)) {
        removed++;
      } else {
        pending.add(name);
      }
    }

    return AttachmentCleanupReport(
      rowsRemoved: 0,
      filesRemoved: removed,
      pendingFiles: pending,
    );
  }

  /// 绝对路径（诊断与测试用）。
  Future<File> fileOf(AttachmentRecord record) => _fileOf(record);

  // ---------------------------------------------------------------------------
  // 内部
  // ---------------------------------------------------------------------------

  /// 用文件头确认"确实是支持的图片"，并拦住像素尺寸异常的"解压炸弹"。
  Future<void> _verifyImageHeader(File source) async {
    Uint8List head;
    try {
      final RandomAccessFile handle = await source.open();
      try {
        final int length = await handle.length();
        final int readBytes = length < kImageProbeBytes ? length : kImageProbeBytes;
        head = await handle.read(readBytes);
      } finally {
        await handle.close();
      }
    } on FileSystemException catch (error) {
      throw AttachmentException(
        AttachmentFailure.io,
        '无法读取图片内容，请重试。',
        cause: error,
      );
    }

    final ImageHeader? header = probeImageHeader(head);
    if (header == null) {
      throw const AttachmentException(
        AttachmentFailure.unsupportedType,
        '这个文件不是可识别的图片（支持 JPG / PNG / GIF / WebP）。',
      );
    }
    if (header.isTooLarge) {
      throw const AttachmentException(
        AttachmentFailure.tooLarge,
        '图片的像素尺寸过大，请压缩或缩小后再添加。',
      );
    }
  }

  Future<AttachmentCleanupReport> _deleteMany(
    List<AttachmentRecord> records,
  ) async {
    int rows = 0;
    int files = 0;
    final List<String> pending = <String>[];

    for (final AttachmentRecord record in records) {
      final File file = await _fileOf(record);
      try {
        await _repository.delete(record.id);
        rows++;
      } catch (error) {
        // 这条记录没删掉：不碰它的文件，交给调用方整体重试。
        throw AttachmentException(
          AttachmentFailure.database,
          '图片记录没有删除成功，请重试。',
          cause: error,
        );
      }

      final bool? ok = await _tryRemove(file);
      if (ok == true) {
        files++;
      } else if (ok == false) {
        pending.add(_baseName(file.path));
      }
    }

    return AttachmentCleanupReport(
      rowsRemoved: rows,
      filesRemoved: files,
      pendingFiles: pending,
    );
  }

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
    // 真实位置始终由 `_attachmentsDirectory()` 决定，storage_path 里的
    // `attachments/` 前缀只是说明归属。这样测试注入的临时目录和生产目录
    // 走的是同一条代码路径，不会有两套逻辑。
    final Directory dir = await _attachmentsDirectory();
    return File('${dir.path}/${_baseName(record.storagePath)}');
  }

  /// 删文件：`true` 删掉了，`false` 删失败，`null` 本来就不存在。
  ///
  /// 只有真的删掉了才返回 `true`——调用方据此决定要不要记"待清理"。
  /// 把"删失败"错误地报成"已清理"，用户就永远不知道空间没释放出来。
  Future<bool?> _tryRemove(File file) async {
    try {
      if (!await file.exists()) {
        return null;
      }
      final AttachmentFileDeleter? deleter = _fileDeleter;
      if (deleter != null) {
        await deleter(file);
      } else {
        await file.delete();
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// 清理路径用：不关心是"删掉了"还是"本来就没有"。
  Future<bool> _deleteQuietly(File file) async {
    final bool? result = await _tryRemove(file);
    return result ?? false;
  }

  /// 取文件名。
  ///
  /// 两种分隔符都要认：Android 上是 `/`，Windows（测试运行环境）上是 `\`。
  /// 只认 `/` 会让 `_ownFilePattern` 匹配到整条路径而永远失败——
  /// 表现出来是"清理器一个文件都不删"，而且不报错，很容易漏掉。
  static String _baseName(String path) {
    final int slash = path.lastIndexOf('/');
    final int backslash = path.lastIndexOf('\\');
    final int index = slash > backslash ? slash : backslash;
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
