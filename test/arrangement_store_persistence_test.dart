import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// `ArrangementStore` 接库之后的行为（项目二，P1）。
///
/// 每个用例都走「操作 → flush → 关库 → 重开库 → 再读」这条路径：
/// 只断言内存状态是测不出持久化的，必须真的关掉再打开。
void main() {
  setUpAll(sqfliteFfiInit);

  final ArrangementStore store = ArrangementStore.instance;
  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    await AppDatabase.instance?.close();
    store.detachRepositoryForTest();
    tempDir = await Directory.systemTemp.createTemp('taskflow_store');
    dbPath = '${tempDir.path}/taskflow.db';
  });

  tearDown(() async {
    await store.flush();
    store.detachRepositoryForTest();
    await AppDatabase.instance?.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// 模拟一次应用启动：开库 → 建仓储 → 灌进 Store。
  Future<void> boot({List<Arrangement>? seed}) async {
    final AppDatabase database = await AppDatabase.open(
      password: '',
      path: dbPath,
      factory: databaseFactoryFfi,
    );
    final SqliteArrangementRepository repository =
        SqliteArrangementRepository(SqliteDatabaseContext(database.db));
    await store.loadFromRepository(repository, seedIfEmpty: seed);
  }

  Future<void> restart({List<Arrangement>? seed}) async {
    await store.flush();
    await AppDatabase.instance?.close();
    await boot(seed: seed);
  }

  test('新数据库为空，创建的安排在重启后保留', () async {
    await boot();
    expect(store.all, isEmpty);

    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '新建的安排',
    );
    await restart();

    expect(store.all, hasLength(1));
    expect(store.byId(created.id)?.arrangementTitle, '新建的安排');
  });

  test('首次安装写入种子；第二次启动读的是同一份数据，不会重灌', () async {
    final List<Arrangement> seed = ArrangementStore.buildInitialSeed();
    await boot(seed: seed);
    expect(store.all.length, seed.length);

    // 第二次启动：即便仍然传了 seedIfEmpty，库非空就不该覆盖。
    await restart(seed: seed);
    expect(store.all.length, seed.length);
    expect(store.all.first.id, seed.first.id);
  });

  test('勾选完成后重开数据库：完成状态还在', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement target = store.confirmedArrangements.first;
    expect(target.isCompleted, isFalse);

    await store.toggle(target.id);
    await restart();

    expect(store.byId(target.id)?.isCompleted, isTrue);
  });

  test('新建安排插在最前，重开数据库后顺序不变', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement created = await store.createArrangement(
      type: ArrangementType.task,
      title: '刚加的任务',
    );
    expect(store.all.first.id, created.id);

    await restart();
    expect(store.all.first.id, created.id);
    expect(store.byId(created.id)?.arrangementTitle, '刚加的任务');
  });

  test('消息转安排：关联保留、只有一条、重开后仍是有效安排', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement pending = store.pendingMessages.first;
    final String messageId = pending.messageId!;

    final Arrangement? converted = await store.convert(
      messageId,
      type: ArrangementType.task,
      title: '转化出来的安排',
      durationMinutes: 30,
    );
    expect(converted, isNotNull);
    expect(converted!.messageId, messageId);

    await restart();

    final Arrangement? again = store.byMessageId(messageId);
    expect(again, isNotNull);
    expect(again!.id, converted.id);
    expect(again.arrangementState, ArrangementState.active);
    expect(again.messageState, MessageState.processed);
    expect(again.arrangementTitle, '转化出来的安排');
    // 同一 messageId 在库里只能有一行。
    expect(
      store.messages.where((Arrangement a) => a.messageId == messageId).length,
      1,
    );
  });

  test('回收站：删除后重开仍在回收站，恢复后回到已处理且安排还在', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement pending = store.pendingMessages.first;
    final String messageId = pending.messageId!;
    final Arrangement? converted = await store.convert(
      messageId,
      type: ArrangementType.task,
      title: '会被回收的安排',
    );
    expect(converted, isNotNull);

    await store.moveToRecycle(messageId);
    await restart();

    final Arrangement? recycled = store.byMessageId(messageId);
    expect(recycled!.messageState, MessageState.recycle);
    expect(recycled.deletedAt, isNotNull);

    await store.restoreFromRecycle(messageId);
    await restart();

    final Arrangement? restored = store.byMessageId(messageId);
    expect(restored!.messageState, MessageState.processed);
    expect(restored.arrangementState, ArrangementState.active);
    expect(restored.deletedAt, isNull);
  });

  test('永久删除消息：关联安排保留，消息字段被剥离', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement pending = store.pendingMessages.first;
    final String messageId = pending.messageId!;
    final Arrangement converted = (await store.convert(
      messageId,
      type: ArrangementType.task,
      title: '删消息也不该消失的安排',
    ))!;

    await store.moveToRecycle(messageId);
    await store.purgeMessage(messageId);
    await restart();

    final Arrangement? kept = store.byId(converted.id);
    expect(kept, isNotNull);
    expect(kept!.hasMessage, isFalse);
    expect(kept.arrangementState, ArrangementState.active);
    expect(kept.arrangementTitle, '删消息也不该消失的安排');
  });

  test('清空演示数据后重开：落库的是新种子，不是旧操作结果', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final Arrangement target = store.confirmedArrangements.first;
    await store.toggle(target.id);
    await store.flush();

    await store.resetToSeed();
    await restart();

    final Arrangement? reloaded = store.byId(target.id);
    expect(reloaded, isNotNull);
    expect(reloaded!.isCompleted, isFalse);
  });

  test('AI 建议确认后落库，重开仍是正式安排', () async {
    await boot(seed: ArrangementStore.buildInitialSeed());
    final List<Arrangement> suggestions = store.aiSuggestions;
    if (suggestions.isEmpty) {
      // 种子变了导致没有建议时，跳过而不是伪造一条。
      return;
    }
    final Arrangement suggestion = suggestions.first;
    expect(await store.confirmSuggestion(suggestion.id), isTrue);

    await restart();

    final Arrangement? confirmed = store.byId(suggestion.id);
    expect(confirmed!.isAiSuggested, isFalse);
  });
}
