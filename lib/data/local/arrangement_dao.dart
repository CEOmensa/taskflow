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
class ArrangementDao {  ArrangementDao(this._db);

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

  /// 清空并重写整张表。用于恢复演示种子（播种与测试），
  /// 也只该用在这两处。「我的」页面上的「清理演示数据」入口已于 2026-12-02 撤下，
  /// 但这个方法本身保留——恢复种子的能力没有被删。
  ///
  /// ## 两种"重写"必须分开处理
  ///
  /// 整表删掉之后，所有附件的外键都会变成 NULL。如果一律打孤儿标记，
  /// 那些**id 没变的**安排（恢复种子时演示任务的 id 是固定的）身上的图片
  /// 就会被当垃圾清掉——用户明明什么都没删。
  ///
  /// 所以按 id 分两类：
  ///
  /// | 重写后这条安排的 id | 附件的处理 |
  /// |---|---|
  /// | 仍在列表里 | **原样保留关联**（外键被删行置空，重插后接回去，痕迹清掉） |
  /// | 不在列表里 | 打 `orphaned_at`，交给启动对账回收 |
  ///
  /// 这样 `replaceAll` 就不再是"用了就漏"的陷阱：即便将来有人拿它做
  /// 「保留原 id 的批量替换」，附件也不会被当成孤儿清掉。
  ///
  /// 注意这不影响「清空数据」：那条路径会先调附件的 `deleteAll()` 把行和密文
  /// 都删干净，走到这里时附件表已经是空的。
  Future<void> replaceAll(List<Arrangement> items) async {
    final DateTime now = AppClock.now();
    final Set<String> survivingIds = <String>{
      for (final Arrangement item in items) item.id,
    };

    await _db.transaction((Transaction txn) async {
      // 删之前先记下"重写之后仍然存在"的那些关联：删行会把 arrangement_id
      // 置空，重插之后只能靠这份快照接回去。
      final List<Map<String, Object?>> linked = await txn.query(
        Tables.attachments,
        columns: <String>['id', 'arrangement_id'],
        where: 'arrangement_id IS NOT NULL',
      );
      final List<List<String>> restore = <List<String>>[];
      for (final Map<String, Object?> row in linked) {
        final String attachmentId = row['id']! as String;
        final String arrangementId = row['arrangement_id']! as String;
        if (survivingIds.contains(arrangementId)) {
          restore.add(<String>[attachmentId, arrangementId]);
        }
      }

      // 剩下的（id 消失的那些）先打标，再整表清空。
      await markAllAttachmentsOrphaned(txn, at: now);
      await txn.delete(Tables.arrangements);
      for (int i = 0; i < items.length; i++) {
        await txn.insert(
          Tables.arrangements,
          arrangementToRow(items[i], now: now, sortIndex: i.toDouble()),
        );
      }

      // 接回幸存关联，并把刚才误打在它们身上的痕迹抹掉——
      // 留着痕迹就是给对账发了一张"可以删"的许可证。
      for (final List<String> pair in restore) {
        await txn.rawUpdate(
          'UPDATE ${Tables.attachments} SET arrangement_id = ?, '
          'orphaned_at = NULL WHERE id = ?',
          <Object?>[pair[1], pair[0]],
        );
      }
    });
  }

  /// （原来这里有个 `deleteById`，已删除。）
  ///
  /// 删安排不能只删这一行：附件的 `arrangement_id` 会被外键置空，
  /// 而"被永久删除"和"还没挂上去"从数据上分不清，图片就会永远留在手机里。
  /// 正确的删除入口是 `SqliteArrangementRepository.delete`
  /// 与 `DataTransaction.deleteArrangement`——它们会先写 `orphaned_at`
  /// 再删行，两步在同一事务里。留一个裸的 `deleteById` 在这里，
  /// 就是给以后的人准备一个"看起来能用、用了就漏"的坑。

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

// ---------------------------------------------------------------------------
// 附件归属痕迹
// ---------------------------------------------------------------------------

/// 把某条安排下的附件标记为「已失去归属」，等待清理器回收。
///
/// ## 为什么必须在删安排**之前**、且在同一个事务里调用
///
/// `attachments.arrangement_id` 的外键是 `ON DELETE SET NULL`。删掉安排那一行
/// 之后，这批附件的 `arrangement_id` 立刻变成 NULL——**那时再想按安排 id
/// 把它们找出来已经不可能了**。所以只能先打标、再删行，两步同一事务，
/// 要么都成功，要么都没发生。
///
/// 打完标之后的世界：
/// `arrangement_id IS NULL AND orphaned_at IS NOT NULL` → 清理器认定可回收。
///
/// 已经打过标的行不重复写时间（`orphaned_at IS NULL` 条件），
/// 保证第一次失去归属的时刻是稳定的。
Future<void> markAttachmentsOrphaned(
  DatabaseExecutor db,
  String arrangementId, {
  DateTime? at,
}) async {
  await db.rawUpdate(
    'UPDATE ${Tables.attachments} SET orphaned_at = ? '
    'WHERE arrangement_id = ? AND orphaned_at IS NULL',
    <Object?>[(at ?? AppClock.now()).toIso8601String(), arrangementId],
  );
}

/// 把**所有**还挂着安排的附件标记为失去归属。
///
/// 只给"整张安排表被清空重写"这种结构性操作使用（[ArrangementDao.replaceAll]）。
/// 单条删除请用 [markAttachmentsOrphaned]，否则会误伤别的安排的图片。
Future<void> markAllAttachmentsOrphaned(
  DatabaseExecutor db, {
  DateTime? at,
}) async {
  final String stamp = (at ?? AppClock.now()).toIso8601String();
  await db.rawUpdate(
    'UPDATE ${Tables.attachments} SET orphaned_at = ? '
    'WHERE arrangement_id IS NOT NULL AND orphaned_at IS NULL',
    <Object?>[stamp],
  );
}
