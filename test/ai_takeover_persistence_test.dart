import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';

class FailingSettings implements SettingsRepository {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async =>
      throw StateError('disk error');
  @override
  Future<void> remove(String key) async {}
  @override
  Future<Map<String, String>> readAll() async => {};
}

class LegacySettings implements SettingsRepository {
  final data = <String, String>{
    'ai_takeover_settings_v1': '{"enabled":true,"mode":"confirm"}',
  };
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    data.remove(key);
  }

  @override
  Future<Map<String, String>> readAll() async => Map.of(data);
}

void main() {
  final store = AiTakeoverStore.instance;
  setUp(() async {
    store.resetForTest();
    ArrangementStore.instance.resetForTest();
    await ArrangementStore.instance.loadFromRepository(
      FailingArrangementRepository(),
      seedIfEmpty: const <Arrangement>[],
    );
  });
  tearDown(() {
    store.resetForTest();
    ArrangementStore.instance.resetForTest();
    ArrangementStore.instance.detachRepositoryForTest();
  });

  test('重启后从数据库恢复已保存的开关和模式，关闭后也能恢复', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      for (final statement in kCreateTableStatements) {
        await db.execute(statement);
      }
      final settings = SqliteSettingsRepository(SqliteDatabaseContext(db));
      await store.attachSettings(settings);
      await store.enable(mode: AiTakeoverMode.automatic);
      store.resetForTest();
      await store.attachSettings(settings);
      expect(store.enabled, isTrue);
      expect(store.mode, AiTakeoverMode.automatic);
      await store.disable();
      store.resetForTest();
      await store.attachSettings(settings);
      expect(store.enabled, isFalse);
      expect(store.mode, AiTakeoverMode.automatic);
    } finally {
      await db.close();
    }
  });

  test('设置写失败时不发布已开启或已切换', () async {
    await store.attachSettings(FailingSettings());
    await expectLater(
      store.enable(mode: AiTakeoverMode.automatic),
      throwsStateError,
    );
    expect(store.enabled, isFalse);
    expect(store.mode, AiTakeoverMode.automatic);
  });
  test('旧版先确认迁移为全自动，保留开启状态', () async {
    await store.attachSettings(LegacySettings());
    expect(store.enabled, isTrue);
    expect(store.mode, AiTakeoverMode.automatic);
  });
  test('待确认草稿可恢复，原文改变时不复用旧结果', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      for (final statement in kCreateTableStatements) {
        await db.execute(statement);
      }
      final settings = SqliteSettingsRepository(SqliteDatabaseContext(db));
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'draft-1',
          summary: '下周可能有作业',
          detail: '下周可能有作业',
          receivedAt: DateTime(2026, 12, 7),
          status: MessageStatus.review,
        ),
      );
      await store.attachSettings(settings);
      await store.enable();
      final before = store.draftOf('draft-1');
      expect(before, isNotNull);
      store.resetForTest();
      await store.attachSettings(settings);
      expect(store.draftOf('draft-1')?.title, before!.title);
      final previous = ArrangementStore.instance
          .byMessageId('draft-1')!
          .toInboxMessage();
      expect(
        await ArrangementStore.instance.applyMessage(
          previous!.copyWith(detail: '内容已经发生变化', summary: '内容已经发生变化'),
        ),
        isTrue,
      );
      store.resetForTest();
      await store.attachSettings(settings);
      expect(store.draftOf('draft-1'), isNull);
      await store.runPending();
      expect(store.draftOf('draft-1'), isNotNull);
      await store.discardDraft('draft-1');
      store.resetForTest();
      await store.attachSettings(settings);
      expect(store.draftOf('draft-1'), isNull);
      await store.runPending();
      expect(store.draftOf('draft-1'), isNull, reason: '已取消的同一版本不应重新生成');
    } finally {
      await db.close();
    }
  });
}
