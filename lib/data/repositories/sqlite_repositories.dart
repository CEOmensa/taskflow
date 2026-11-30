/// SQLite 实现（项目二，P1–P2）。
///
/// ## 一个上下文，四个仓储
///
/// 四个实现共享同一个 [SqliteDatabaseContext]：同一个 `Database`、同一个
/// `ArrangementDao`、同一个变更广播流。这样"消息仓储"和"安排仓储"看到的
/// 必然是同一份数据——分别 new 一个 DAO 也不会出错，但共享上下文能让
/// 变更通知只有一条链路。
///
/// ## 加密在哪里
///
/// 这一层**完全不知道加密的存在**。它拿到的是一个已经打开的 `Database`
/// （由 [AppDatabase] 用 SQLCipher 打开）。所以以后换加密方案，
/// 这里一行不用改；反过来，这里的任何 SQL 都跑在加密库上。
library;

import 'dart:async';

import 'package:sqflite_common/sqlite_api.dart';

import '../../shared/models/arrangement.dart';
import '../local/arrangement_dao.dart';
import '../local/database_schema.dart';
import '../models/notification_receipt.dart';
import '../models/persistence_models.dart';
import 'repositories.dart';

/// 共享的数据库上下文。
class SqliteDatabaseContext {
  SqliteDatabaseContext(this.db) : arrangements = ArrangementDao(db);

  final Database db;
  final ArrangementDao arrangements;

  /// 变更广播。`broadcast` 保证没有订阅者时也不会卡住写入。
  final StreamController<RepositoryChange> changeController =
      StreamController<RepositoryChange>.broadcast();

  void emit(RepositoryChange change) {
    if (!changeController.isClosed) {
      changeController.add(change);
    }
  }

  Future<void> dispose() async {
    await changeController.close();
  }
}

// ---------------------------------------------------------------------------
// 安排 + 消息
// ---------------------------------------------------------------------------

/// 安排域与消息域的实现。
///
/// 两个接口共用一个类，是因为它们读的是**同一张表**；
/// 分成两个类只会让"消息改了、安排没收到通知"这种问题有机会出现。
class SqliteArrangementRepository implements ArrangementRepository, MessageRepository {
  SqliteArrangementRepository(this._context);

  final SqliteDatabaseContext _context;

  Database get _db => _context.db;

  @override
  Stream<RepositoryChange> get changes => _context.changeController.stream;

  @override
  Future<List<Arrangement>> loadAll() => _context.arrangements.loadAll();

  @override
  Future<Arrangement?> findById(String id) => _context.arrangements.findById(id);

  @override
  Future<Arrangement?> findByMessageId(String messageId) =>
      _context.arrangements.findByMessageId(messageId);

  @override
  Future<void> save(Arrangement arrangement, {double? sortIndex}) async {
    await _context.arrangements.upsert(arrangement, sortIndex: sortIndex);
    _context.emit(RepositoryChange(
      entityType: 'arrangement',
      entityId: arrangement.id,
      kind: RepositoryChangeKind.updated,
    ));
  }

  @override
  Future<void> saveAll(List<Arrangement> items) async {
    if (items.isEmpty) {
      return;
    }
    await _context.arrangements.insertAll(items);
    for (final Arrangement item in items) {
      _context.emit(RepositoryChange(
        entityType: 'arrangement',
        entityId: item.id,
        kind: RepositoryChangeKind.inserted,
      ));
    }
  }

  @override
  Future<void> replaceAll(List<Arrangement> items) async {
    await _context.arrangements.replaceAll(items);
    _context.emit(const RepositoryChange(
      entityType: 'arrangement',
      entityId: '*',
      kind: RepositoryChangeKind.replaced,
    ));
  }

  @override
  Future<void> delete(String id) async {
    // 自己开事务，把"打孤儿标记 + 删行"绑在一起。
    // 不这样做的话，直接删行会让附件悄悄变成无主记录，永远清不掉。
    await _db.transaction((Transaction txn) async {
      await markAttachmentsOrphaned(txn, id);
      await txn.delete(
        Tables.arrangements,
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
    _context.emit(RepositoryChange(
      entityType: 'arrangement',
      entityId: id,
      kind: RepositoryChangeKind.deleted,
    ));
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    await _context.arrangements.reorderAll(idsInOrder);
    _context.emit(const RepositoryChange(
      entityType: 'arrangement',
      entityId: '*',
      kind: RepositoryChangeKind.replaced,
    ));
  }

  @override
  Future<T> runInTransaction<T>(Future<T> Function(DataTransaction txn) action) {
    return _db.transaction<T>((Transaction txn) {
      return action(SqliteDataTransaction(txn));
    });
  }

  @override
  Future<void> dispose() => _context.dispose();

  // ---- MessageRepository ----

  @override
  Future<List<Arrangement>> loadMessages() async {
    return _context.arrangements
        .loadAll()
        .then((List<Arrangement> all) =>
            all.where((Arrangement a) => a.hasMessage).toList(growable: false));
  }

  @override
  Future<List<Arrangement>> messagesInState(MessageState state) =>
      _context.arrangements.findMessagesByState(state);

  @override
  Future<Arrangement?> findMessage(String messageId) =>
      _context.arrangements.findByMessageId(messageId);

  // `MessageRepository.save` 只要求 `save(Arrangement)`，
  // 上面的 `save(Arrangement, {double? sortIndex})` 签名更宽，同时满足两个接口，
  // 不需要再写一个同名方法（写了反而会变成两个互相递归的入口）。
}

// ---------------------------------------------------------------------------
// 事务作用域
// ---------------------------------------------------------------------------

/// [DataTransaction] 的 SQLite 实现。
///
/// 只在 [SqliteArrangementRepository.runInTransaction] 里被构造，
/// 生命周期等于一次 `db.transaction`。
class SqliteDataTransaction implements DataTransaction {
  SqliteDataTransaction(this._txn);

  final Transaction _txn;

  @override
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex}) {
    return ArrangementWriter.upsert(_txn, arrangement, sortIndex: sortIndex);
  }

  @override
  Future<void> deleteArrangement(String id) async {
    // 先打孤儿标记，再删这一行。
    //
    // 顺序不能反：外键是 ON DELETE SET NULL，行一删掉，这批附件的
    // arrangement_id 立刻变空，就再也找不出"它们原来挂在哪条安排上"。
    // 两步都在调用方的事务里，要么一起提交，要么一起回滚——
    // 不会出现"标记写了、安排没删"（下次启动误清图片）这种半截状态。
    await markAttachmentsOrphaned(_txn, id);
    await _txn.delete(
      Tables.arrangements,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    if (idsInOrder.isEmpty) {
      return;
    }
    // 放在同一个事务里：只更新排序值，不动其他列，也不刷新 updated_at。
    final Batch batch = _txn.batch();
    for (int i = 0; i < idsInOrder.length; i++) {
      batch.rawUpdate(
        'UPDATE ${Tables.arrangements} SET sort_index = ? WHERE id = ?',
        <Object?>[i.toDouble(), idsInOrder[i]],
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> saveAttachment(AttachmentRecord record) {
    return _txn.insert(
      Tables.attachments,
      attachmentToRow(record),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteAttachment(String id) {
    return _txn.delete(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  @override
  Future<void> appendLog(OperationLogEntry entry) {
    return _txn.insert(Tables.operationLogs, logToRow(entry));
  }

  @override
  Future<void> putSetting(String key, String value) {
    return _txn.insert(
      Tables.appSettings,
      <String, Object?>{
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> saveNotificationReceipt(NotificationReceipt receipt) {
    // **必须用调用方的事务**（`_txn`），不能另开 `_db.insert`：
    // 消息行与回执要一起成功或一起失败，否则下一次同标识的新通知
    // 会因为查不到回执而被当成重复吞掉。
    return _txn.insert(
      NotificationReceipt.table,
      receipt.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}

// ---------------------------------------------------------------------------
// 附件
// ---------------------------------------------------------------------------

class SqliteAttachmentRepository implements AttachmentRepository {
  SqliteAttachmentRepository(this._context);

  final SqliteDatabaseContext _context;

  Database get _db => _context.db;

  @override
  Future<List<AttachmentRecord>> loadAll() async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.attachments,
      orderBy: 'created_at ASC',
    );
    return rows.map(attachmentFromRow).toList(growable: false);
  }

  @override
  Future<List<AttachmentRecord>> forArrangement(String arrangementId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.attachments,
      where: 'arrangement_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[arrangementId],
      orderBy: 'created_at ASC',
    );
    return rows.map(attachmentFromRow).toList(growable: false);
  }

  @override
  Future<AttachmentRecord?> findById(String id) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : attachmentFromRow(rows.first);
  }

  @override
  Future<void> save(AttachmentRecord record) async {
    await _db.insert(
      Tables.attachments,
      attachmentToRow(record),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _context.emit(RepositoryChange(
      entityType: 'attachment',
      entityId: record.id,
      kind: RepositoryChangeKind.updated,
    ));
  }

  @override
  Future<void> delete(String id) async {
    await _db.delete(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    _context.emit(RepositoryChange(
      entityType: 'attachment',
      entityId: id,
      kind: RepositoryChangeKind.deleted,
    ));
  }

  @override
  Future<void> deleteForArrangement(String arrangementId) async {
    await _db.delete(
      Tables.attachments,
      where: 'arrangement_id = ?',
      whereArgs: <Object?>[arrangementId],
    );
    _context.emit(RepositoryChange(
      entityType: 'attachment',
      entityId: arrangementId,
      kind: RepositoryChangeKind.replaced,
    ));
  }
}

// ---------------------------------------------------------------------------
// 设置
// ---------------------------------------------------------------------------

class SqliteSettingsRepository implements SettingsRepository {
  SqliteSettingsRepository(this._context);

  final SqliteDatabaseContext _context;

  Database get _db => _context.db;

  @override
  Future<String?> read(String key) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.appSettings,
      columns: <String>['value'],
      where: 'key = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  Future<void> write(String key, String value) async {
    await _db.insert(
      Tables.appSettings,
      <String, Object?>{
        'key': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> remove(String key) async {
    await _db.delete(
      Tables.appSettings,
      where: 'key = ?',
      whereArgs: <Object?>[key],
    );
  }

  @override
  Future<Map<String, String>> readAll() async {
    final List<Map<String, Object?>> rows = await _db.query(Tables.appSettings);
    return <String, String>{
      for (final Map<String, Object?> row in rows)
        row['key'] as String: (row['value'] as String?) ?? '',
    };
  }
}

// ---------------------------------------------------------------------------
// 操作日志
// ---------------------------------------------------------------------------

class SqliteOperationLogRepository implements OperationLogRepository {
  SqliteOperationLogRepository(this._context);

  final SqliteDatabaseContext _context;

  Database get _db => _context.db;

  @override
  Future<void> append(OperationLogEntry entry) async {
    await _db.insert(Tables.operationLogs, logToRow(entry));
  }

  @override
  Future<List<OperationLogEntry>> recent({int limit = 100}) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.operationLogs,
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return rows.map(logFromRow).toList(growable: false);
  }

  @override
  Future<List<OperationLogEntry>> forEntity(
    String entityType,
    String entityId,
  ) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.operationLogs,
      where: 'entity_type = ? AND entity_id = ?',
      whereArgs: <Object?>[entityType, entityId],
      orderBy: 'created_at DESC, id DESC',
    );
    return rows.map(logFromRow).toList(growable: false);
  }

  @override
  Future<int> purgeOlderThan(DateTime cutoff) {
    return _db.delete(
      Tables.operationLogs,
      where: 'created_at < ?',
      whereArgs: <Object?>[cutoff.toIso8601String()],
    );
  }
}

// ---------------------------------------------------------------------------
// 行映射（附件 / 日志）
// ---------------------------------------------------------------------------

Map<String, Object?> attachmentToRow(AttachmentRecord record) {
  return <String, Object?>{
    'id': record.id,
    'arrangement_id': record.arrangementId,
    'file_name': record.fileName,
    'mime_type': record.mimeType,
    'byte_size': record.byteSize,
    'sha256': record.sha256,
    'nonce': record.nonce,
    'cipher_version': record.cipherVersion,
    'storage_path': record.storagePath,
    'created_at': record.createdAt.toIso8601String(),
    'deleted_at': record.deletedAt?.toIso8601String(),
    'orphaned_at': record.orphanedAt?.toIso8601String(),
  };
}

AttachmentRecord attachmentFromRow(Map<String, Object?> row) {
  return AttachmentRecord(
    id: row['id'] as String,
    arrangementId: row['arrangement_id'] as String?,
    fileName: (row['file_name'] as String?) ?? '',
    mimeType: (row['mime_type'] as String?) ?? '',
    byteSize: (row['byte_size'] as num?)?.toInt() ?? 0,
    sha256: (row['sha256'] as String?) ?? '',
    nonce: (row['nonce'] as String?) ?? '',
    cipherVersion: (row['cipher_version'] as num?)?.toInt() ?? 1,
    storagePath: (row['storage_path'] as String?) ?? '',
    createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
    deletedAt: DateTime.tryParse((row['deleted_at'] as String?) ?? ''),
    orphanedAt: DateTime.tryParse((row['orphaned_at'] as String?) ?? ''),
  );
}

Map<String, Object?> logToRow(OperationLogEntry entry) {
  return <String, Object?>{
    if (entry.id != null) 'id': entry.id,
    'entity_type': entry.entityType,
    'entity_id': entry.entityId,
    'action': entry.action,
    'detail': entry.detail,
    'created_at': entry.createdAt.toIso8601String(),
  };
}

OperationLogEntry logFromRow(Map<String, Object?> row) {
  return OperationLogEntry(
    id: (row['id'] as num?)?.toInt(),
    entityType: (row['entity_type'] as String?) ?? '',
    entityId: (row['entity_id'] as String?) ?? '',
    action: (row['action'] as String?) ?? '',
    detail: (row['detail'] as String?) ?? '',
    createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}

// ---------------------------------------------------------------------------
// 通知去重回执（项目五）
// ---------------------------------------------------------------------------

/// 回执仓储。**只存指纹，不存正文**——正文永远只在 `arrangements` 里一份。
class SqliteNotificationReceiptRepository
    implements NotificationReceiptRepository {
  SqliteNotificationReceiptRepository(this._context);

  final SqliteDatabaseContext _context;

  Database get _db => _context.db;

  @override
  Future<List<NotificationReceipt>> loadAll() async {
    final List<Map<String, Object?>> rows = await _db.query(
      NotificationReceipt.table,
      orderBy: 'posted_at DESC',
    );
    return rows.map(NotificationReceipt.fromRow).toList(growable: false);
  }

  @override
  Future<NotificationReceipt?> findByIdentity(
    String packageName, {
    String? notificationKey,
  }) async {
    final String? key = notificationKey?.trim();
    // 没有 key 就没有稳定身份：同一个应用同时弹十条通知，
    // 凭什么认定是"同一条"？所以这里直接放弃，让调用方走内容指纹。
    if (key == null || key.isEmpty) {
      return null;
    }
    final List<Map<String, Object?>> rows = await _db.query(
      NotificationReceipt.table,
      where: 'package_name = ? AND notification_key = ?',
      whereArgs: <Object?>[packageName, key],
      limit: 1,
    );
    return rows.isEmpty ? null : NotificationReceipt.fromRow(rows.first);
  }

  @override
  Future<NotificationReceipt?> findRecentByFingerprint(
    String fingerprint, {
    required DateTime since,
  }) async {
    final List<Map<String, Object?>> rows = await _db.query(
      NotificationReceipt.table,
      where: 'content_fingerprint = ? AND posted_at >= ?',
      whereArgs: <Object?>[fingerprint, since.millisecondsSinceEpoch],
      orderBy: 'posted_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : NotificationReceipt.fromRow(rows.first);
  }

  @override
  Future<void> save(NotificationReceipt receipt) async {
    await _db.insert(
      NotificationReceipt.table,
      receipt.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<int> deleteAll() async {
    return _db.delete(NotificationReceipt.table);
  }
}
