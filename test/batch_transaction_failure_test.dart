import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';

/// 项目三补验：批量写入在**真 SQLite 事务中途失败**时的全有或全无。
///
/// 不是"入口处直接失败"的假故障：包装真实 [DataTransaction]，让第一条
/// saveArrangement 先真的写进事务，再在第二记录 / 日志处抛错。这样能验到
/// SQLite 的 ROLLBACK、Store 的 write-through 发布边界与界面提示三者一致。
void main() {
  setUpAll(sqfliteFfiInit);

  final DateTime now = DateTime(2026, 11, 28, 10);
  final ArrangementStore store = ArrangementStore.instance;

  late Directory dir;
  AppDatabase? database;
  late SqliteArrangementRepository delegate;
  late MidTransactionFailureRepository failing;

  setUp(() {
    database = null;
    AppClock.use(() => now);
  });

  tearDown(() async {
    store.detachRepositoryForTest();
    await database?.close();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    AppClock.reset();
  });

  Future<void> openDatabase() async {
    dir = await Directory.systemTemp.createTemp('taskflow_batch_txn');
    database = await AppDatabase.open(
      password: '',
      path: '${dir.path}/taskflow.db',
      factory: databaseFactoryFfi,
    );
    delegate = SqliteArrangementRepository(
      SqliteDatabaseContext(database!.db),
    );
    failing = MidTransactionFailureRepository(delegate);
    for (final String id in <String>['tx-1', 'tx-2']) {
      await delegate.save(Arrangement(
        id: id,
        messageId: id == 'tx-2' ? id : null,
        originalText: id == 'tx-2' ? '消息原文' : '',
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        arrangementType: ArrangementType.task,
        arrangementTitle: '安排-$id',
        dueAt: now.add(const Duration(days: 1)),
      ));
    }
    await store.loadFromRepository(failing);
  }

  Future<List<Object?>> orderInDb() async {
    final List<Map<String, Object?>> rows = await database!.db.query(
      Tables.arrangements,
      columns: <String>['id'],
      orderBy: 'sort_index',
    );
    return rows.map((Map<String, Object?> r) => r['id']).toList();
  }

  Future<int> logCount() async {
    final List<Map<String, Object?>> rows =
        await database!.db.query(Tables.operationLogs);
    return rows.length;
  }

  test('批量完成：第一条已写、第二条失败 → 事务回滚，内存/库/日志/顺序一致', () async {
    await openDatabase();
    final List<Object?> orderBefore = await orderInDb();
    final int logsBefore = await logCount();

    failing
      ..arm(failAtSave: 2)
      ..enable();

    await expectLater(
      store.completeAll(<String>['tx-1', 'tx-2']),
      throwsA(isA<LocalWriteException>()),
    );

    // 内存没发布半截结果。
    expect(store.byId('tx-1')!.isCompleted, isFalse);
    expect(store.byId('tx-2')!.isCompleted, isFalse);
    // 数据库也没留下第一条。
    final List<Map<String, Object?>> rows = await database!.db.query(
      Tables.arrangements,
      where: 'id IN (?, ?)',
      whereArgs: <Object?>['tx-1', 'tx-2'],
    );
    expect(rows.map((Map<String, Object?> r) => r['is_completed']).toList(),
        <Object?>[0, 0]);
    expect(await orderInDb(), orderBefore, reason: '排序不能被半途写改动');
    expect(await logCount(), logsBefore, reason: '日志必须同事务回滚');
    expect(store.lastWriteError, isA<StateError>());
  });

  test('批量删除：第一条已写、日志写入失败 → 回收站/消息字段/顺序全部回滚', () async {
    await openDatabase();
    final List<Object?> orderBefore = await orderInDb();
    final int logsBefore = await logCount();

    failing
      ..arm(failAtLog: 1)
      ..enable();

    await expectLater(
      store.recycleAll(<String>['tx-1', 'tx-2']),
      throwsA(isA<LocalWriteException>()),
    );

    for (final String id in <String>['tx-1', 'tx-2']) {
      expect(store.byId(id)!.arrangementState, ArrangementState.active);
      expect(store.byId(id)!.deletedAt, isNull);
      expect(store.byId(id)!.recycleSource, isNull);
    }
    final List<Map<String, Object?>> rows = await database!.db.query(
      Tables.arrangements,
      where: 'id IN (?, ?)',
      whereArgs: <Object?>['tx-1', 'tx-2'],
    );
    expect(
      rows.map((Map<String, Object?> r) => r['message_state']).toList(),
      <Object?>['processed', 'processed'],
    );
    expect(
      rows.map((Map<String, Object?> r) => r['deleted_at']).every((Object? v) => v == null),
      isTrue,
    );
    expect(await orderInDb(), orderBefore);
    expect(await logCount(), logsBefore);
  });

  testWidgets('真事务失败时界面只提示保存失败，不出现批量成功提示',
      (WidgetTester tester) async {
    // testWidgets 跑在 FakeAsync 里，真实文件 I/O 会挂住；这里用可注入的
    // 内存仓储验 UI 提示，真 SQLite 回滚由上面两条测试覆盖。
    final FailingArrangementRepository memory = FailingArrangementRepository();
    for (final String id in <String>['tx-1', 'tx-2']) {
      await memory.save(Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        arrangementType: ArrangementType.task,
        arrangementTitle: '安排-$id',
        dueAt: now.add(const Duration(days: 1)),
      ));
    }
    final MidTransactionFailureRepository uiFailing =
        MidTransactionFailureRepository(memory)
          ..arm(failAtSave: 2)
          ..enable();
    await store.loadFromRepository(uiFailing);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: TasksPage()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byTooltip('批量选择'));
    await tester.pump(const Duration(milliseconds: 300));
    for (final String id in <String>['tx-1', 'tx-2']) {
      final Finder check = find.byKey(ValueKey<String>('batch-check-$id'));
      await tester.ensureVisible(check);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(check);
      await tester.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('已选择 2 项'), findsOneWidget);

    await tester.tap(find.text('批量完成'));
    // 不用 pumpAndSettle：SnackBar 的 2 秒计时会让它一直等下去。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('本地保存失败'), findsOneWidget,
        reason: '失败必须明确提示');
    expect(find.textContaining('已完成 2 项'), findsNothing,
        reason: '绝不能出现假成功');
    expect(find.text('已选择 2 项'), findsOneWidget,
        reason: '失败后保留选中，方便重试，不假装退出成功');
    expect(store.byId('tx-1')!.isCompleted, isFalse);
    expect(store.byId('tx-2')!.isCompleted, isFalse);
  });
}

/// 包住真实 SQLite 仓储，只在 runInTransaction 里拦截第 N 次写入/日志。
class MidTransactionFailureRepository implements ArrangementRepository {
  MidTransactionFailureRepository(this._inner);

  final ArrangementRepository _inner;

  int? _failAtSave;
  int? _failAtLog;
  bool _armed = false;

  void arm({int? failAtSave, int? failAtLog}) {
    _failAtSave = failAtSave;
    _failAtLog = failAtLog;
  }

  void enable() => _armed = true;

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
  Future<void> reorder(List<String> idsInOrder) => _inner.reorder(idsInOrder);

  @override
  Stream<RepositoryChange> get changes => _inner.changes;

  @override
  Future<void> dispose() => _inner.dispose();

  @override
  Future<T> runInTransaction<T>(Future<T> Function(DataTransaction txn) action) {
    return _inner.runInTransaction<T>((DataTransaction txn) async {
      return action(_InterceptingTransaction(
        txn,
        failAtSave: _armed ? _failAtSave : null,
        failAtLog: _armed ? _failAtLog : null,
      ));
    });
  }
}

class _InterceptingTransaction implements DataTransaction {
  _InterceptingTransaction(
    this._inner, {
    this.failAtSave,
    this.failAtLog,
  });

  final DataTransaction _inner;
  final int? failAtSave;
  final int? failAtLog;
  int _saves = 0;
  int _logs = 0;

  @override
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex}) async {
    _saves++;
    await _inner.saveArrangement(arrangement, sortIndex: sortIndex);
    if (_saves == failAtSave) {
      throw StateError('模拟：第 $_saves 条记录写入后中断');
    }
  }

  @override
  Future<void> appendLog(OperationLogEntry entry) async {
    _logs++;
    await _inner.appendLog(entry);
    if (_logs == failAtLog) {
      throw StateError('模拟：第 $_logs 条日志写入后中断');
    }
  }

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

  @override
  Future<void> saveNotificationReceipt(NotificationReceipt receipt) =>
      _inner.saveNotificationReceipt(receipt);
}
