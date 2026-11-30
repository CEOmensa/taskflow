import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/models/persistence_models.dart';
import 'package:taskflow/data/repositories/repositories.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/task_item.dart';

/// write-through 的**契约测试**（V2.8 R1）。
///
/// ## 这份测试在守什么
///
/// 用户看到的「已完成 / 已保存 / 已删除」必须是**已落库**的意思。
/// 所以这里不用「调一下，然后看内存对不对」这种断言——那种断言在
/// write-behind 时代也是全绿的，正是它漏掉了 69 次强杀里的 20 次丢失。
///
/// 三条硬契约：
///
/// 1. **提交前不动内存**：调用后立刻检查，`_items` 必须还是旧的；
/// 2. **提交后才算成功**：`await` 返回时，库里的行已经是新值；
/// 3. **失败即回退**：事务抛错时，内存与库都不变，异常必须抛给调用方。
///
/// 另外补一条端到端：`await` 之后**不调 flush**，直接关库重开，数据仍在。
/// 这一条对应真机上「点完立刻强杀」的场景，只是把强杀换成了关库。
void main() {
  setUpAll(sqfliteFfiInit);

  final ArrangementStore store = ArrangementStore.instance;
  late _FakeArrangementRepository repo;

  setUp(() {
    store.detachRepositoryForTest();
  });

  tearDown(() async {
    store.detachRepositoryForTest();
  });

  /// 接上一个可控的假库。`commitDelay` 用来制造「还没提交」的窗口。
  Future<void> boot({
    Duration commitDelay = Duration.zero,
  }) async {
    repo = _FakeArrangementRepository(commitDelay: commitDelay);
    await store.loadFromRepository(
      repo,
      seedIfEmpty: ArrangementStore.buildInitialSeed(),
    );
  }

  /// 建库之后再打开失败开关：播种也要写库，先失败就连库都建不起来。
  Future<void> bootBroken() async {
    await boot();
    repo.failWrites = true;
  }

  /// 内存状态的紧凑指纹：id + 三条状态轴 + 完成态。
  ///
  /// 用它整体比对，比逐个字段断言更能抓住「悄悄少了一条 / 顺序变了」。
  String fingerprint() => store.all
      .map((Arrangement a) => '${a.id}/${a.isCompleted}/'
          '${a.messageState.name}/${a.arrangementState.name}/'
          '${a.isAiSuggested}')
      .join('|');

  group('失败即回退', () {
    test('事务失败：内存与库都不变，异常必须抛给调用方', () async {
      await bootBroken();
      final Arrangement target = store.confirmedArrangements.first;
      final String before = fingerprint();

      await expectLater(
        store.toggle(target.id),
        throwsA(isA<LocalWriteException>()),
        reason: '写失败必须抛异常，不能静默返回成功',
      );

      expect(fingerprint(), before, reason: '内存一个字节都不该动');
      expect(repo.rows[target.id]?.isCompleted, target.isCompleted,
          reason: '库里也不该有半截写入');
      expect(store.lastWriteError, isNotNull);
      expect(store.isWriting(target.id), isFalse, reason: '失败后要解除处理中');
      expect(store.hasPendingWrites, isFalse);
    });

    test('失败之后再成功一次：错误状态被清掉，数据正常落库', () async {
      await bootBroken();
      final Arrangement target = store.confirmedArrangements.first;

      await expectLater(
        store.toggle(target.id),
        throwsA(isA<LocalWriteException>()),
      );
      expect(store.lastWriteError, isNotNull);

      // 换成一个能写的库，模拟「用户重试一次就好了」。
      repo.failWrites = false;
      expect(await store.toggle(target.id), isTrue);

      expect(store.lastWriteError, isNull);
      expect(store.byId(target.id)?.isCompleted, isTrue);
      expect(repo.rows[target.id]?.isCompleted, isTrue);
    });
  });

  group('提交前不动内存', () {
    test('toggle：await 之前内存是旧值，await 之后才是新值', () async {
      await boot(commitDelay: const Duration(milliseconds: 40));
      final Arrangement target = store.confirmedArrangements.first;
      final bool before = target.isCompleted;
      final int commitsBefore = repo.commits;

      final Future<bool> pending = store.toggle(target.id);

      // 同步检查：此刻事务还没走到，内存必须还是旧的。
      expect(store.isWriting(target.id), isTrue, reason: '界面据此显示处理中');
      expect(store.byId(target.id)?.isCompleted, before);
      expect(repo.commits, commitsBefore, reason: '同步阶段不该已经提交');

      expect(await pending, isTrue);

      expect(store.isWriting(target.id), isFalse);
      expect(store.byId(target.id)?.isCompleted, !before);
      expect(repo.commits, commitsBefore + 1);
      expect(repo.rows[target.id]?.isCompleted, !before);
    });

    test('并发两次写同一条：串行执行，后一次看到前一次的结果', () async {
      await boot(commitDelay: const Duration(milliseconds: 10));
      final Arrangement target = store.confirmedArrangements.first;
      final bool before = target.isCompleted;
      final int commitsBefore = repo.commits;

      final Future<bool> first = store.toggle(target.id);
      final Future<bool> second = store.toggle(target.id);
      await Future.wait(<Future<bool>>[first, second]);

      // 翻两次 = 回到原值。如果两次都在旧快照上计算，结果会只翻一次。
      expect(store.byId(target.id)?.isCompleted, before);
      expect(repo.commits, commitsBefore + 2);
    });
  });

  group('每个关键写操作都等到提交', () {
    /// 每个用例：造一个合法的写动作，返回它的 Future。
    final Map<String, Future<void> Function()> cases =
        <String, Future<void> Function()>{
      '新建安排': () => store.createArrangement(
            type: ArrangementType.task,
            title: '契约测试：新建',
          ),
      '编辑安排': () {
        final Arrangement a = store.confirmedArrangements.first;
        return store.updateArrangement(
          a.id,
          type: a.arrangementType ?? ArrangementType.task,
          title: '契约测试：改过标题',
        );
      },
      '完成 / 撤销完成': () => store.toggle(store.confirmedArrangements.first.id),
      '调整时间': () => store.move(store.confirmedArrangements.first.id, 7 * 60),
      '删除安排': () =>
          store.removeArrangement(store.confirmedArrangements.first.id),
      '删除并拿快照': () async {
        await store.removeArrangementSnapshot(
          store.confirmedArrangements.first.id,
        );
      },
      '新增任务（旧入口）': () => store.addTask(
            TaskItem(id: 'r1-task-new', title: '契约测试：旧入口'),
          ),
      '编辑任务（旧入口）': () {
        final TaskItem? t = store.confirmedArrangements.first.toTask();
        return store.updateTask(
          (t ?? TaskItem(id: 'r1-task-fallback', title: 'x'))
              .copyWith(title: '契约测试：旧入口改过'),
        );
      },
      '消息转安排': () {
        final Arrangement m = store.pendingMessages.first;
        return store.convert(
          m.messageId!,
          type: ArrangementType.task,
          title: '契约测试：转化',
        );
      },
      '转化为已处理': () {
        final Arrangement m = store.pendingMessages.first;
        return store.markProcessed(m.messageId!);
      },
      '移入回收站': () {
        final Arrangement m = store.pendingMessages.first;
        return store.moveToRecycle(m.messageId!);
      },
      '确认 AI 建议': () {
        final List<Arrangement> s = store.aiSuggestions;
        if (s.isEmpty) {
          // 种子里没有建议时，用一条消息造一个「不可能」的写，
          // 让这条用例自己说出来，而不是静默跳过。
          throw StateError('种子数据里没有 AI 建议，这条契约无法验证');
        }
        return store.confirmSuggestion(s.first.id);
      },
      '清空演示数据': () => store.resetToSeed(),
    };

    cases.forEach((String name, Future<void> Function() run) {
      test('$name：提交完成前库与内存都不动，完成后才算成功', () async {
        await boot(commitDelay: const Duration(milliseconds: 15));
        final String before = fingerprint();
        final int commitsBefore = repo.commits;

        final Future<void> pending = run();

        expect(repo.commits, commitsBefore, reason: '同步阶段不该已经提交');
        expect(fingerprint(), before, reason: '同步阶段不该动内存');
        expect(store.hasPendingWrites, isTrue, reason: '应当有一笔写在途');

        await pending;

        expect(repo.commits, greaterThan(commitsBefore), reason: '返回前必须提交过');
        expect(store.hasPendingWrites, isFalse, reason: '返回时不该还有在途写入');
      });
    });
  });

  group('真数据库：await 返回即已落盘', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() async {
      await AppDatabase.instance?.close();
      store.detachRepositoryForTest();
      tempDir = await Directory.systemTemp.createTemp('taskflow_r1');
      dbPath = '${tempDir.path}/taskflow.db';
    });

    tearDown(() async {
      store.detachRepositoryForTest();
      await AppDatabase.instance?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> openReal() async {
      final AppDatabase database = await AppDatabase.open(
        password: '',
        path: dbPath,
        factory: databaseFactoryFfi,
      );
      await store.loadFromRepository(
        SqliteArrangementRepository(SqliteDatabaseContext(database.db)),
        seedIfEmpty: ArrangementStore.buildInitialSeed(),
      );
    }

    test('await 之后不调 flush，直接关库重开：改动仍在', () async {
      await openReal();
      final Arrangement target = store.confirmedArrangements.first;

      await store.toggle(target.id);
      // 故意不调 flush()：write-through 的意义就是「不需要等人来收尾」。
      await AppDatabase.instance?.close();
      store.detachRepositoryForTest();

      await openReal();
      expect(store.byId(target.id)?.isCompleted, isTrue,
          reason: 'await 返回时数据必须已经在库里');
    });

    test('新建安排：await 之后关库重开，新记录还在且在最前', () async {
      await openReal();
      final Arrangement created = await store.createArrangement(
        type: ArrangementType.personal,
        title: '关库前一刻新建的',
      );

      await AppDatabase.instance?.close();
      store.detachRepositoryForTest();

      await openReal();
      expect(store.all.first.id, created.id);
      expect(store.byId(created.id)?.arrangementTitle, '关库前一刻新建的');
    });
  });
}

/// 可控的假仓储。
///
/// 为什么不直接用真库做失败注入：真库很难在「提交那一刻」失败，
/// 而这一组用例要的正是那一刻——磁盘满、句柄失效都发生在 commit。
class _FakeArrangementRepository implements ArrangementRepository {
  _FakeArrangementRepository({this.commitDelay = Duration.zero});

  /// 模拟的「数据库表」。
  final Map<String, Arrangement> rows = <String, Arrangement>{};

  /// 打开后所有提交都失败（模拟磁盘满、句柄失效）。
  bool failWrites = false;

  final Duration commitDelay;

  /// 成功提交的事务数（断言「提交前 / 提交后」用）。
  int commits = 0;

  @override
  Future<List<Arrangement>> loadAll() async => rows.values.toList();

  @override
  Future<Arrangement?> findById(String id) async => rows[id];

  @override
  Future<Arrangement?> findByMessageId(String messageId) async {
    for (final Arrangement a in rows.values) {
      if (a.messageId == messageId) {
        return a;
      }
    }
    return null;
  }

  @override
  Future<void> save(Arrangement arrangement, {double? sortIndex}) async {
    _guard();
    rows[arrangement.id] = arrangement;
    commits++;
  }

  @override
  Future<void> saveAll(List<Arrangement> items) async {
    _guard();
    for (final Arrangement a in items) {
      rows[a.id] = a;
    }
    commits++;
  }

  @override
  Future<void> replaceAll(List<Arrangement> items) async {
    _guard();
    rows
      ..clear()
      ..addAll(<String, Arrangement>{
        for (final Arrangement a in items) a.id: a,
      });
    commits++;
  }

  @override
  Future<void> delete(String id) async {
    _guard();
    rows.remove(id);
    commits++;
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {
    _guard();
  }

  @override
  Future<T> runInTransaction<T>(
    Future<T> Function(DataTransaction txn) action,
  ) async {
    if (commitDelay > Duration.zero) {
      await Future<void>.delayed(commitDelay);
    }
    if (failWrites) {
      // 真实事务在 commit 之前失败：一行都没写进去。
      throw StateError('模拟：磁盘写入失败');
    }
    // 在副本上做，成功才合并——与真实事务的语义一致，
    // 保证「失败时库也不变」不是靠调用方自觉。
    final Map<String, Arrangement> staged = Map<String, Arrangement>.of(rows);
    final T result = await action(_FakeTransaction(staged));
    rows
      ..clear()
      ..addAll(staged);
    commits++;
    return result;
  }

  void _guard() {
    if (failWrites) {
      throw StateError('模拟：磁盘写入失败');
    }
  }

  @override
  Stream<RepositoryChange> get changes =>
      const Stream<RepositoryChange>.empty();

  @override
  Future<void> dispose() async {}
}

class _FakeTransaction implements DataTransaction {
  _FakeTransaction(this.rows);

  final Map<String, Arrangement> rows;

  @override
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex}) async {
    rows[arrangement.id] = arrangement;
  }

  @override
  Future<void> deleteArrangement(String id) async {
    rows.remove(id);
  }

  @override
  Future<void> reorder(List<String> idsInOrder) async {}

  @override
  Future<void> saveAttachment(AttachmentRecord record) async {}

  @override
  Future<void> deleteAttachment(String id) async {}

  @override
  Future<void> appendLog(OperationLogEntry entry) async {}

  @override
  Future<void> putSetting(String key, String value) async {}

  @override
  Future<void> saveNotificationReceipt(NotificationReceipt receipt) {
    // 这个替身只服务「安排写入」的契约测试，从来没有通知回执要写。
    // **明确抛未实现**而不是静默 no-op：将来真有调用方走到这里时，
    // 必须立刻暴露，而不是伪造一次成功的事务。
    throw UnimplementedError('_FakeTransaction 不支持通知回执');
  }
}
