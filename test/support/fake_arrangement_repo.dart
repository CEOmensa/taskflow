import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// 可控的假库：只实现用得到的语义，可注入写失败。
///
/// 失败注入放在 `runInTransaction` 里——真实设备上"磁盘满 / 句柄失效"
/// 也发生在提交那一刻，而 store 的 write-through 语义要求：提交失败时
/// 内存与库**都不变**。
///
/// 放在 `test/support/` 是因为现在有两个方向要用它：
/// 1. 助手写入的幂等与失败（`ai_assistant_task_commit_test.dart`）；
/// 2. "说了已做、其实没做"的核对（`ai_assistant_no_false_claim_test.dart`）——
///    那里必须能同时看到"库里多了几条"和"回复说了什么"。
class FakeArrangementRepo implements ArrangementRepository {
  final Map<String, Arrangement> rows = <String, Arrangement>{};

  /// 置 true 后所有写入都抛 [StateError]，用来模拟保存失败。
  bool failWrites = false;

  void _guard() {
    if (failWrites) {
      throw StateError('模拟：磁盘写入失败');
    }
  }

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
  }

  @override
  Future<void> saveAll(List<Arrangement> items) async {
    _guard();
    for (final Arrangement a in items) {
      rows[a.id] = a;
    }
  }

  @override
  Future<void> replaceAll(List<Arrangement> items) async {
    _guard();
    rows
      ..clear()
      ..addAll(<String, Arrangement>{
        for (final Arrangement a in items) a.id: a,
      });
  }

  @override
  Future<void> delete(String id) async {
    _guard();
    rows.remove(id);
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {}

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    if (failWrites) {
      throw StateError('模拟：磁盘写入失败');
    }
    final Map<String, Arrangement> staged = Map<String, Arrangement>.of(rows);
    final T result = await action(_FakeTxn(staged));
    rows
      ..clear()
      ..addAll(staged);
    return result;
  }

  @override
  Stream<RepositoryChange> get changes =>
      const Stream<RepositoryChange>.empty();

  @override
  Future<void> dispose() async {}
}

class _FakeTxn implements DataTransaction {
  _FakeTxn(this.rows);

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

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
