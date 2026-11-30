import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_notification_gateway.dart';

/// V2.18 补修：**真实 SQLite** 上的「消息 + 回执」一致性。
///
/// ## 为什么不能用内存假仓储代替
///
/// 内存仓储的"事务"是复制一份 Map、成功才替换。它能证明调用顺序对了，
/// 但证明不了 SQLite 真的回滚了 `arrangements`、`notification_receipts`、
/// `operation_logs` 三张表。而用户看到的"消息写进去了、回执没写进去"
/// 正是数据库层面的半截状态。
///
/// 这里的失败注入点放在**事务内部**：先让真实写入执行，再抛异常，
/// 由真实的 SQLite 事务决定要不要留。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  setUpAll(sqfliteFfiInit);

  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  late Directory tempDir;
  late String dbPath;
  late FakeNotificationListenerGateway gateway;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('taskflow_notif_txn');
    dbPath = '${tempDir.path}/taskflow.db';
    gateway = FakeNotificationListenerGateway();
    store.resetForTest();
    NotificationIngest.detachForTest();
  });

  tearDown(() async {
    store.resetForTest();
    store.detachRepositoryForTest();
    NotificationIngest.detachForTest();
    await AppDatabase.instance?.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<AppDatabase> openDb() => AppDatabase.open(
        password: '',
        path: dbPath,
        factory: databaseFactoryFfi,
      );

  /// 开一次"应用启动"：真库 + 真仓储 + 空种子。
  Future<({NotificationIngest ingest, _InterceptingRepository repo})> boot({
    _FailPoint failAt = _FailPoint.none,
  }) async {
    final AppDatabase database = await openDb();
    final SqliteArrangementRepository inner =
        SqliteArrangementRepository(SqliteDatabaseContext(database.db));
    final _InterceptingRepository repo = _InterceptingRepository(inner)
      ..failAt = failAt;
    await store.loadFromRepository(repo, seedIfEmpty: const <Arrangement>[]);
    final NotificationIngest ingest = NotificationIngest(
      gateway: gateway,
      receipts: SqliteNotificationReceiptRepository(
        SqliteDatabaseContext(database.db),
      ),
      store: store,
      clock: () => fixedNow,
    );
    return (ingest: ingest, repo: repo);
  }

  Future<int> countRows(String table) async {
    final List<Map<String, Object?>> rows =
        await AppDatabase.instance!.db.query(table);
    return rows.length;
  }

  group('成功路径', () {
    test('消息、回执、日志、内存一起落地', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-ok', text: '一条正常的通知'),
      ];

      final NotificationIngestReport report = await env.ingest.pull();

      expect(report.added, 1);
      expect(report.failed, 0);
      expect(report.retryPending, 0);
      expect(await countRows(Tables.arrangements), 1);
      expect(await countRows(Tables.notificationReceipts), 1);
      expect(await countRows(Tables.operationLogs), 1);
      expect(store.messages, hasLength(1));
      expect(gateway.queue, isEmpty);
    });

    test('提交前内存不动：await 之前看不到那条消息', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot();
      env.repo.commitDelay = const Duration(milliseconds: 40);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-slow', text: '慢一点的通知'),
      ];

      final Future<NotificationIngestReport> pending = env.ingest.pull();
      expect(store.messages, isEmpty, reason: '写库还没完成，界面不该先看到');

      await pending;
      expect(store.messages, hasLength(1));
    });
  });

  group('事务中途失败', () {
    test('回执写不进去：消息也不留，暂存不确认，重试后只进来一条', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot(failAt: _FailPoint.afterReceipt);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-receipt', text: '回执写不进去的一条'),
      ];

      final NotificationIngestReport failed = await env.ingest.pull();

      expect(failed.failed, 1);
      expect(failed.added, 0);
      expect(store.messages, isEmpty);
      expect(
        await countRows(Tables.arrangements),
        0,
        reason: '真实事务必须把消息行一起回滚',
      );
      expect(await countRows(Tables.notificationReceipts), 0);
      expect(await countRows(Tables.operationLogs), 0);
      expect(gateway.queue, hasLength(1), reason: '没写成功就不能确认删除');

      // 恢复后重试：一条不差，且只进来一条。
      env.repo.failAt = _FailPoint.none;
      final NotificationIngestReport retried = await env.ingest.pull();

      expect(retried.added, 1);
      expect(await countRows(Tables.arrangements), 1);
      expect(await countRows(Tables.notificationReceipts), 1);
      expect(store.messages, hasLength(1));
      expect(gateway.queue, isEmpty);
    });

    test('日志写失败：消息与回执一起回滚', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot(failAt: _FailPoint.afterLog);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-log', text: '日志写不进去的一条'),
      ];

      final NotificationIngestReport failed = await env.ingest.pull();

      expect(failed.failed, 1);
      expect(await countRows(Tables.arrangements), 0);
      expect(await countRows(Tables.notificationReceipts), 0);
      expect(await countRows(Tables.operationLogs), 0);
      expect(store.messages, isEmpty);
      expect(gateway.queue, hasLength(1));
    });

    test('失败后库与内存都不留半截状态，再收同一批不重复', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot(failAt: _FailPoint.afterReceipt);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-half', text: '半截状态'),
      ];
      await env.ingest.pull();

      expect(store.messages, isEmpty);
      expect(await countRows(Tables.arrangements), 0);

      env.repo.failAt = _FailPoint.none;
      await env.ingest.pull();
      // 再来一遍同样的通知：不能变成两条（回执在第一次成功时已经写好）。
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-half', text: '半截状态'),
      ];
      final NotificationIngestReport again = await env.ingest.pull();

      expect(again.duplicated, 1);
      expect(await countRows(Tables.arrangements), 1);
    });
  });

  group('并发收取', () {
    test('两次 pull 同时收到同一条：只落一条消息、一行回执', () async {
      final ({NotificationIngest ingest, _InterceptingRepository repo}) env =
          await boot();
      final CapturedNotification same = capturedNotification(
        key: 'k-concurrent',
        text: '启动时与回前台撞在一起的一条',
      );
      // 两次 drain 都拿到同一份内容（模拟启动收取 + 回前台收取重叠）。
      gateway.queue = <CapturedNotification>[same, same];

      final List<NotificationIngestReport> reports = await Future.wait(
        <Future<NotificationIngestReport>>[
          env.ingest.pull(),
          env.ingest.pull(),
        ],
      );

      final int added =
          reports.fold<int>(0, (int sum, NotificationIngestReport r) => sum + r.added);
      expect(added, 1, reason: '同一段内容只该新增一条');
      expect(await countRows(Tables.arrangements), 1);
      expect(await countRows(Tables.notificationReceipts), 1);
      expect(store.messages, hasLength(1));
    });
  });
}

/// 失败注入点。
enum _FailPoint {
  none,

  /// 回执真实写入之后抛错：验证整笔回滚。
  afterReceipt,

  /// 日志真实写入之后抛错：验证三张表一起回滚。
  afterLog,
}

/// 包一层真仓储，只在事务内部注入失败。
class _InterceptingRepository implements ArrangementRepository {
  _InterceptingRepository(this._inner);

  final ArrangementRepository _inner;
  _FailPoint failAt = _FailPoint.none;
  Duration commitDelay = Duration.zero;

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    if (commitDelay > Duration.zero) {
      await Future<void>.delayed(commitDelay);
    }
    return _inner.runInTransaction<T>(
      (DataTransaction txn) => action(_InterceptingTransaction(txn, this)),
    );
  }

  @override
  Future<List<Arrangement>> loadAll() => _inner.loadAll();

  @override
  Future<Arrangement?> findById(String id) => _inner.findById(id);

  @override
  Future<Arrangement?> findByMessageId(String messageId) =>
      _inner.findByMessageId(messageId);

  @override
  Future<void> save(Arrangement arrangement, {double? sortIndex}) =>
      _inner.save(arrangement, sortIndex: sortIndex);

  @override
  Future<void> saveAll(List<Arrangement> items) => _inner.saveAll(items);

  @override
  Future<void> replaceAll(List<Arrangement> items) => _inner.replaceAll(items);

  @override
  Future<void> delete(String id) => _inner.delete(id);

  @override
  Future<void> reorder(List<String> idsInOrder) =>
      _inner.reorder(idsInOrder);

  @override
  Stream<RepositoryChange> get changes => _inner.changes;

  @override
  Future<void> dispose() => _inner.dispose();
}

class _InterceptingTransaction implements DataTransaction {
  _InterceptingTransaction(this._inner, this._owner);

  final DataTransaction _inner;
  final _InterceptingRepository _owner;

  @override
  Future<void> saveNotificationReceipt(NotificationReceipt receipt) async {
    await _inner.saveNotificationReceipt(receipt);
    if (_owner.failAt == _FailPoint.afterReceipt) {
      throw StateError('模拟：回执写入后中断');
    }
  }

  @override
  Future<void> appendLog(OperationLogEntry entry) async {
    await _inner.appendLog(entry);
    if (_owner.failAt == _FailPoint.afterLog) {
      throw StateError('模拟：日志写入后中断');
    }
  }

  @override
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex}) =>
      _inner.saveArrangement(arrangement, sortIndex: sortIndex);

  @override
  Future<void> deleteArrangement(String id) => _inner.deleteArrangement(id);

  @override
  Future<void> reorder(List<String> idsInOrder) =>
      _inner.reorder(idsInOrder);

  @override
  Future<void> saveAttachment(AttachmentRecord record) =>
      _inner.saveAttachment(record);

  @override
  Future<void> deleteAttachment(String id) => _inner.deleteAttachment(id);

  @override
  Future<void> putSetting(String key, String value) =>
      _inner.putSetting(key, value);
}
