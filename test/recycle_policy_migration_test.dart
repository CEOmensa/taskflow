import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/local/migrations.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

import 'support/fake_attachment_cipher.dart';
import 'support/fake_images.dart';

/// 项目三补验：真实 SQLite 的 v3 → v4 升级与首次启动自动清理。
///
/// 这里不造"假 v3 表"——先用当前代码建库、写数据，再把 v4 新增的列和索引
/// 退回去，让 AppDatabase.open 真正走 onUpgrade。这样升级脚本和建表语句
/// 任何一边漂移，测试都会失败。
void main() {
  setUpAll(sqfliteFfiInit);

  final DateTime now = DateTime(2026, 12, 1, 12);

  late Directory dir;
  late String dbPath;
  late AppDatabase upgraded;
  late SqliteDatabaseContext context;
  late SqliteArrangementRepository repo;
  late AttachmentService attachments;
  late Directory attachmentDir;
  late FakeAttachmentCipher cipher;
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => now);
  });

  tearDown(() async {
    store.detachRepositoryForTest();
    try {
      await context.dispose();
    } catch (_) {
      // 测试在打开数据库前就失败时，context 还没初始化。
    }
    try {
      await upgraded.close();
    } catch (_) {
      // 同上；失败路径也要尽量释放句柄，否则临时目录删不掉。
    }
    AppClock.reset();
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  });

  Future<Directory> freshDir(String prefix) =>
      Directory.systemTemp.createTemp(prefix);

  Future<Map<String, AttachmentRecord>> makeV3Database(
    String path, {
    required List<Arrangement> rows,
    List<({String id, String? arrangementId})> imageSpecs = const <({String id, String? arrangementId})>[],
  }) async {
    final Map<String, AttachmentRecord> imported =
        <String, AttachmentRecord>{};
    final AppDatabase created = await AppDatabase.open(
      password: '',
      path: path,
      factory: databaseFactoryFfi,
    );
    final SqliteDatabaseContext ctx = SqliteDatabaseContext(created.db);
    final SqliteArrangementRepository repository = SqliteArrangementRepository(ctx);
    for (final Arrangement row in rows) {
      await repository.save(row);
    }
    if (imageSpecs.isNotEmpty) {
      cipher = FakeAttachmentCipher();
      final AttachmentService service = AttachmentService(
        repository: SqliteAttachmentRepository(ctx),
        cipher: cipher,
        overrideAttachmentsDirectory: Directory('${dirname(path)}/attachments'),
      );
      for (final spec in imageSpecs) {
        final File source = File('${dirname(path)}/${spec.id}-source.png');
        await source.writeAsBytes(fakePng(width: 16, height: 16), flush: true);
        imported[spec.id] = await service.importImage(
          sourcePath: source.path,
          fileName: '${spec.id}.png',
          mimeType: 'image/png',
          arrangementId: spec.arrangementId,
        );
      }
    }

    // 退回 v3 形状：只去掉 v4 新增的列和索引。
    await created.db.execute(
      'DROP INDEX IF EXISTS ix_arrangements_recycle_policy',
    );
    await created.db.execute(
      'ALTER TABLE ${Tables.arrangements} DROP COLUMN recycle_policy',
    );
    await created.db.execute('PRAGMA user_version = 3');
    await created.close();
    await File('$path.schema').writeAsString('3', flush: true);
    return imported;
  }

  Arrangement recycled({
    required String id,
    required int daysAgo,
    required ArrangementState arrangementState,
    required RecycleSource source,
    String? messageId,
    DateTime? deletedAt,
  }) {
    return Arrangement(
      id: id,
      messageId: messageId,
      originalText: '原文-$id',
      messageSummary: '摘要-$id',
      origin: const MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '班级群',
        sender: '学习委员',
      ),
      receivedAt: now.subtract(Duration(days: daysAgo + 1)),
      messageState: MessageState.recycle,
      arrangementType: ArrangementType.task,
      arrangementTitle: '安排-$id',
      dueAt: now.add(const Duration(days: 1)),
      arrangementState: arrangementState,
      deletedAt: deletedAt ?? now.subtract(Duration(days: daysAgo)),
      recycleSource: source,
    );
  }

  Future<Map<String, Object?>> attachmentRow(String id) async {
    final List<Map<String, Object?>> rows = await upgraded.db.query(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return rows.single;
  }

  test('v3→v4：旧清单 6/8/29/30 天、旧消息 7 天、来源不明项分别归类', () async {
    dir = await freshDir('taskflow_policy_v4');
    dbPath = '${dir.path}/taskflow.db';
    attachmentDir = Directory('${dir.path}/attachments');

    final List<Arrangement> rows = <Arrangement>[
      recycled(
        id: 'legacy-c-6',
        daysAgo: 6,
        arrangementState: ArrangementState.deleted,
        source: RecycleSource.legacy,
      ),
      recycled(
        id: 'legacy-c-8',
        daysAgo: 8,
        arrangementState: ArrangementState.deleted,
        source: RecycleSource.legacy,
      ),
      recycled(
        id: 'legacy-c-29',
        daysAgo: 29,
        arrangementState: ArrangementState.deleted,
        source: RecycleSource.legacy,
      ),
      recycled(
        id: 'legacy-c-30',
        daysAgo: 30,
        arrangementState: ArrangementState.deleted,
        source: RecycleSource.legacy,
      ),
      recycled(
        id: 'legacy-m-7',
        daysAgo: 7,
        arrangementState: ArrangementState.active,
        source: RecycleSource.legacy,
        messageId: 'legacy-m-7',
      ),
      Arrangement(
        id: 'legacy-unknown',
        messageId: 'legacy-unknown',
        originalText: '来源不明',
        messageState: MessageState.recycle,
        arrangementState: ArrangementState.deleted,
        deletedAt: null,
        recycleSource: RecycleSource.legacy,
      ),
      Arrangement(
        id: 'new-c-6',
        messageState: MessageState.recycle,
        arrangementState: ArrangementState.deleted,
        deletedAt: now.subtract(const Duration(days: 6)),
        recycleSource: RecycleSource.checklist,
        recycleRetentionPolicy: RecycleRetentionPolicy.current7,
      ),
      Arrangement(
        id: 'new-m-8',
        messageId: 'new-m-8',
        messageState: MessageState.recycle,
        arrangementState: ArrangementState.active,
        deletedAt: now.subtract(const Duration(days: 8)),
        recycleSource: RecycleSource.message,
        recycleRetentionPolicy: RecycleRetentionPolicy.current7,
      ),
      Arrangement(
        id: 'active-keep',
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        arrangementType: ArrangementType.task,
        arrangementTitle: '仍在清单里',
      ),
    ];

    final Map<String, AttachmentRecord> imported = await makeV3Database(
      dbPath,
      rows: rows,
      imageSpecs: <({String id, String? arrangementId})>[
        (id: 'att-old-29', arrangementId: 'legacy-c-29'),
        (id: 'att-old-30', arrangementId: 'legacy-c-30'),
        (id: 'att-msg-8', arrangementId: 'legacy-c-8'),
        (id: 'att-active', arrangementId: 'active-keep'),
      ],
    );

    // 自证：确实是 v3 库，且 v4 列不存在。
    final Database raw = await databaseFactoryFfi.openDatabase(dbPath);
    final int rawVersion =
        (await raw.rawQuery('PRAGMA user_version')).first.values.first! as int;
    final List<String> rawColumns = (await raw
            .rawQuery('PRAGMA table_info(${Tables.arrangements})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    await raw.close();
    expect(rawVersion, 3);
    expect(rawColumns, isNot(contains('recycle_policy')));

    upgraded = await AppDatabase.open(
      password: '',
      path: dbPath,
      factory: databaseFactoryFfi,
    );
    context = SqliteDatabaseContext(upgraded.db);
    repo = SqliteArrangementRepository(context);
    attachments = AttachmentService(
      repository: SqliteAttachmentRepository(context),
      cipher: cipher,
      overrideAttachmentsDirectory: attachmentDir,
    );

    final Map<String, Arrangement> before = <String, Arrangement>{
      for (final Arrangement a in await repo.loadAll()) a.id: a,
    };
    expect(before.length, rows.length, reason: '迁移一条都不能丢');

    for (final String id in <String>[
      'legacy-c-6',
      'legacy-c-8',
      'legacy-c-29',
      'legacy-c-30',
    ]) {
      expect(before[id]!.recycleRetentionPolicy,
          RecycleRetentionPolicy.legacyChecklist30,
          reason: '$id 是旧清单项，不能按 7 天缩短');
      expect(before[id]!.recycleRetentionDays, 30);
      expect(before[id]!.recycleSource, RecycleSource.legacy);
      expect(before[id]!.originalText, '原文-$id');
      expect(
        before[id]!.receivedAt,
        now.subtract(Duration(days: int.parse(id.split('-').last) + 1)),
      );
    }
    expect(
      before['legacy-m-7']!.recycleRetentionPolicy,
      RecycleRetentionPolicy.legacyMessage7,
    );
    expect(
      before['legacy-unknown']!.recycleRetentionPolicy,
      RecycleRetentionPolicy.unknown,
    );
    expect(
      before['legacy-unknown']!.autoPurgeEligible,
      isFalse,
      reason: '来源不明的历史项不参与自动清理',
    );
    expect(
      before['new-c-6']!.recycleRetentionPolicy,
      RecycleRetentionPolicy.current7,
    );
    expect(
      before['new-m-8']!.recycleRetentionPolicy,
      RecycleRetentionPolicy.current7,
    );
    expect(
      before['active-keep']!.recycleRetentionPolicy,
      RecycleRetentionPolicy.active,
    );

    // 升级只加了一列：附件行和密文都还在。
    final AttachmentRecord old29 = imported['att-old-29']!;
    final AttachmentRecord old30 = imported['att-old-30']!;
    expect((await attachmentRow(old29.id))['arrangement_id'], 'legacy-c-29');
    expect((await attachmentRow(old30.id))['arrangement_id'], 'legacy-c-30');
    expect(File('${attachmentDir.path}/${old29.id}.enc').existsSync(), isTrue);

    // ---- 首次启动自动清理 ----
    await store.loadFromRepository(repo);
    final int removed = await store.purgeExpired(now: now);
    expect(removed, 3, reason: '30 天旧清单、7 天旧消息、8 天新消息各清一条');

    expect(store.byId('legacy-c-6'), isNotNull);
    expect(store.byId('legacy-c-8'), isNotNull);
    expect(store.byId('legacy-c-29'), isNotNull);
    expect(store.byId('legacy-c-30'), isNull);
    expect(store.byId('legacy-unknown'), isNotNull);
    expect(store.byId('new-c-6'), isNotNull);

    final Arrangement? messageLeft = store.byId('legacy-m-7');
    expect(messageLeft, isNotNull, reason: '消息侧过期只清消息，安排保留');
    expect(messageLeft!.hasMessage, isFalse);
    expect(store.byId('new-m-8')!.hasMessage, isFalse);

    // 清单侧到期的项：附件打孤儿痕迹；未到期项的附件仍可读。
    expect((await attachmentRow(old30.id))['orphaned_at'], isNotNull);
    expect((await attachmentRow(old29.id))['orphaned_at'], isNull);
    expect((await attachments.readBytes(old29)).isNotEmpty, isTrue);
    final AttachmentCleanupReport report = await attachments.reconcileOrphans(
      arrangementExists: (String id) async => store.byId(id) != null,
    );
    expect(report.rowsRemoved, 1);
    expect(File('${attachmentDir.path}/${old30.id}.enc').existsSync(), isFalse);
    expect(File('${attachmentDir.path}/${old29.id}.enc').existsSync(), isTrue);
    expect(File('${dir.path}/att-old-29-source.png').existsSync(), isTrue,
        reason: '相册原图不在应用目录，永不被清理');

    // 恢复后图片仍可读。
    expect(await store.restoreRecycledArrangement('legacy-c-29'), isTrue);
    expect((await attachments.readBytes(old29)).isNotEmpty, isTrue);
    expect(store.byId('legacy-c-29')!.recycleRetentionPolicy,
        RecycleRetentionPolicy.active);

    await context.dispose();
    await upgraded.close();
  });

  test('v4 迁移中途失败：整版回滚到 v3，原数据与结构不被破坏', () async {
    dir = await freshDir('taskflow_policy_fail');
    dbPath = '${dir.path}/taskflow.db';

    await makeV3Database(
      dbPath,
      rows: <Arrangement>[
        Arrangement(
          id: 'keep-active',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
          arrangementTitle: '不能丢的安排',
        ),
        recycled(
          id: 'keep-old',
          daysAgo: 8,
          arrangementState: ArrangementState.deleted,
          source: RecycleSource.legacy,
        ),
      ],
    );

    final Map<int, MigrationScript> failing = Map<int, MigrationScript>.of(
      kMigrations,
    );
    failing[4] = (DatabaseExecutor db) async {
      await db.execute(
        'ALTER TABLE ${Tables.arrangements} '
        "ADD COLUMN recycle_policy TEXT NOT NULL DEFAULT 'unknown'",
      );
      await db.execute(
        "UPDATE ${Tables.arrangements} SET recycle_policy = 'legacyChecklist30'",
      );
      throw StateError('模拟 v4 迁移到一半失败');
    };

    await expectLater(
      AppDatabase.open(
        password: '',
        path: dbPath,
        factory: databaseFactoryFfi,
        migrations: failing,
      ),
      throwsA(isA<DatabaseOpenFailure>()),
    );

    final Database raw = await databaseFactoryFfi.openDatabase(dbPath);
    final int version =
        (await raw.rawQuery('PRAGMA user_version')).first.values.first! as int;
    final List<String> columns = (await raw
            .rawQuery('PRAGMA table_info(${Tables.arrangements})'))
        .map((Map<String, Object?> r) => r['name']! as String)
        .toList();
    final List<Map<String, Object?>> rows = await raw.query(
      Tables.arrangements,
      columns: <String>['id', 'arrangement_title'],
      orderBy: 'id',
    );
    await raw.close();

    expect(version, 3, reason: '失败后必须停在旧版本');
    expect(columns, isNot(contains('recycle_policy')),
        reason: '半列都不能留下');
    expect(rows, hasLength(2));
    expect(rows.map((Map<String, Object?> r) => r['id']),
        containsAll(<String>['keep-active', 'keep-old']));
    expect(await File('$dbPath.schema').readAsString(), '3');
    expect(
      dir
          .listSync()
          .where((FileSystemEntity e) => e.path.contains('.bak'))
          .toList(),
      isNotEmpty,
      reason: '升级前备份仍在，用户还有退路',
    );
  });
}

String dirname(String path) {
  final int slash = path.lastIndexOf(RegExp(r'[\\/]'));
  return slash < 0 ? '.' : path.substring(0, slash);
}
