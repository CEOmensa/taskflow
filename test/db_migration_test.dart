import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/local/migrations.dart';

/// 迁移机制本身的验证（项目二，P1）。
///
/// 注意：当前 schema 还是 v1，没有真实升级脚本。这些测试验证的是
/// **机制**——逐版执行、缺脚本报错、重复执行不重复改表、降级拒绝。
/// 等出现第一个真实迁移（v1→v2）时，再补一条"旧库升级后数据数量不变"的用例。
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
}
