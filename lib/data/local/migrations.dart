/// 版本化迁移（项目二，P1）。
///
/// ## 规则（写死在代码里，靠测试守）
///
/// 1. **只增不改**：已经发布过的迁移脚本不再修改。要改表就新增一个版本。
/// 2. **每一版一个脚本**：`kMigrations[2]` 负责 v1 → v2，`kMigrations[3]` 负责
///    v2 → v3，`kMigrations[4]` 负责 v3 → v4。不允许写"从任意版本一步到位"的
///    脚本，那样每加一版都要改旧代码。
/// 3. **脚本必须可重复执行不产生副作用**：迁移可能因为进程被杀而重跑，
///    所以加列前先判断列是否存在、建表用 `IF NOT EXISTS`。
/// 4. **缺脚本就报错，不跳过**：跳过等于让数据库停在一个代码不认识的版本上，
///    后续每个查询都会莫名其妙地失败。宁可启动失败并给出明确错误。
///
/// ## 为什么不用 sqflite 的 `onCreate` 兜底一切
///
/// 新装用户走 `onCreate`（建 v1 全表），老用户走 `onUpgrade`（逐版升级）。
/// 两条路径必须最终得到**同一份结构**，否则"新装没问题、升级就崩"这类
/// 只在部分用户身上出现的故障会非常难查。测试里对这两条路径都跑一遍。
library;

import 'package:sqflite_common/sqlite_api.dart';

import 'database_schema.dart';

/// 一个版本的升级脚本。
///
/// 接收 [DatabaseExecutor] 而不是 `Database`，这样它既能被 `onUpgrade`
/// 调用（已在事务里），也能在测试中被独立调用。
typedef MigrationScript = Future<void> Function(DatabaseExecutor db);

/// 版本 → 升级脚本。**键是"升级到哪一版"**。
///
/// v1 没有脚本：初始结构由 [kCreateTableStatements] 在 `onCreate` 建立。
/// 以后每次改表，在这里补一条，并把 [kSchemaVersion] +1。
const Map<int, MigrationScript> kMigrations = <int, MigrationScript>{
  2: _migrateToV2,
  3: _migrateToV3,
  4: _migrateToV4,
  5: _migrateToV5,
  6: _migrateToV6,
  7: _migrateToV7,
  8: _migrateToV8,
  9: _migrateToV9,
};

Future<void> _migrateToV9(DatabaseExecutor db) async {
  await db.execute(kCreateNotificationReviewTable);
}

/// v7 → v8（通知来源隔离）：给安排表补 `origin_package`。
///
/// ## 为什么需要这一列
///
/// 「升级后认回旧消息」原来只比正文、时间、通知 key 和群名/发送人。
/// 但两个不同应用完全可以弹出正文相同、时间相近的通知——只凭这些就把
/// 新通知认成旧消息，等于把别人的消息吞进另一条记录里。
/// 包名是系统实际给的身份，必须原样留下来当判据。
///
/// ## 旧数据不回填
///
/// 老行没有包名。**不从 `origin_app` 或应用显示名反推**：枚举多个应用会落到
/// `other`，反推出来的身份比没有更危险。没有包名的行在认回时走保守分支
/// （见 `notification_ingest.dart`），宁可多一条可见的重复，也不并错。
///
/// 可重复执行：先查 `PRAGMA table_info` 再加列。
Future<void> _migrateToV8(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final bool hasColumn = columns.any(
    (Map<String, Object?> row) => row['name'] == 'origin_package',
  );
  if (!hasColumn) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} ADD COLUMN origin_package TEXT',
    );
  }
}

/// v1 → v2：给附件表补 `orphaned_at`，让清理器能区分两种"没有关联安排"。
///
/// ## 为什么需要这一列
///
/// `attachments.arrangement_id` 的外键是 `ON DELETE SET NULL`。安排被永久删除后，
/// 附件行仍在，只是 `arrangement_id` 变空。而"刚导入还没挂上去"也是空。
/// 清理器看到一个空值，无法判断这是**合法状态**还是**该回收的残骸**，
/// 于是只能一律跳过——结果就是永久删除安排后图片永远留在手机里。
///
/// 补一列时间戳作为痕迹：删除安排时在同一个事务里先写它，外键随后把
/// `arrangement_id` 置空，痕迹仍在。
///
/// ## 可重复执行
///
/// 迁移可能因为进程被杀而重跑，所以先查列是否存在再加。SQLite 的
/// `ADD COLUMN` 没有 `IF NOT EXISTS`，只能靠 `PRAGMA table_info` 判断。
Future<void> _migrateToV2(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.attachments})',
  );
  final bool hasColumn = columns.any(
    (Map<String, Object?> row) => row['name'] == 'orphaned_at',
  );

  if (!hasColumn) {
    await db.execute(
      'ALTER TABLE ${Tables.attachments} ADD COLUMN orphaned_at TEXT',
    );
  }

  await db.execute(
    'CREATE INDEX IF NOT EXISTS ix_attachments_orphaned '
    'ON ${Tables.attachments} (orphaned_at)',
  );
}

/// v2 → v3：给安排表补 `recycle_source`，记下删除来自哪一侧。
/// （该迁移发生在项目二、当时两侧期限不同；项目三 D1 起统一 7 天，
/// 来源列保留用于区分"成对删除"与"只归档消息"，迁移逻辑本身不变。）
///
/// ## 旧数据怎么办
///
/// v2 里已经进回收站的行**没有来源信息**。这里明确写成 `legacy`，而不是
/// 看 `messageId` / `arrangementState` 去猜：猜错方向会把该清的留着、
/// 不该清的连带附件一起清掉。历史项不参与自动清理，用户仍可在回收站里
/// 手动恢复或永久删除。
///
/// 可重复执行：先查列是否存在；回填只影响空值，重跑不会覆盖已写入的来源。
Future<void> _migrateToV3(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final bool hasColumn = columns.any(
    (Map<String, Object?> row) => row['name'] == 'recycle_source',
  );
  if (!hasColumn) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} ADD COLUMN recycle_source TEXT',
    );
  }
  await db.execute(
    "UPDATE ${Tables.arrangements} SET recycle_source = 'legacy' "
    "WHERE message_state = 'recycle' AND recycle_source IS NULL",
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS ix_arrangements_recycle_source '
    'ON ${Tables.arrangements} (recycle_source)',
  );
}

/// v6 → v7（通知可靠性专项）：给安排表补五列，让「谁说了哪句」能逐条保存。
///
/// ## 五列各自解决什么
///
/// - `notification_messages`：结构化消息 JSON。**允许 NULL**，而且 NULL 有意
///   含义：v7 之前收的通知消息没有逐条记录，界面据此写「历史数据未记录」，
///   而不是假装系统当时只给了一条。新写入一定写 `'[]'` 或 JSON，不会是 NULL。
/// - `notification_extra_text`：结构化消息之外、系统另给的有效文本。
/// - `notification_revision`：同一通知的第几次内容变化。
/// - `notification_key`：`StatusBarNotification.key`，用于串联同一通知的更新。
/// - `body_merged`：正文是否由多个系统字段合并。
///
/// ## 旧数据不回填
///
/// 没有任何证据说明老行的原文当时来自哪几个字段，也没有逐条发送人。
/// 所有新列保持默认值（`notification_messages` 保持 NULL），不做反向拆解。
///
/// 可重复执行：每一列都先查 `PRAGMA table_info`。
Future<void> _migrateToV7(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final Set<String> names = columns
      .map((Map<String, Object?> row) => row['name']?.toString() ?? '')
      .toSet();

  if (!names.contains('notification_messages')) {
    // 故意不带 DEFAULT：老行必须是 NULL，才能和「系统确实没有结构化消息」区分开。
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} ADD COLUMN notification_messages TEXT',
    );
  }
  if (!names.contains('notification_extra_text')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      "ADD COLUMN notification_extra_text TEXT NOT NULL DEFAULT ''",
    );
  }
  if (!names.contains('notification_revision')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      'ADD COLUMN notification_revision INTEGER NOT NULL DEFAULT 0',
    );
  }
  if (!names.contains('notification_key')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} ADD COLUMN notification_key TEXT',
    );
  }
  if (!names.contains('body_merged')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      'ADD COLUMN body_merged INTEGER NOT NULL DEFAULT 0',
    );
  }
}

/// 从 [from] 升到 [to]。由 sqflite 的 `onUpgrade` 调用，已在事务内。
///
/// [migrations] 默认用 [kMigrations]；测试可以注入自己的脚本，
/// 用来验证"逐版执行 / 缺脚本报错 / 重复执行无副作用"这套机制本身。
///
/// v3 → v4：把"保留期"从 `recycle_source` 中拆出来，处理 30 天 → 7 天过渡。///
/// v3 把所有旧回收项都标成 `legacy`，若此时直接按新 7 天清理，刚升级的
/// 用户会在没看到新规则前丢掉 8 天、29 天的旧清单项。这里用已经落库的三条
/// 状态轴做**确定性归类**，并新增 `recycle_policy` 把结果写死：
///
/// - 旧清单侧：`message_state='recycle'` + `arrangement_state='deleted'`
///   + `deleted_at` 非空 → `legacyChecklist30`，原到期时间不变；
/// - 旧消息侧：回收中但安排未删 → `legacyMessage7`；
/// - 其他 → `unknown`，不自动清理，只允许用户手动处理。
///
/// 归类不使用标题、类型或 `messageId` 去猜。迁移只改这一列，
/// 不动原文、来源字段、删除时间、附件行和日志。
Future<void> _migrateToV4(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final bool hasColumn = columns.any(
    (Map<String, Object?> row) => row['name'] == 'recycle_policy',
  );
  if (!hasColumn) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      "ADD COLUMN recycle_policy TEXT NOT NULL DEFAULT 'unknown'",
    );
  }

  // 非回收项显式标 active，避免"历史未回收行"被后续规则误读。
  await db.execute(
    "UPDATE ${Tables.arrangements} SET recycle_policy = 'active' "
    "WHERE message_state != 'recycle'",
  );
  // v3 已经明确记录了来源的项：它们由当前版本代码写入，按新 7 天口径。
  await db.execute(
    "UPDATE ${Tables.arrangements} SET recycle_policy = 'current7' "
    "WHERE message_state = 'recycle' "
    "AND recycle_source IN ('checklist', 'message')",
  );
  // v2 旧清单侧：安排被删 + 消息进回收 + 有删除时间，是清单删除留下的确定痕迹。
  await db.execute(
    "UPDATE ${Tables.arrangements} SET recycle_policy = 'legacyChecklist30' "
    "WHERE message_state = 'recycle' "
    "AND (recycle_source = 'legacy' OR recycle_source IS NULL) "
    "AND arrangement_state = 'deleted' AND deleted_at IS NOT NULL",
  );
  // v2 旧消息侧：消息归档但安排继续有效，原本就是 7 天。
  await db.execute(
    "UPDATE ${Tables.arrangements} SET recycle_policy = 'legacyMessage7' "
    "WHERE message_state = 'recycle' "
    "AND (recycle_source = 'legacy' OR recycle_source IS NULL) "
    "AND arrangement_state != 'deleted' AND deleted_at IS NOT NULL",
  );

  await db.execute(
    'CREATE INDEX IF NOT EXISTS ix_arrangements_recycle_policy '
    'ON ${Tables.arrangements} (recycle_policy)',
  );
}

/// v4 → v5（项目五）：给安排表补两个"来源"列，并建通知去重回执表。
///
/// ## 两列
///
/// - `origin_app_name`：由包名映射出的应用显示名。系统通知只给包名，
///   枚举（`MessageSource`）装不下任意应用，没有这一列就只能显示「其他应用」。
/// - `capture_channel`：`manual` / `notification`，说明这条消息是用户自己
///   录进来的，还是从 Android 系统通知里收到的。默认 `manual` —— 历史数据
///   全部没有经过通知监听，这个默认值是事实，不是兜底猜测。
///
/// ## 一张表
///
/// `notification_receipts` 只存去重指纹（包名 / key / 时间 / 内容哈希），
/// **不存正文**。老库里当然一条都没有，无需回填。
///
/// 可重复执行：两列都先查 `PRAGMA table_info`，表和索引一律 `IF NOT EXISTS`。
Future<void> _migrateToV5(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final Set<String> names = columns
      .map((Map<String, Object?> row) => row['name']?.toString() ?? '')
      .toSet();

  if (!names.contains('origin_app_name')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} ADD COLUMN origin_app_name TEXT',
    );
  }
  if (!names.contains('capture_channel')) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      "ADD COLUMN capture_channel TEXT NOT NULL DEFAULT 'manual'",
    );
  }

  await db.execute(
    'CREATE TABLE IF NOT EXISTS ${Tables.notificationReceipts} ('
    'id TEXT PRIMARY KEY NOT NULL, '
    'package_name TEXT NOT NULL, '
    'notification_key TEXT, '
    'posted_at INTEGER NOT NULL, '
    'content_fingerprint TEXT NOT NULL, '
    'message_id TEXT, '
    'revisions INTEGER NOT NULL DEFAULT 0, '
    'created_at TEXT NOT NULL, '
    'updated_at TEXT NOT NULL)',
  );
  await db.execute(
    'CREATE UNIQUE INDEX IF NOT EXISTS ux_receipts_key '
    'ON ${Tables.notificationReceipts} (package_name, notification_key) '
    'WHERE notification_key IS NOT NULL',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS ix_receipts_fingerprint '
    'ON ${Tables.notificationReceipts} (content_fingerprint, posted_at)',
  );
  await db.execute(
    'CREATE INDEX IF NOT EXISTS ix_receipts_message '
    'ON ${Tables.notificationReceipts} (message_id)',
  );
}

/// v5 → v6（长正文与标题专项）：给安排表补 `notification_title`。
///
/// ## 为什么单独一列
///
/// v5 之前，系统通知的标题被当成消息摘要写进 `message_summary`。这一版
/// 起摘要改由本地规则生成（发送人 / 群名不能当摘要），系统原始标题必须
/// 另存一处，否则「标题是发送人」这条信息会在升级后彻底消失。
///
/// ## 旧数据不猜
///
/// 老行的 `message_summary` 里可能就躺着当时的系统标题，但**没有证据**
/// 说明它是系统给的还是别处来的，所以一律留空 `notification_title`，
/// 不回填、也不从摘要里反向拆。界面上少一行，好过编一行。
///
/// 可重复执行：先查 `PRAGMA table_info` 再加列。
Future<void> _migrateToV6(DatabaseExecutor db) async {
  final List<Map<String, Object?>> columns = await db.rawQuery(
    'PRAGMA table_info(${Tables.arrangements})',
  );
  final bool hasColumn = columns.any(
    (Map<String, Object?> row) => row['name'] == 'notification_title',
  );
  if (!hasColumn) {
    await db.execute(
      'ALTER TABLE ${Tables.arrangements} '
      "ADD COLUMN notification_title TEXT NOT NULL DEFAULT ''",
    );
  }
}

/// 从 [from] 升到 [to]。由 sqflite 的 `onUpgrade` 调用，已在事务内。
///
/// [migrations] 默认用 [kMigrations]；测试可以注入自己的脚本，
/// 用来验证"逐版执行 / 缺脚本报错 / 重复执行无副作用"这套机制本身。
///
/// 抛 [MigrationFailure] 时，sqflite 会回滚整个 `onUpgrade` 事务，
/// 数据库停留在旧版本——不会出现"升了一半"的表结构。
Future<void> runMigrations(
  DatabaseExecutor db, {
  required int from,
  required int to,
  Map<int, MigrationScript> migrations = kMigrations,
}) async {
  if (from >= to) {
    return;
  }
  if (from > kSchemaVersion) {
    throw MigrationFailure(
      '数据库结构版本($from)高于当前应用支持的版本($kSchemaVersion)，'
      '为避免写坏数据已停止打开。',
      fromVersion: from,
      toVersion: to,
    );
  }
  for (int version = from + 1; version <= to; version++) {
    final MigrationScript? script = migrations[version];
    if (script == null) {
      throw MigrationFailure(
        '缺少升级到 v$version 的迁移脚本，已停止升级以保护原数据库。',
        fromVersion: from,
        toVersion: to,
        failedVersion: version,
      );
    }
    await script(db);
  }
}

/// 迁移失败。
///
/// [message] 只描述结构与版本，**绝不带原文、密钥或用户内容**——
/// 这个对象最终会出现在错误页与日志里。
class MigrationFailure implements Exception {
  const MigrationFailure(
    this.message, {
    required this.fromVersion,
    required this.toVersion,
    this.failedVersion,
  });

  final String message;
  final int fromVersion;
  final int toVersion;

  /// 具体卡在哪一版；`null` 表示是版本检查阶段就失败了。
  final int? failedVersion;

  @override
  String toString() =>
      'MigrationFailure(v$fromVersion→v$toVersion${failedVersion == null ? '' : ' at v$failedVersion'}): $message';
}
