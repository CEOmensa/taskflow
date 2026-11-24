/// 测试用的内存附件仓储。
///
/// 真实仓储跑在 SQLCipher 上，`flutter test` 里没有它；而界面层要测的是
/// "列表什么时候刷新、删掉之后还在不在"，用一份内存实现足够，
/// 也不会把 SQL 细节带进 UI 测试。
library;

import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';

class FakeAttachmentRepository implements AttachmentRepository {
  final Map<String, AttachmentRecord> _rows = <String, AttachmentRecord>{};

  /// 注入"写库失败"，用来验证界面不会提示成功。
  bool failSave = false;
  bool failDelete = false;

  List<AttachmentRecord> get rows => _rows.values.toList(growable: false);

  @override
  Future<List<AttachmentRecord>> loadAll() async {
    return _rows.values
        .where((AttachmentRecord r) => r.deletedAt == null)
        .toList(growable: false);
  }

  @override
  Future<List<AttachmentRecord>> forArrangement(String arrangementId) async {
    final List<AttachmentRecord> all = _rows.values
        .where((AttachmentRecord r) =>
            r.arrangementId == arrangementId && r.deletedAt == null)
        .toList();
    all.sort((AttachmentRecord a, AttachmentRecord b) =>
        a.createdAt.compareTo(b.createdAt));
    return all;
  }

  @override
  Future<AttachmentRecord?> findById(String id) async => _rows[id];

  @override
  Future<void> save(AttachmentRecord record) async {
    if (failSave) {
      throw StateError('simulated save failure');
    }
    _rows[record.id] = record;
  }

  @override
  Future<void> delete(String id) async {
    if (failDelete) {
      throw StateError('simulated delete failure');
    }
    _rows.remove(id);
  }

  @override
  Future<void> deleteForArrangement(String arrangementId) async {
    _rows.removeWhere(
        (String _, AttachmentRecord r) => r.arrangementId == arrangementId);
  }

  /// 直接塞一行，模拟"之前已经加过图"。
  void seed(AttachmentRecord record) {
    _rows[record.id] = record;
  }
}
