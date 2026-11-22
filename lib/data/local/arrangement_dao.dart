/// `arrangements` 表的读写（项目二，P1）。
///
/// ## 一个表同时装消息和安排
///
/// 表里有 `message_id` 的行是消息派生的记录，为空的是手动安排。
/// 这不是"图省事挤一张表"，而是**故意保留项目一的核心不变量**：
/// 一条消息和它生成的安排是**同一行**，所以
/// 「消息-安排关联丢失」这种故障在结构上就不可能发生。
///
/// ## 排序的存法
///
/// 项目一的清单顺序来自 `List<Arrangement>` 的下标，插入新记录是 `insert(0)`。
/// 数据库用 `sort_index`（REAL）记录顺序，加载时 `ORDER BY sort_index`。
///
/// 结构性变更（插入到任意位置、删除、撤销删除）之后由上层调用
/// [reorderAll] 把整份顺序重写一遍。数据量在几百行量级，一次批量更新
/// 约几毫秒，且发生在异步写队列里，不阻塞界面。
/// 用"差值插空"（fractional index）能省掉重排，但会让排序逻辑分散到
/// 每次插入里，一旦算错就是"顺序慢慢变得莫名其妙"，排查成本远高于重排。
library;

import 'package:sqflite_common/sqlite_api.dart';

import '../../../core/utils/app_clock.dart';
import '../../../shared/models/arrangement.dart';
import 'arrangement_mapper.dart';
import 'database_schema.dart';

/// 安排表的数据访问对象。
///
/// 持有 [Database] 而不是 `DatabaseExecutor`：写方法需要自己开事务
/// （`transaction` 只存在于 [Database] 上）。反过来说，**DAO 的方法不能在
/// 外层事务里调用**——sqflite 的事务不可重入，嵌套会一直等锁。
/// 需要"多步一起提交"的场景，走 Repository 的 `db.transaction` 并直接用 txn。
class ArrangementDao {
  ArrangementDao(this._db);

  final Database _db;

  /// 读全表，按显示顺序。
  Future<List<Arrangement>> loadAll() async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.arrangements,
      orderBy: 'sort_index ASC, id ASC',
    );
    return rows.map(arrangementFromRow).toList(growable: false);
  }

  Future<Arrangement?> findById(String id) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.arrangements,
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    return rows.isEmpty ? null : arrangementFromRow(rows.first);
  }

  Future<Arrangement?> findByMessageId(String messageId) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.arrangements,
      where: 'message_id = ?',
      whereArgs: <Object?>[messageId],
      limit: 1,
    );
    return rows.isEmpty ? null : arrangementFromRow(rows.first);
  }

  Future<int> count() async {
    final List<Map<String, Object?>> rows =
        await _db.rawQuery('SELECT COUNT(*) AS n FROM ${Tables.arrangements}');
    return (rows.first['n'] as num?)?.toInt() ?? 0;
  }

  /// 按消息状态查消息域记录。
  Future<List<Arrangement>> findMessagesByState(MessageState state) async {
    final List<Map<String, Object?>> rows = await _db.query(
      Tables.arrangements,
      where: 'message_id IS NOT NULL AND message_state = ?',
      whereArgs: <Object?>[state.name],
      orderBy: 'sort_index ASC, id ASC',
    );
    return rows.map(arrangementFromRow).toList(growable: false);
  }

  /// 插入或更新一条记录。
  ///
  /// 用「先 UPDATE、没命中再 INSERT」而不是 `INSERT OR REPLACE`：
  /// 后者会删掉旧行再插新行，`created_at` 和附件外键都会被连带重置。
  ///
  /// [sortIndex] 为空时**不动已存在的排序值**——改标题不该让卡片跳位置。
  Future<void> upsert(Arrangement arrangement, {double? sortIndex}) {
    return ArrangementWriter.upsert(_db, arrangement, sortIndex: sortIndex);
  }

  /// 在一个事务里写入多条（首次种子、恢复整份数据）。
  Future<void> insertAll(List<Arrangement> items) async {
    final DateTime now = AppClock.now();
    await _db.transaction((Transaction txn) async {
      for (int i = 0; i < items.length; i++) {
        await txn.insert(
          Tables.arrangements,
          arrangementToRow(items[i], now: now, sortIndex: i.toDouble()),
        );
      }
    });
  }

  /// 清空并重写整张表（"清理演示数据 / 恢复种子"用）。
  Future<void> replaceAll(List<Arrangement> items) async {
    final DateTime now = AppClock.now();
    await _db.transaction((Transaction txn) async {
      await txn.delete(Tables.arrangements);
      for (int i = 0; i < items.length; i++) {
        await txn.insert(
          Tables.arrangements,
          arrangementToRow(items[i], now: now, sortIndex: i.toDouble()),
        );
      }
    });
  }

  Future<void> deleteById(String id) async {
    await _db.delete(
      Tables.arrangements,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 按给定顺序重写所有 `sort_index`。
  ///
  /// 只更新排序值，不动其他列，所以不会刷新 `updated_at`——
  /// "拖了一下顺序"不该让所有记录都显示成刚改过。
  Future<void> reorderAll(List<String> idsInOrder) async {
    if (idsInOrder.isEmpty) {
      return;
    }
    await _db.transaction((Transaction txn) async {
      final Batch batch = txn.batch();
      for (int i = 0; i < idsInOrder.length; i++) {
        batch.rawUpdate(
          'UPDATE ${Tables.arrangements} SET sort_index = ? WHERE id = ?',
          <Object?>[i.toDouble(), idsInOrder[i]],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// 已存在的最大排序值（追加到末尾时用）。
  Future<double> maxSortIndex() async {
    final List<Map<String, Object?>> rows = await _db.rawQuery(
      'SELECT MAX(sort_index) AS m FROM ${Tables.arrangements}',
    );
    return (rows.first['m'] as num?)?.toDouble() ?? -1;
  }
}

/// 单行写入逻辑。
///
/// 之所以独立成类：DAO 持有 [Database]（会自己开事务），
/// 而事务作用域里拿到的是 [Transaction]。两边都要"写同一行"，
/// 各写一份迟早出现"事务里少更新一列"的静默 bug。
/// 这里只依赖 [DatabaseExecutor]，两种上下文都能用。
class ArrangementWriter {
  const ArrangementWriter._();

  /// 见 [ArrangementDao.upsert]。
  static Future<void> upsert(
    DatabaseExecutor db,
    Arrangement arrangement, {
    double? sortIndex,
  }) async {
    final DateTime now = AppClock.now();
    final Map<String, Object?> row = arrangementToRow(
      arrangement,
      now: now,
      sortIndex: sortIndex ?? 0,
    );
    // 创建时间只在 INSERT 时写一次。若更新也带上它，
    // 每改一次标题，"建库时间"都会跟着变，备份与排查就没依据了。
    row.remove('created_at');
    if (sortIndex == null) {
      row.remove('sort_index');
    }
    final int updated = await db.update(
      Tables.arrangements,
      row,
      where: 'id = ?',
      whereArgs: <Object?>[arrangement.id],
    );
    if (updated == 0) {
      await db.insert(
        Tables.arrangements,
        <String, Object?>{
          ...row,
          'created_at': now.toIso8601String(),
          'sort_index': sortIndex ?? 0,
        },
      );
    } else {
      await db.rawUpdate(
        'UPDATE ${Tables.arrangements} SET data_version = data_version + 1 WHERE id = ?',
        <Object?>[arrangement.id],
      );
    }
  }
}
