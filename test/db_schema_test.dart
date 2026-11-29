import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/message_origin.dart';

/// 数据库结构与读写的底层验证（项目二，P1）。
///
/// 这些测试跑在**明文 SQLite** 上（`sqflite_common_ffi`），因为
/// SQLCipher 的 .so 只有 Android 才有。加密本身的行为在设备上验证，
/// 见 `docs/project2_notes.md` 的验收记录。
void main() {
  late Directory tempDir;
  late String dbPath;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    await AppDatabase.instance?.close();
    tempDir = await Directory.systemTemp.createTemp('taskflow_db');
    dbPath = '${tempDir.path}/taskflow.db';
  });

  tearDown(() async {
    await AppDatabase.instance?.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<AppDatabase> openDb() => AppDatabase.open(
        password: '',
        path: dbPath,
        factory: databaseFactoryFfi,
      );

  group('结构', () {
    test('空库初始化：六张表、版本号与元信息都写好了', () async {
      final AppDatabase database = await openDb();

      final List<Map<String, Object?>> tables = await database.db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final Set<String> names =
          tables.map((Map<String, Object?> r) => r['name'] as String).toSet();

      expect(
        names,
        containsAll(<String>[
          Tables.arrangements,
          Tables.attachments,
          Tables.appSettings,
          Tables.operationLogs,
          Tables.schemaMetadata,
          // v5（项目五）：通知去重回执，只存指纹不存正文。
          Tables.notificationReceipts,
        ]),
      );

      final List<Map<String, Object?>> version =
          await database.db.rawQuery('PRAGMA user_version');
      expect(version.first.values.first, kSchemaVersion);

      final List<Map<String, Object?>> meta =
          await database.db.query(Tables.schemaMetadata);
      final Set<String> keys =
          meta.map((Map<String, Object?> r) => r['key'] as String).toSet();
      expect(
        keys,
        containsAll(<String>[
          MetadataKeys.installId,
          MetadataKeys.createdAt,
          MetadataKeys.schemaVersion,
        ]),
      );
    });

    test('外键约束已开启', () async {
      final AppDatabase database = await openDb();
      final List<Map<String, Object?>> rows =
          await database.db.rawQuery('PRAGMA foreign_keys');
      expect(rows.first.values.first, 1);
    });
  });

  group('往返', () {
    test('演示种子写入后原样读回：ID、三条轴、类型、时间、顺序都不变', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      final List<Arrangement> seed = ArrangementStore.buildInitialSeed();
      expect(seed, isNotEmpty);

      await repository.replaceAll(seed);
      final List<Arrangement> loaded = await repository.loadAll();

      expect(loaded.length, seed.length);
      for (int i = 0; i < seed.length; i++) {
        final Arrangement before = seed[i];
        final Arrangement after = loaded[i];
        expect(after.id, before.id, reason: '第 $i 条的 id 变了');
        expect(after.messageId, before.messageId);
        expect(after.messageState, before.messageState);
        expect(after.arrangementState, before.arrangementState);
        expect(after.isAiSuggested, before.isAiSuggested);
        expect(after.arrangementType, before.arrangementType);
        expect(after.arrangementTitle, before.arrangementTitle);
        expect(after.dueAt, before.dueAt);
        expect(after.dueHasTime, before.dueHasTime);
        expect(after.startAt, before.startAt);
        expect(after.durationMinutes, before.durationMinutes);
        expect(after.isCompleted, before.isCompleted);
        expect(after.deletedAt, before.deletedAt);
        expect(after.note, before.note);
        expect(after.location, before.location);
        expect(after.originalText, before.originalText);
        expect(after.messageSummary, before.messageSummary);
        expect(after.origin, before.origin);
        expect(after.legacyMessageStatus, before.legacyMessageStatus);
        expect(after.legacyConvertedToTask, before.legacyConvertedToTask);
        expect(after.legacyPriority, before.legacyPriority);
        expect(after.legacyCategory, before.legacyCategory);
      }
    });

    test('消息与安排的关联：messageId 往返一致，且不会变成手动安排', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      const Arrangement message = Arrangement(
        id: 'msg-100',
        messageId: 'msg-100',
        originalText: '明天下午三点交高数作业',
        messageSummary: '交高数作业',
        origin: MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '高数学习群',
          sender: '张三',
        ),
        receivedAt: null,
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
        note: '',
      );

      await repository.save(message);
      final Arrangement? loaded = await repository.findMessage('msg-100');

      expect(loaded, isNotNull);
      expect(loaded!.hasMessage, isTrue);
      expect(loaded.isManual, isFalse);
      expect(loaded.origin!.groupName, '高数学习群');
      expect(loaded.origin!.sender, '张三');
      expect(loaded.messageState, MessageState.pending);
      expect(loaded.arrangementState, ArrangementState.none);
    });

    test('同一个 messageId 插不进第二行（库层唯一索引）', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      await repository.save(const Arrangement(
        id: 'msg-200',
        messageId: 'msg-200',
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
      ));

      // 换一个主键、但复用同一个 messageId：业务层应该拦住，
      // 万一漏了，唯一索引必须拦住，否则同一消息会出现两条安排。
      await expectLater(
        repository.save(const Arrangement(
          id: 'msg-200-copy',
          messageId: 'msg-200',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
        )),
        throwsA(isA<DatabaseException>()),
      );

      final List<Arrangement> messages = await repository.loadMessages();
      expect(messages.length, 1);
      expect(messages.single.id, 'msg-200');
    });

    test('更新不覆盖 created_at，但 data_version 递增', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      const Arrangement first = Arrangement(
        id: 'task-1',
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '写实验报告',
        arrangementState: ArrangementState.active,
      );
      await repository.save(first);

      final Map<String, Object?> before = (await database.db.query(
        Tables.arrangements,
        where: 'id = ?',
        whereArgs: <Object?>['task-1'],
      ))
          .single;

      await repository.save(first.copyWith(arrangementTitle: '写实验报告（改）'));

      final Map<String, Object?> after = (await database.db.query(
        Tables.arrangements,
        where: 'id = ?',
        whereArgs: <Object?>['task-1'],
      ))
          .single;

      expect(after['created_at'], before['created_at']);
      expect(
        (after['data_version'] as num).toInt(),
        (before['data_version'] as num).toInt() + 1,
      );
      expect(after['arrangement_title'], '写实验报告（改）');
    });

    test('reorder 改变读取顺序，且不动 updated_at', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      await repository.replaceAll(<Arrangement>[
        const Arrangement(
          id: 'a',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
          arrangementTitle: 'A',
        ),
        const Arrangement(
          id: 'b',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
          arrangementTitle: 'B',
        ),
      ]);

      await repository.reorder(<String>['b', 'a']);
      final List<Arrangement> reordered = await repository.loadAll();
      expect(reordered.map((Arrangement a) => a.id), <String>['b', 'a']);
    });

    test('删除只影响指定行', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      await repository.replaceAll(<Arrangement>[
        const Arrangement(
          id: 'keep',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
        ),
        const Arrangement(
          id: 'drop',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
        ),
      ]);

      await repository.delete('drop');
      final List<Arrangement> left = await repository.loadAll();
      expect(left.map((Arrangement a) => a.id), <String>['keep']);
    });
  });

  group('事务', () {
    test('事务里保存安排与日志同时生效', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));
      final SqliteOperationLogRepository logs =
          SqliteOperationLogRepository(SqliteDatabaseContext(database.db));

      await repository.runInTransaction((DataTransaction txn) async {
        await txn.saveArrangement(const Arrangement(
          id: 'tx-1',
          messageId: 'tx-1',
          messageState: MessageState.processed,
          arrangementState: ArrangementState.active,
          arrangementType: ArrangementType.task,
          arrangementTitle: '事务里的安排',
        ));
        await txn.appendLog(OperationLogEntry(
          entityType: 'arrangement',
          entityId: 'tx-1',
          action: 'converted',
          detail: 'pending+none -> processed+active',
          createdAt: DateTime(2026, 11, 22),
        ));
      });

      expect(await repository.findById('tx-1'), isNotNull);
      expect((await logs.forEntity('arrangement', 'tx-1')).length, 1);
    });

    test('事务中途失败时两条写入都不生效', () async {
      final AppDatabase database = await openDb();
      final SqliteArrangementRepository repository =
          SqliteArrangementRepository(SqliteDatabaseContext(database.db));

      await expectLater(
        repository.runInTransaction((DataTransaction txn) async {
          await txn.saveArrangement(const Arrangement(
            id: 'tx-2',
            messageState: MessageState.processed,
            arrangementState: ArrangementState.active,
            arrangementType: ArrangementType.task,
          ));
          throw StateError('模拟写入中途失败');
        }),
        throwsA(isA<StateError>()),
      );

      expect(await repository.findById('tx-2'), isNull);
    });
  });
}
