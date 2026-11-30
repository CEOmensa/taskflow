import 'dart:async';

import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'fake_notification_gateway.dart';

/// 可控制失败的**内存**仓储，给 widget 层测试用。
///
/// 与 SQLite 实现的关键差异：`runInTransaction` 在**副本**上执行，
/// 成功才合并。这样才能保证「失败时库也不变」是仓储本身的语义，
/// 而不是靠调用方自觉。
class FailingArrangementRepository implements ArrangementRepository {
  FailingArrangementRepository({this.receiptTarget});

  /// 模拟的「数据库表」。
  final Map<String, Arrangement> rows = <String, Arrangement>{};

  /// 打开后所有提交都失败（模拟磁盘满、句柄失效）。
  bool failWrites = false;

  /// 打开后**事务里的回执写入**失败（模拟「消息写成功、回执写失败」）。
  ///
  /// 只影响 `DataTransaction.saveNotificationReceipt`：生产中它与消息写在
  /// 同一个 SQLite 事务里，任何一步失败整笔都不提交。
  bool failReceiptWrites = false;

  /// 成功提交的事务数。
  int commits = 0;

  /// 事务里写过的回执（提交成功后才出现在这里）。
  final Map<String, NotificationReceipt> receiptRows =
      <String, NotificationReceipt>{};

  /// 回执提交成功后落到哪个仓储。
  ///
  /// 生产中 `SqliteNotificationReceiptRepository` 与安排仓储指向**同一个**
  /// SQLite 库，所以事务里写进去的回执，下一次 `findByIdentity` 就读得到。
  /// 测试里两者是两个对象，必须显式连起来，否则「事务里写了回执」在
  /// 去重查询看来等于没写——那会让测试得出与生产相反的结论。
  final InMemoryNotificationReceiptRepository? receiptTarget;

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
    final Map<String, NotificationReceipt> stagedReceipts =
        Map<String, NotificationReceipt>.of(receiptRows);
    final T result = await action(
      _StagedTransaction(staged, stagedReceipts, this),
    );
    // 到这里说明事务里的每一步都成功了，此时才「提交」。
    rows
      ..clear()
      ..addAll(staged);
    receiptRows
      ..clear()
      ..addAll(stagedReceipts);
    final InMemoryNotificationReceiptRepository? target = receiptTarget;
    if (target != null) {
      for (final NotificationReceipt receipt in stagedReceipts.values) {
        await target.save(receipt);
      }
    }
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
  GatedArrangementRepository({super.receiptTarget});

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
  _StagedTransaction(this.rows, this.receipts, this.owner);

  final Map<String, Arrangement> rows;
  final Map<String, NotificationReceipt> receipts;
  final FailingArrangementRepository owner;

  @override
  Future<void> saveNotificationReceipt(NotificationReceipt receipt) async {
    if (owner.failReceiptWrites || owner.receiptTarget?.failWrites == true) {
      // 事务里任何一步失败，整笔都不提交：测试据此验证「消息与回执一起回滚」。
      throw StateError('模拟：回执写入失败');
    }
    receipts[receipt.id] = receipt;
  }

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
