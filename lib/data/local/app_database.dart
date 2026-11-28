/// 数据库的打开、关闭与错误分类（项目二，P2 起接入 SQLCipher）。
///
/// ## 这个类只干四件事
///
/// 1. 拼出数据库路径（应用私有目录，不放外部存储）；
/// 2. 用正确的密钥打开，并在需要升级时**先备份**再升级；
/// 3. 把底层异常翻译成能展示给用户的 [DatabaseOpenFailure]；
/// 4. 提供事务封装。
///
/// 它**不认识**任何业务表，也不做查询——那是 DAO 的事。
///
/// ## 一条铁律：打不开就不动原文件
///
/// 打开失败时绝不 `deleteDatabase`、绝不重建空库。用户的任务数据只有这一份，
/// "清空重来"是最省事也最不可接受的修复方式。失败时保留原文件、给出备份路径、
/// 让用户决定下一步。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as sqlcipher;

import 'database_schema.dart';
import 'migrations.dart';

/// 打开数据库失败的原因。
///
/// 分类的意义在于**给用户不同的下一步**：
/// - [keyUnavailable]：Keystore 里的密钥没了或被重置，重装才能恢复；
/// - [unreadable]：密钥不对或文件损坏，二者无法从异常里区分；
/// - [versionTooNew]：装过更新的版本，需要升级应用而不是删数据库；
/// - [io]：磁盘/权限问题，重试可能有用。
enum DatabaseOpenReason {
  /// Keystore 中的包裹密钥不可用（被系统清除、指纹变更、用户锁屏策略变化）。
  keyUnavailable,

  /// 有文件但打不开：密码不对，或文件损坏。**不自动删除**。
  unreadable,

  /// 数据库结构版本高于当前应用。
  versionTooNew,

  /// 首次建库失败、磁盘写入失败等 IO 问题。
  io,
}

/// 打开/升级数据库失败。面向用户与日志都可安全展示（不含密钥、不含原文）。
class DatabaseOpenFailure implements Exception {
  const DatabaseOpenFailure(
    this.reason,
    this.message, {
    this.technicalDetail,
    this.backupPath,
  });

  final DatabaseOpenReason reason;

  /// 给用户看的一句话。
  final String message;

  /// 给排查用：异常类型与 SQLite 错误码。**不含 SQL 语句、不含数据**。
  final String? technicalDetail;

  /// 升级前自动备份的文件路径（如果有）。
  final String? backupPath;

  @override
  String toString() => 'DatabaseOpenFailure(${reason.name}): $message';
}

/// 打开好的数据库句柄。
class AppDatabase {
  AppDatabase._(this.db, this.path);

  /// 底层句柄。DAO 用它执行语句；业务层不要直接持有。
  final Database db;

  /// 数据库文件的绝对路径（已在应用私有目录内）。
  final String path;

  /// 进程内唯一实例。`null` 表示还没打开。
  static AppDatabase? _instance;

  /// 已打开的实例；未打开时为 null。
  ///
  /// 供 DAO/Repository 在运行期取用。启动阶段必须先 `await open`。
  static AppDatabase? get instance => _instance;

  /// 默认数据库文件名。
  static const String fileName = 'taskflow.db';

  /// 是否已打开。
  static bool get isOpen => _instance != null;

  /// 打开（或复用）数据库。
  ///
  /// [password] 为空表示**不加密**——只允许在单元测试与诊断工具里出现。
  /// 正式构建由 `AppBootstrap` 从 Keystore 取密钥后传入，绝不硬编码。
  ///
  /// [factory] 用于测试注入 `databaseFactoryFfi`；正式运行走 SQLCipher 工厂。
  static Future<AppDatabase> open({
    required String password,
    String? path,
    DatabaseFactory? factory,
    int schemaVersion = kSchemaVersion,
    Map<int, MigrationScript> migrations = kMigrations,
  }) async {
    if (_instance != null) {
      return _instance!;
    }

    final String dbPath = path ?? '${await sqlcipher.getDatabasesPath()}/$fileName';
    final File file = File(dbPath);
    final bool existed = await file.exists() && await file.length() > 0;

    // 只有"文件已存在"才需要备份：新装用户没有可丢的数据。
    String? backupPath;
    if (existed && await _needsUpgrade(dbPath, schemaVersion)) {
      backupPath = await _backup(dbPath);
    }

    final DatabaseFactory dbFactory = factory ?? sqlcipher.databaseFactory;

    try {
      final Database db = await dbFactory.openDatabase(
        dbPath,
        options: sqlcipher.SqlCipherOpenDatabaseOptions(
          version: schemaVersion,
          password: password.isEmpty ? null : password,
          onConfigure: (Database db) async {
            // 外键约束默认是关的。附件与安排之间的引用靠它兜底。
            await db.execute('PRAGMA foreign_keys = ON');
          },
          onCreate: (Database db, int version) async {
            for (final String statement in kCreateTableStatements) {
              await db.execute(statement);
            }
            await _writeInitialMetadata(db);
          },
          onUpgrade: (Database db, int oldVersion, int newVersion) async {
            try {
              await runMigrations(
                db,
                from: oldVersion,
                to: newVersion,
                migrations: migrations,
              );
              await _setMetadata(db, MetadataKeys.schemaVersion, '$newVersion');
            } on MigrationFailure {
              // 交给外层统一翻译；sqflite 会回滚本次 onUpgrade 事务。
              rethrow;
            }
          },
          onDowngrade: (Database db, int oldVersion, int newVersion) async {
            throw MigrationFailure(
              '数据库结构版本($oldVersion)高于当前应用($newVersion)，已停止打开。',
              fromVersion: oldVersion,
              toVersion: newVersion,
            );
          },
        ),
      );

      final AppDatabase opened = AppDatabase._(db, dbPath);
      _instance = opened;
      await _writeSchemaSidecar(dbPath, schemaVersion);
      return opened;
    } catch (error, stack) {
      throw _translate(error, stack, existed: existed, backupPath: backupPath);
    }
  }

  /// 关闭并清空单例（测试与"退出应用"用）。
  Future<void> close() async {
    await db.close();
    if (identical(_instance, this)) {
      _instance = null;
    }
  }

  /// 在一个事务里执行 [action]。
  ///
  /// 需求里"不能只完成一半"的七类操作，都在这一层被包成事务：
  /// 消息转安排、安排删除、回收站恢复、永久删除、完成安排、改时间、附件增删。
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) {
    return db.transaction<T>(action);
  }

  /// 供 DAO 直接执行语句（不需要事务时）。
  DatabaseExecutor get executor => db;

  // ---------------------------------------------------------------------------
  // 备份与版本旁路
  // ---------------------------------------------------------------------------

  /// 与数据库同目录的明文旁路文件，只写 schema 版本号。
  ///
  /// ## 为什么需要它
  ///
  /// SQLCipher 库的头部是加密的，**打开前读不到 `user_version`**，
  /// 也就无法在打开前判断"这次是否要升级、要不要先备份"。
  /// 所以在旁边放一个只含版本号的小文件（不含任何用户数据）。
  /// 它丢失或损坏时按"需要备份"处理——多备份一次无害，漏备份才致命。
  static String _sidecarPath(String dbPath) => '$dbPath.schema';

  static Future<bool> _needsUpgrade(String dbPath, int schemaVersion) async {
    final File sidecar = File(_sidecarPath(dbPath));
    if (!await sidecar.exists()) {
      return true;
    }
    try {
      final int? recorded = int.tryParse((await sidecar.readAsString()).trim());
      if (recorded == null) {
        return true;
      }
      return recorded < schemaVersion;
    } on FileSystemException {
      return true;
    }
  }

  static Future<void> _writeSchemaSidecar(String dbPath, int schemaVersion) async {
    try {
      await File(_sidecarPath(dbPath)).writeAsString('$schemaVersion', flush: true);
    } on FileSystemException {
      // 写不进去不影响使用，下次启动会多备份一次。
    }
  }

  /// 升级前复制一份原库。保留**最近三份**，更早的自动清理。
  ///
  /// 备份文件同样被 SQLCipher 加密（它是原文件的逐字节副本），
  /// 所以不需要额外加密。
  static Future<String?> _backup(String dbPath) async {
    try {
      final File source = File(dbPath);
      if (!await source.exists()) {
        return null;
      }
      final String stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .substring(0, 19);
      final String target = '$dbPath.bak.$stamp';
      await source.copy(target);
      await _pruneBackups(dbPath);
      return target;
    } on FileSystemException {
      return null;
    }
  }

  static Future<void> _pruneBackups(String dbPath) async {
    try {
      final Directory dir = File(dbPath).parent;
      final List<File> backups = dir
          .listSync()
          .whereType<File>()
          .where((File f) => f.path.startsWith('$dbPath.bak.'))
          .toList()
        ..sort((File a, File b) => a.path.compareTo(b.path));
      while (backups.length > 3) {
        await backups.removeAt(0).delete();
      }
    } on FileSystemException {
      // 清理失败不影响主流程。
    }
  }

  // ---------------------------------------------------------------------------
  // 元信息
  // ---------------------------------------------------------------------------

  static Future<void> _writeInitialMetadata(DatabaseExecutor db) async {
    final String now = DateTime.now().toIso8601String();
    Future<void> put(String key, String value) => db.insert(
          Tables.schemaMetadata,
          <String, Object?>{'key': key, 'value': value, 'updated_at': now},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
    await put(MetadataKeys.installId, _randomHex(16));
    await put(MetadataKeys.createdAt, now);
    await put(MetadataKeys.schemaVersion, '$kSchemaVersion');
  }

  static Future<void> _setMetadata(
    DatabaseExecutor db,
    String key,
    String value,
  ) {
    return db.insert(
      Tables.schemaMetadata,
      <String, Object?>{
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static String _randomHex(int bytes) {
    final Random random = Random.secure();
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < bytes; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  // ---------------------------------------------------------------------------
  // 错误翻译
  // ---------------------------------------------------------------------------

  /// 把任意底层异常翻译成 [DatabaseOpenFailure]。
  ///
  /// 判断顺序有讲究：
  /// 1. 迁移失败（版本问题）优先——它是我们自己抛的，语义最明确；
  /// 2. 剩下的一律归到"打不开"，不猜是密钥错还是文件坏。
  ///    这两者在 SQLCipher 里都表现为 "file is not a database"，
  ///    硬要区分只能靠试错，而试错意味着**用错误密钥反复打开用户的库**，
  ///    徒增风险且没有实际收益。
  static DatabaseOpenFailure _translate(
    Object error,
    StackTrace stack, {
    required bool existed,
    String? backupPath,
  }) {
    final String detail = _safeDetail(error);

    if (error is MigrationFailure) {
      return DatabaseOpenFailure(
        DatabaseOpenReason.versionTooNew,
        '数据库结构版本与当前应用不匹配，已停止打开以免写坏数据。',
        technicalDetail: detail,
        backupPath: backupPath,
      );
    }

    if (error is FileSystemException) {
      return DatabaseOpenFailure(
        DatabaseOpenReason.io,
        '无法访问本地数据库文件，请检查存储空间后重试。',
        technicalDetail: detail,
        backupPath: backupPath,
      );
    }

    if (!existed) {
      return DatabaseOpenFailure(
        DatabaseOpenReason.io,
        '首次创建本地数据库失败，请检查存储权限与空间后重试。',
        technicalDetail: detail,
        backupPath: backupPath,
      );
    }

    return DatabaseOpenFailure(
      DatabaseOpenReason.unreadable,
      '本地数据库打不开：密钥不匹配或文件已损坏。原文件已保留，不会被覆盖。',
      technicalDetail: detail,
      backupPath: backupPath,
    );
  }

  /// 只保留异常类型与错误码，**丢弃消息正文**。
  ///
  /// sqflite 的异常消息里可能带 SQL 片段或表名，虽然不含用户原文，
  /// 但也没有必要出现在日志里。这里只留"是什么错"，便于对照排查。
  static String _safeDetail(Object error) {
    if (error is DatabaseException) {
      final bool noTable = error.isNoSuchTableError();
      return 'DatabaseException(noSuchTable=$noTable)';
    }
    final String name = error.runtimeType.toString();
    if (kDebugMode) {
      // 调试构建保留更多线索，仍然截断，避免把整段 SQL 打出去。
      final String text = error.toString();
      final String clipped = text.length > 200 ? '${text.substring(0, 200)}…' : text;
      return '$name: $clipped';
    }
    return name;
  }
}
