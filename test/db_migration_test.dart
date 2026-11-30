import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/local/migrations.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

/// 迁移机制本身的验证（项目二，P1）。
///
/// 前六条验证的是**机制**——逐版执行、缺脚本报错、重复执行不重复改表、降级拒绝。
/// 最后一条是 v1 → v2 的**真实迁移**：老用户手机上的库只有 v1 的附件表，
/// 升级后必须既补上 `orphaned_at`，又一条数据都不少。
///
/// 这一条以前不存在（当时没有真实迁移可测）。现在 v2 加了列，就必须有——
/// 只测"机制"不测"这一版脚本",等于没测用户真正会走的那条路。
void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE probe (id TEXT PRIMARY KEY)');
  });

  tearDown(() async {
    await db.close();
  });

  test('v1→v3 按顺序执行 v2、v3，不跳过任何一版', () async {
    final List<int> ran = <int>[];
    final Map<int, MigrationScript> scripts = <int, MigrationScript>{
      2: (DatabaseExecutor d) async {
        ran.add(2);
        await d.execute('ALTER TABLE probe ADD COLUMN v2 TEXT');
      },
      3: (DatabaseExecutor d) async {
        ran.add(3);
        await d.execute('ALTER TABLE probe ADD COLUMN v3 TEXT');
      },
    };

    await runMigrations(db, from: 1, to: 3, migrations: scripts);

    expect(ran, <int>[2, 3]);
    final List<Map<String, Object?>> columns =
        await db.rawQuery('PRAGMA table_info(probe)');
    expect(
      columns.map((Map<String, Object?> c) => c['name']),
      containsAll(<String>['id', 'v2', 'v3']),
    );
  });

  test('缺少某一版的脚本时报错，而不是"跳过去"', () async {
    await expectLater(
      runMigrations(
        db,
        from: 1,
        to: 3,
        migrations: <int, MigrationScript>{
          2: (DatabaseExecutor d) async {},
          // 3 缺失
        },
      ),
      throwsA(
        isA<MigrationFailure>().having(
          (MigrationFailure e) => e.failedVersion,
          'failedVersion',
          3,
        ),
      ),
    );
  });

  test('from >= to 时直接返回，不执行任何脚本', () async {
    int calls = 0;
    await runMigrations(
      db,
      from: 1,
      to: 1,
      migrations: <int, MigrationScript>{
        2: (DatabaseExecutor d) async => calls++,
      },
    );
    expect(calls, 0);
  });

  test('重复执行到同一版本不会重复改表（进程中断后重启的场景）', () async {
    final Map<int, MigrationScript> scripts = <int, MigrationScript>{
      2: (DatabaseExecutor d) async {
        // 正确的写法：先判断列在不在，再决定加不加。
        final List<Map<String, Object?>> columns =
            await d.rawQuery('PRAGMA table_info(probe)');
        final bool exists =
            columns.any((Map<String, Object?> c) => c['name'] == 'added');
        if (!exists) {
          await d.execute('ALTER TABLE probe ADD COLUMN added TEXT');
        }
      },
    };

    await runMigrations(db, from: 1, to: 2, migrations: scripts);
    // 第二次：版本已经是 2，框架直接返回，不会重跑脚本。
    await runMigrations(db, from: 2, to: 2, migrations: scripts);

    final List<Map<String, Object?>> columns =
        await db.rawQuery('PRAGMA table_info(probe)');
    expect(
      columns.where((Map<String, Object?> c) => c['name'] == 'added').length,
      1,
    );
  });

  test('库版本高于当前应用支持版本时拒绝打开', () async {
    await expectLater(
      runMigrations(db, from: kSchemaVersion + 1, to: kSchemaVersion + 2),
      throwsA(isA<MigrationFailure>()),
    );
  });

  test('脚本抛错时向上传播，由外层事务回滚', () async {
    await expectLater(
      runMigrations(
        db,
        from: 1,
        to: 2,
        migrations: <int, MigrationScript>{
          2: (DatabaseExecutor d) async {
            await d.execute('ALTER TABLE probe ADD COLUMN half TEXT');
            throw StateError('模拟升级到一半失败');
          },
        },
      ),
      throwsA(isA<StateError>()),
    );
  });

  // ---------------------------------------------------------------------------
  // 真实的 v1 → v2：老用户手机上那条路
  // ---------------------------------------------------------------------------
  test('真实 v1 → v2：补上 orphaned_at 与索引，原有数据一条不少', () async {
    final Directory dir = await Directory.systemTemp
        .createTemp('taskflow_migrate_v2');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    final String path = '${dir.path}/taskflow.db';

    // ---- 1. 造一份 v1 形状的库 ----
    //
    // 不手抄八张表的 DDL：抄进测试里迟早和 `database_schema.dart` 对不上，
    // 而对不上的迁移测试会给出"过了"的假象。v1 与 v2 的差别只有两件东西
    // （`attachments.orphaned_at` 列、`ix_attachments_orphaned` 索引），
    // 所以让当前代码建库、写入数据，再把这两件东西**退回去**。
    final AppDatabase created = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    final SqliteDatabaseContext ctx1 = SqliteDatabaseContext(created.db);
    await SqliteArrangementRepository(ctx1).save(Arrangement(
      id: 'arr-old',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
      arrangementType: ArrangementType.task,
      arrangementTitle: '升级前就存在的安排',
    ));
    final SqliteAttachmentRepository att1 = SqliteAttachmentRepository(ctx1);
    await att1.save(_storedAttachment('att-900-0aaa', 'arr-old'));
    await att1.save(_storedAttachment('att-901-0bbb', null));

    await created.db.execute('DROP INDEX IF EXISTS ix_attachments_orphaned');
    await created.db.execute(
      'ALTER TABLE ${Tables.attachments} DROP COLUMN orphaned_at',
    );
    await created.db.execute('PRAGMA user_version = 1');
    await created.close();
    // sidecar 也要退回 1：它决定"升级前要不要备份"。不退的话这条测试
    // 看起来还是过了，但实际走的是"无需备份"的分支，与老用户现场不符。
    await File('$path.schema').writeAsString('1', flush: true);

    // ---- 2. 自证"确实是一份 v1 库"----
    //
    // 少了这一步，`DROP COLUMN` 万一悄悄失败，后面所有断言都在 v2 库上跑，
    // 迁移根本没被触发，却依然全绿。
    final Database raw = await databaseFactoryFfi.openDatabase(path);
    final int v1Version =
        (await raw.rawQuery('PRAGMA user_version')).first.values.first! as int;
    final List<String> v1Columns = (await raw
            .rawQuery('PRAGMA table_info(${Tables.attachments})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    final List<Map<String, Object?>> v1Data = await raw.query(
      Tables.attachments,
      columns: <String>['id', 'arrangement_id'],
      orderBy: 'id',
    );
    await raw.close();
    expect(v1Version, 1, reason: '造出来的必须真的是 v1');
    expect(v1Columns, isNot(contains('orphaned_at')));
    expect(v1Data.length, 2);

    // ---- 3. 升级 ----
    final AppDatabase upgraded = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    addTearDown(() => upgraded.close());

    final int version = (await upgraded.db
            .rawQuery('PRAGMA user_version'))
        .first
        .values
        .first! as int;
    expect(version, kSchemaVersion);

    final List<String> columns = (await upgraded.db
            .rawQuery('PRAGMA table_info(${Tables.attachments})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    expect(columns, contains('orphaned_at'));

    final List<Map<String, Object?>> indexes = await upgraded.db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' "
      "AND name='ix_attachments_orphaned'",
    );
    expect(indexes, hasLength(1), reason: '索引没建起来，清理器的查询会全表扫');

    // 升级前的那份必须被备份下来（`_needsUpgrade` 为真时才走这条）。
    final List<String> backups = dir
        .listSync()
        .map((FileSystemEntity e) => e.path)
        .where((String p) => p.contains('.bak'))
        .toList();
    expect(backups, isNotEmpty, reason: '升级前备份是老数据最后一道保险');

    // ---- 4. 数据一条不少，且旧行的语义没被改写 ----
    final SqliteDatabaseContext ctx2 = SqliteDatabaseContext(upgraded.db);
    final SqliteAttachmentRepository att2 = SqliteAttachmentRepository(ctx2);

    final AttachmentRecord? linked = await att2.findById('att-900-0aaa');
    expect(linked, isNotNull);
    expect(linked!.arrangementId, 'arr-old');
    expect(linked.orphanedAt, isNull);
    expect(
      linked.isOrphaned,
      isFalse,
      reason: '升级上来的旧行 orphaned_at 为空 = 正常记录，不能被当成垃圾清掉',
    );

    final AttachmentRecord? loose = await att2.findById('att-901-0bbb');
    expect(loose, isNotNull);
    expect(loose!.arrangementId, isNull);
    expect(
      loose.isOrphaned,
      isFalse,
      reason: '从未关联安排的附件在升级后仍是合法记录',
    );

    expect(
      await SqliteArrangementRepository(ctx2).findById('arr-old'),
      isNotNull,
    );
  });

  // ---------------------------------------------------------------------------
  // 真实的 v2 → v3：老用户的回收站记录不能被猜成 7 天或 30 天
  // ---------------------------------------------------------------------------
  test('真实 v2 → v4：旧清单回收行标 legacy 但按原 30 天策略保留', () async {
    final Directory dir = await Directory.systemTemp
        .createTemp('taskflow_migrate_v3');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    final String path = '${dir.path}/taskflow.db';

    // 用当前代码建库、写两条数据，再退回 v2 的形状（与 v1→v2 用例同法，
    // 不手抄 DDL）：一条正常安排、一条已经在回收站的历史消息。
    final AppDatabase created = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    final SqliteDatabaseContext ctx = SqliteDatabaseContext(created.db);
    final SqliteArrangementRepository repo = SqliteArrangementRepository(ctx);
    await repo.save(Arrangement(
      id: 'arr-active',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
      arrangementType: ArrangementType.task,
      arrangementTitle: '升级前就存在的安排',
    ));
    await repo.save(Arrangement(
      id: 'msg-old-recycled',
      messageId: 'msg-old-recycled',
      messageState: MessageState.recycle,
      arrangementState: ArrangementState.deleted,
      arrangementType: ArrangementType.task,
      arrangementTitle: '升级前就在回收站',
      deletedAt: DateTime(2026, 11, 1, 9),
    ));
    await created.db.execute(
      'DROP INDEX IF EXISTS ix_arrangements_recycle_source',
    );
    await created.db.execute(
      'ALTER TABLE ${Tables.arrangements} DROP COLUMN recycle_source',
    );
    await created.db.execute('PRAGMA user_version = 2');
    await created.close();
    await File('$path.schema').writeAsString('2', flush: true);

    // 自证：确实是 v2 库，且两行都还在。
    final Database raw = await databaseFactoryFfi.openDatabase(path);
    final int version =
        (await raw.rawQuery('PRAGMA user_version')).first.values.first! as int;
    final List<String> columns = (await raw
            .rawQuery('PRAGMA table_info(${Tables.arrangements})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    await raw.close();
    expect(version, 2);
    expect(columns, isNot(contains('recycle_source')));

    // 升级。
    final AppDatabase upgraded = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    addTearDown(() => upgraded.close());
    final SqliteArrangementRepository after = SqliteArrangementRepository(
      SqliteDatabaseContext(upgraded.db),
    );
    final Arrangement? active = await after.findById('arr-active');
    final Arrangement? recycled = await after.findById('msg-old-recycled');

    expect(active, isNotNull, reason: '旧数据一条不少');
    expect(active!.arrangementTitle, '升级前就存在的安排');
    expect(active.recycleSource, isNull, reason: '不在回收站的记录不该被标来源');

    expect(recycled, isNotNull);
    expect(recycled!.arrangementTitle, '升级前就在回收站');
    expect(recycled.deletedAt, DateTime(2026, 11, 1, 9));
    expect(
      recycled.recycleSource,
      RecycleSource.legacy,
      reason: '来源无从判断的历史项显式标 legacy，不猜 7 天也不猜 30 天',
    );
    expect(
      recycled.recycleRetentionPolicy,
      RecycleRetentionPolicy.legacyChecklist30,
      reason: '回收 + 安排已删是旧清单侧删除的确定痕迹，沿用原 30 天',
    );
    expect(recycled.recycleRetentionDays, 30);
    expect(
      recycled.isExpired(DateTime(2026, 11, 30)),
      isFalse,
      reason: '2026-11-01 删除的旧清单项到 11-30 仍未满 30 天',
    );
  });

  // ---------------------------------------------------------------------------
  // 真实的 v7 → v8：补上来源包名，但不回填、不反推
  // ---------------------------------------------------------------------------
  test('真实 v7 → v8：补 origin_package，旧行留空且状态不变', () async {
    final Directory dir = await Directory.systemTemp
        .createTemp('taskflow_migrate_v8');
    addTearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
    final String path = '${dir.path}/taskflow.db';

    final AppDatabase created = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    final SqliteDatabaseContext ctx = SqliteDatabaseContext(created.db);
    final SqliteArrangementRepository repo = SqliteArrangementRepository(ctx);
    await repo.save(Arrangement(
      id: 'msg-v7',
      messageId: 'msg-v7',
      originalText: '升级前收进来的一条通知',
      messageSummary: '旧消息',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.none,
      arrangementType: ArrangementType.task,
      arrangementTitle: '升级前就存在的安排',
      notificationKey: 'k-v7',
      origin: const MessageOrigin(
        app: MessageSource.wechat,
        appName: '微信',
        type: MessageSourceType.group,
        groupName: '测试群',
      ),
    ));
    await created.db.execute(
      'ALTER TABLE ${Tables.arrangements} DROP COLUMN origin_package',
    );
    await created.db.execute('PRAGMA user_version = 7');
    await created.close();
    await File('$path.schema').writeAsString('7', flush: true);

    // 自证：确实是一份 v7 库。
    final Database raw = await databaseFactoryFfi.openDatabase(path);
    final int version =
        (await raw.rawQuery('PRAGMA user_version')).first.values.first! as int;
    final List<String> before = (await raw
            .rawQuery('PRAGMA table_info(${Tables.arrangements})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    await raw.close();
    expect(version, 7);
    expect(before, isNot(contains('origin_package')));

    final AppDatabase upgraded = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    addTearDown(() => upgraded.close());

    final List<Map<String, Object?>> rows = await upgraded.db.query(
      Tables.arrangements,
      columns: <String>['id', 'origin_package', 'notification_key', 'origin_app'],
      where: 'id = ?',
      whereArgs: <Object?>['msg-v7'],
    );
    expect(rows, hasLength(1), reason: '旧数据一条不少');
    expect(rows.single['origin_package'], isNull, reason: '不回填：旧行没有包名');
    expect(rows.single['notification_key'], 'k-v7', reason: '已有列不受影响');
    expect(rows.single['origin_app'], MessageSource.wechat.name);

    final Arrangement? after = await SqliteArrangementRepository(
      SqliteDatabaseContext(upgraded.db),
    ).findById('msg-v7');
    expect(after, isNotNull);
    expect(after!.originPackage, '', reason: '读出来是空串 = 不知道来源');
    expect(after.originalText, '升级前收进来的一条通知');
    expect(after.messageState, MessageState.processed, reason: '用户处理过的状态不能被升级改写');
  });
}

/// 一条"已经存在"的附件记录，用来验证升级不丢数据。
AttachmentRecord _storedAttachment(String id, String? arrangementId) {
  return AttachmentRecord(
    id: id,
    arrangementId: arrangementId,
    fileName: 'photo.png',
    mimeType: 'image/png',
    byteSize: 4,
    sha256: 'deadbeef',
    nonce: '',
    storagePath: 'attachments/$id.enc',
    createdAt: DateTime(2026, 11, 20, 9),
  );
}
