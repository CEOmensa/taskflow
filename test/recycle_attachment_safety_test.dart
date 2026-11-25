import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_attachment_cipher.dart';
import 'support/fake_images.dart';

/// V2.11：清单删除 / 恢复 / 永久删除时，附件必须跟着记录走对。
///
/// 用真实 SQLite + 真AttachmentService（假密钥但真文件 I/O），因为这里要验的
/// 正是 `ON DELETE SET NULL` + `orphaned_at` 这条链在真库上的行为；内存假仓储
/// 没有外键，验不出「删 A 的安排会不会误摘 B 的附件」。
void main() {
  late Directory tempDir;
  late Directory attachmentsDir;
  late String dbPath;
  late AppDatabase database;
  late SqliteDatabaseContext context;
  late SqliteArrangementRepository arrangements;
  late AttachmentService service;
  final DateTime now = DateTime(2026, 11, 25, 12);
  final ArrangementStore store = ArrangementStore.instance;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    AppClock.use(() => now);
    tempDir = await Directory.systemTemp.createTemp('taskflow_recycle_att');
    attachmentsDir = Directory('${tempDir.path}/attachments');
    await attachmentsDir.create(recursive: true);
    dbPath = '${tempDir.path}/taskflow.db';
    database = await AppDatabase.open(
      password: '',
      path: dbPath,
      factory: databaseFactoryFfi,
    );
    context = SqliteDatabaseContext(database.db);
    arrangements = SqliteArrangementRepository(context);
    service = AttachmentService(
      repository: SqliteAttachmentRepository(context),
      cipher: FakeAttachmentCipher(),
      overrideAttachmentsDirectory: attachmentsDir,
    );
    await store.loadFromRepository(arrangements);
  });

  tearDown(() async {
    store.detachRepositoryForTest();
    await database.close();
    await context.dispose();
    AppClock.reset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 建一条带一张真图片的记录，返回图片记录与相册里的原图。
  Future<({AttachmentRecord record, File source})> seedWithImage(
    String id,
  ) async {
    await store.createArrangement(
      type: ArrangementType.task,
      title: '带图任务 $id',
      id: id,
      dueAt: now.add(const Duration(days: 1)),
    );
    final File source = File('${tempDir.path}/$id-photo.png');
    await source.writeAsBytes(fakePng(width: 16, height: 16), flush: true);
    final AttachmentRecord record = await service.importImage(
      sourcePath: source.path,
      fileName: '$id-photo.png',
      mimeType: 'image/png',
      arrangementId: id,
    );
    return (record: record, source: source);
  }

  Future<Map<String, Object?>> rowOf(String id) async {
    final List<Map<String, Object?>> rows = await database.db.query(
      Tables.attachments,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    return rows.single;
  }

  test('清单删除 → 恢复：附件记录、密文、来源原图一处不动', () async {
    final ({AttachmentRecord record, File source}) a =
        await seedWithImage('att-recycle-a');
    await store.recycleArrangementSnapshot('att-recycle-a');

    Map<String, Object?> row = await rowOf(a.record.id);
    expect(row['arrangement_id'], 'att-recycle-a', reason: '软删除不摘附件');
    expect(row['orphaned_at'], isNull);
    expect((await service.readBytes(a.record)).isNotEmpty, isTrue);
    expect(a.source.existsSync(), isTrue, reason: '相册原图绝不能动');

    expect(await store.restoreRecycledArrangement('att-recycle-a'), isTrue);
    row = await rowOf(a.record.id);
    expect(row['arrangement_id'], 'att-recycle-a');
    expect((await service.readBytes(a.record)).isNotEmpty, isTrue,
        reason: '恢复后仍能解密读出');
  });

  test('永久删除：只给被删记录的附件打孤儿痕迹，别人的附件和原图都还在', () async {
    final ({AttachmentRecord record, File source}) a =
        await seedWithImage('att-purge-a');
    final ({AttachmentRecord record, File source}) b =
        await seedWithImage('att-keep-b');

    await store.recycleArrangementSnapshot('att-purge-a');
    expect(await store.purgeRecycledArrangement('att-purge-a'), isTrue);

    final Map<String, Object?> removed = await rowOf(a.record.id);
    expect(removed['arrangement_id'], isNull,
        reason: '外键置空是数据库层的行为');
    expect(removed['orphaned_at'], isNotNull,
        reason: '痕迹必须在同一个删除事务里写下，启动对账才可回收');

    final Map<String, Object?> kept = await rowOf(b.record.id);
    expect(kept['arrangement_id'], 'att-keep-b', reason: '另一条安排不受影响');
    expect(kept['orphaned_at'], isNull);

    final AttachmentCleanupReport report = await service.reconcileOrphans(
      arrangementExists: (String id) async => store.byId(id) != null,
    );
    expect(report.rowsRemoved, 1);
    expect(File('${attachmentsDir.path}/${a.record.id}.enc').existsSync(), isFalse);
    expect(File('${attachmentsDir.path}/${b.record.id}.enc').existsSync(), isTrue);
    expect(a.source.existsSync(), isTrue, reason: '用户手机相册原图不在应用目录里');
    expect(b.source.existsSync(), isTrue);
  });

  test('撤销刚删除的带图安排：记录从回收站整条回来，附件不用重建', () async {
    final ({AttachmentRecord record, File source}) a =
        await seedWithImage('att-undo-a');
    final removed = await store.recycleArrangementSnapshot('att-undo-a');
    expect(removed, isNotNull);
    expect(
      await store.undoRecycledArrangement(removed!.snapshot, index: removed.index),
      isTrue,
    );

    final Map<String, Object?> row = await rowOf(a.record.id);
    expect(row['arrangement_id'], 'att-undo-a');
    expect((await service.readBytes(a.record)).isNotEmpty, isTrue);
  });
}
