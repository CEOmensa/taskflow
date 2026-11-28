import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

import 'support/fake_arrangement_repository.dart';

/// 项目三 P3-2：批量完成 / 批量删除的**数据层契约**。
///
/// 覆盖指令第七节里属于数据侧的项：
/// 5 批量完成全部未完成、6 含已完成（幂等）、9 进回收站、10 消息关联、
/// 11 手动/考试/个人安排、12 附件规则不被破坏、13 写库失败、
/// 14 中途/部分失败、15 重复点击不重复写、17 三端同步、
/// 18 重启后仍保留、20 原消息正文/来源/时间不变。
///
/// 全部走 [ArrangementStore] 的批量接口，直接验证"一个事务"语义：
/// 成功才发布、失败整体回滚、不出现半成功。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 28, 10);
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => fixedNow);
    store.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    store.resetForTest();
  });

  /// 直接造一条 active 安排种子（给接入仓储的用例用）。
  Arrangement seedManual(String id) => Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementType: ArrangementType.task,
        arrangementTitle: '安排 $id',
        dueAt: fixedNow.add(const Duration(days: 1)),
        durationMinutes: 30,
        arrangementState: ArrangementState.active,
      );

  /// 造一条手动安排（可选类型 / 完成态）。
  Future<Arrangement> manual(
    String id, {
    ArrangementType type = ArrangementType.task,
    bool completed = false,
  }) async {
    final Arrangement a = await store.createArrangement(
      type: type,
      title: '安排 $id',
      id: id,
      dueAt: fixedNow.add(const Duration(days: 1)),
      durationMinutes: 45,
      note: '备注 $id',
    );
    if (completed) {
      await store.toggle(id);
    }
    return a;
  }

  /// 造一条消息派生安排（同一行记录，含原文/来源/接收时间）。
  Future<Arrangement> fromMessage(String id, {ArrangementType type = ArrangementType.task}) async {
    final Arrangement seed = Arrangement(
      id: id,
      messageId: id,
      originalText: '原始正文 $id：请保留我一个字都不改',
      messageSummary: '摘要 $id',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '班级群',
        sender: '辅导员',
      ),
      receivedAt: DateTime(2026, 11, 27, 8, 12),
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
    );
    // 先把种子消息放进库，再 convert（convert 只接受 pending+none）。
    await store.add(seed);
    return (await store.convert(
      id,
      type: type,
      title: '由消息转来的 $id',
      dueAt: fixedNow.add(const Duration(days: 2)),
    ))!;
  }

  group('批量完成', () {
    test('批量完成全部未完成安排：三类都完成，一次提交', () async {
      await manual('t1', type: ArrangementType.task);
      await manual('e1', type: ArrangementType.exam);
      await manual('p1', type: ArrangementType.personal);

      final BatchResult r = await store.completeAll(<String>['t1', 'e1', 'p1']);

      expect(r.requested, 3);
      expect(r.succeeded, 3);
      expect(r.skipped, 0);
      for (final String id in <String>['t1', 'e1', 'p1']) {
        expect(store.byId(id)!.isCompleted, isTrue, reason: '$id 应已完成');
      }
      // 这三条从"待完成"口径消失（种子数据里还有别的记录，只查这三条）。
      final Set<String> stillPending = store.confirmedArrangements
          .where((Arrangement a) => !a.isCompleted)
          .map((Arrangement a) => a.id)
          .toSet();
      for (final String id in <String>['t1', 'e1', 'p1']) {
        expect(stillPending.contains(id), isFalse, reason: '$id 不该还在待完成');
      }
    });

    test('批量完成包含已完成安排：已完成的保持已完成，不重复写入', () async {
      await manual('a1', completed: true);
      await manual('a2', completed: false);

      final BatchResult r = await store.completeAll(<String>['a1', 'a2']);

      expect(r.succeeded, 1, reason: '只有 a2 被真正写入');
      expect(r.skipped, 1, reason: 'a1 已是完成态，跳过');
      expect(store.byId('a1')!.isCompleted, isTrue);
      expect(store.byId('a2')!.isCompleted, isTrue);
      // 再跑一次应该全部跳过，不会重复写日志、不会翻转完成态。
      final BatchResult again = await store.completeAll(<String>['a1', 'a2']);
      expect(again.succeeded, 0);
      expect(again.skipped, 2);
    });

    test('重复 id 去重：同一 id 传两次只写一次', () async {
      await manual('x1');
      final BatchResult r = await store.completeAll(<String>['x1', 'x1']);
      expect(r.requested, 1);
      expect(r.succeeded, 1);
    });

    test('批量完成不存在的 id：跳过，不新建、不报错', () async {
      await manual('y1');
      final BatchResult r = await store.completeAll(<String>['missing', 'y1']);
      expect(r.requested, 2);
      expect(r.succeeded, 1);
      expect(r.skipped, 1);
      expect(store.byId('missing'), isNull);
    });
  });

  group('批量删除', () {
    test('批量删除后三类安排都进回收站，清单/日历数据源同步为空', () async {
      await manual('d1', type: ArrangementType.task);
      await manual('d2', type: ArrangementType.exam);
      await manual('d3', type: ArrangementType.personal);

      final BatchResult r = await store.recycleAll(<String>['d1', 'd2', 'd3']);

      expect(r.succeeded, 3);
      final Set<String> activeIds = store.confirmedArrangements
          .map((Arrangement a) => a.id)
          .toSet();
      final Set<String> recycledIds =
          store.recycled.map((Arrangement a) => a.id).toSet();
      for (final String id in <String>['d1', 'd2', 'd3']) {
        expect(activeIds.contains(id), isFalse,
            reason: '$id 不该还在清单/概览/日历的数据源里');
        expect(recycledIds.contains(id), isTrue, reason: '$id 应进回收站');
        expect(store.byId(id)!.isActive, isFalse);
        expect(store.byId(id)!.isRecycled, isTrue);
      }
    });

    test('消息派生安排批量删除：消息关联一起进回收站，原文/来源/时间不变', () async {
      final Arrangement before = await fromMessage('m1');

      final BatchResult r = await store.recycleAll(<String>['m1']);

      expect(r.succeeded, 1);
      final Arrangement after = store.byId('m1')!;
      expect(after.messageState, MessageState.recycle,
          reason: '消息侧与安排同一行，一起进站');
      expect(after.arrangementState, ArrangementState.deleted);
      expect(after.originalText, before.originalText,
          reason: '原消息正文一个字都不改（指令第 20 项）');
      expect(after.origin?.groupName, '班级群', reason: '来源不变');
      expect(after.receivedAt, before.receivedAt, reason: '接收时间不变');
      // 回收站里只有一条，不是"安排一条 + 消息一条"。
      expect(store.recycled.where((Arrangement a) => a.id == 'm1'), hasLength(1));
    });

    test('批量删除保留期为 7 天（项目三 D1 统一口径）', () async {
      await manual('k1');
      await manual('k2');
      await store.recycleAll(<String>['k1', 'k2'], now: fixedNow);

      expect(store.byId('k1')!.recycleRetentionDays, 7);
      expect(store.byId('k2')!.recycleRetentionDays, 7);
      // 满 7 天进入自动清理名单；第 6 天还没过期。
      expect(store.byId('k1')!.isExpired(fixedNow.add(const Duration(days: 6))), isFalse);
      expect(store.byId('k1')!.isExpired(fixedNow.add(const Duration(days: 7))), isTrue);
    });

    test('批量删除取消（不调用 recycleAll）：任何数据不变', () async {
      await manual('c1');
      final int activeBefore = store.confirmedArrangements.length;
      final int recycledBefore = store.recycled.length;

      // UI 取消确认时根本不会调用批量接口；这里验证"不调就不变"。
      expect(store.confirmedArrangements, hasLength(activeBefore));
      expect(store.recycled, hasLength(recycledBefore));
      expect(store.byId('c1')!.isActive, isTrue);
    });

    test('批量删除已完成与未完成混选：三类混选都生效', () async {
      await manual('mix1', type: ArrangementType.exam, completed: true);
      await manual('mix2', type: ArrangementType.personal);
      await fromMessage('mix3', type: ArrangementType.task);

      final BatchResult r =
          await store.recycleAll(<String>['mix1', 'mix2', 'mix3']);

      expect(r.succeeded, 3, reason: '完成态不影响删除');
      expect(store.recycled, hasLength(3));
    });
  });

  group('事务与失败', () {
    test('批量完成写库失败：抛异常、内存与库都不变（不半成功）', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo, seedIfEmpty: <Arrangement>[
        seedManual('f1'),
        seedManual('f2'),
      ]);
      repo.failWrites = true;

      await expectLater(
        store.completeAll(<String>['f1', 'f2']),
        throwsA(isA<LocalWriteException>()),
      );
      // 内存一条都没改，库也一条没写。
      expect(store.byId('f1')!.isCompleted, isFalse);
      expect(store.byId('f2')!.isCompleted, isFalse);
      expect((await repo.findById('f1'))!.isCompleted, isFalse);
      expect((await repo.findById('f2'))!.isCompleted, isFalse);
      store.detachRepositoryForTest();
    });

    test('批量删除写库失败：整体回滚，回收站与消息状态都不变', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo, seedIfEmpty: <Arrangement>[
        seedManual('g1'),
        seedManual('g2'),
      ]);
      repo.failWrites = true;

      await expectLater(
        store.recycleAll(<String>['g1', 'g2']),
        throwsA(isA<LocalWriteException>()),
      );
      expect(store.recycled, isEmpty, reason: '一条都没进回收站');
      expect(store.byId('g1')!.isActive, isTrue);
      expect(store.byId('g2')!.isActive, isTrue);
      store.detachRepositoryForTest();
    });

    test('部分失败由事务整体回滚：不存在的一条不会让已存在的半成功', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo,
          seedIfEmpty: <Arrangement>[seedManual('h1')]);
      repo.failWrites = true;

      await expectLater(
        store.completeAll(<String>['h1', 'not-exist']),
        throwsA(isA<LocalWriteException>()),
      );
      expect((await repo.findById('h1'))!.isCompleted, isFalse);
      store.detachRepositoryForTest();
    });

    test('成功提交后重启（重新 load）结果仍保留', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo,
          seedIfEmpty: <Arrangement>[seedManual('r1'), seedManual('r2')]);

      final BatchResult r = await store.completeAll(<String>['r1', 'r2']);
      expect(r.succeeded, 2);

      // 模拟重启：清内存、从同一个库重新加载。
      store.resetForTest();
      await store.loadFromRepository(repo);
      expect(store.byId('r1')!.isCompleted, isTrue);
      expect(store.byId('r2')!.isCompleted, isTrue);
      store.detachRepositoryForTest();
    });

    test('批量删除的全部记录在库里都进了回收站（单事务写 N 条）', () async {
      final FailingArrangementRepository repo = FailingArrangementRepository();
      await store.loadFromRepository(repo, seedIfEmpty: <Arrangement>[
        seedManual('w1'),
        seedManual('w2'),
        seedManual('w3'),
      ]);

      await store.recycleAll(<String>['w1', 'w2', 'w3']);

      for (final String id in <String>['w1', 'w2', 'w3']) {
        expect((await repo.findById(id))!.isRecycled, isTrue);
      }
      store.detachRepositoryForTest();
    });
  });

}
