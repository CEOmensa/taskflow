import 'dart:async';

import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 可控制失败的**内存**仓储，给 widget 层测试用。
///
/// 与 SQLite 实现的关键差异：`runInTransaction` 在**副本**上执行，
/// 成功才合并。这样才能保证「失败时库也不变」是仓储本身的语义，
/// 而不是靠调用方自觉。
class FailingArrangementRepository implements ArrangementRepository {
  /// 模拟的「数据库表」。
  final Map<String, Arrangement> rows = <String, Arrangement>{};

  /// 打开后所有提交都失败（模拟磁盘满、句柄失效）。
  bool failWrites = false;

  /// 成功提交的事务数。
  int commits = 0;

  @override
  Future<List<Arrangement>> loadAll() async => rows.values.toList();

  @override
  Future<Arrangement?> findById(String id) async => rows[id];

  @override
  Future<Arrangement?> findByMessageId(String messageId) async {
    for (final Arrangement a in rows.values) {
      if (a.messageId == messageId) {
        return a;
      }
    }
    return null;
  }

  @override
  Future<void> save(Arrangement arrangement, {double? sortIndex}) async {
    _guard();
    rows[arrangement.id] = arrangement;
    commits++;
  }

  @override
  Future<void> saveAll(List<Arrangement> items) async {
    _guard();
    for (final Arrangement a in items) {
      rows[a.id] = a;
    }
    commits++;
  }

  @override
  Future<void> replaceAll(List<Arrangement> items) async {
    _guard();
    rows
      ..clear()
      ..addAll(<String, Arrangement>{
        for (final Arrangement a in items) a.id: a,
      });
    commits++;
  }

  @override
  Future<void> delete(String id) async {
    _guard();
    rows.remove(id);
    commits++;
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    _guard();
  }

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    if (failWrites) {
      // 真实事务在 commit 之前失败：一行都没写进去。
      throw StateError('模拟：磁盘写入失败');
    }
    final Map<String, Arrangement> staged = Map<String, Arrangement>.of(rows);
    final T result = await action(_StagedTransaction(staged));
    rows
      ..clear()
      ..addAll(staged);
    commits++;
    return result;
  }

  void _guard() {
    if (failWrites) {
      throw StateError('模拟：磁盘写入失败');
    }
  }

  @override
  Stream<RepositoryChange> get changes =>
      const Stream<RepositoryChange>.empty();

  @override
  Future<void> dispose() async {}
}

/// 可把事务卡在闸门上的仓储，用来确定性地排布并发写入顺序。
///
/// 测试里先设 `gate = Completer()`，启动一笔写入但不 await；此时写入停在
/// 事务入口、内存还没变。再启动另一笔写入，最后 `complete()` 放行——
/// 两笔写按照入队顺序提交，不依赖 sleep 猜时序。
class GatedArrangementRepository extends FailingArrangementRepository {
  Completer<void>? gate;

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    final Completer<void>? pending = gate;
    if (pending != null) {
      await pending.future;
    }
    return super.runInTransaction<T>(action);
  }
}

class _StagedTransaction implements DataTransaction {
  _StagedTransaction(this.rows);

  final Map<String, Arrangement> rows;

  @override
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex}) async {
    rows[arrangement.id] = arrangement;
  }

  @override
  Future<void> deleteArrangement(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {}

  @override
  Future<void> saveAttachment(AttachmentRecord record) async {}

  @override
  Future<void> deleteAttachment(String id) async {}

  @override
  Future<void> appendLog(OperationLogEntry entry) async {}

  @override
  Future<void> putSetting(String key, String value) async {}
}
