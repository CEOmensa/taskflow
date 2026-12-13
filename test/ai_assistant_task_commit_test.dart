import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/data/task_commit_service.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repo.dart';

/// 任务写入的**幂等与失败**测试。
///
/// 这一组守的是用户能直接感知的三件事：
/// 1. 助手说"已添加"时，库里真的有一条；
/// 2. 说"已添加"之前如果写失败，界面不能给成功反馈；
/// 3. 同一次请求被执行两遍（连点、界面重试）不能变成两条任务，
///    但用户真心要的两件相似任务不能被误合并。
void main() {
  final ArrangementStore store = ArrangementStore.instance;
  late FakeArrangementRepo repo;

  setUp(() async {
    store.detachRepositoryForTest();
    repo = FakeArrangementRepo();
    await store.loadFromRepository(repo);
  });

  tearDown(() {
    store.detachRepositoryForTest();
  });

  TaskCommitService boot() => TaskCommitService.usingStore(store);

  group('一、成功路径', () {
    test('写入成功后库里真的有一条，且文案算"已落库"', () async {
      final TaskCommitService service = boot();
      final TaskCommitOutcome outcome = await service.commit(
        requestId: 'r1',
        title: '交表',
        dueAt: DateTime(2026, 12, 4, 15),
      );

      expect(outcome.status, TaskCommitStatus.created);
      expect(outcome.persisted, isTrue);
      expect(store.all.length, 1);
      expect(store.all.single.arrangementTitle, '交表');
      expect(repo.rows.length, 1);
    });

    test('考试保存为考试，备考仍是普通任务', () async {
      final service = boot();
      await service.commit(requestId: 'exam', title: '数学考试', type: ArrangementType.exam, dueAt: DateTime(2026, 12, 4, 15));
      await service.commit(requestId: 'study', title: '复习数学考试');
      expect(store.all.firstWhere((a) => a.arrangementTitle == '数学考试').arrangementType,
          ArrangementType.exam);
      expect(store.all.firstWhere((a) => a.arrangementTitle == '复习数学考试').arrangementType,
          ArrangementType.task);
    });

    test('保存模型指定的不同类型，不根据标题覆盖', () async {
      final service = boot();
      final samples = <(String, ArrangementType)>[
        ('参加英语考试', ArrangementType.exam),
        ('毕业论文答辩', ArrangementType.exam),
        ('开组会', ArrangementType.personal),
        ('去体检', ArrangementType.personal),
        ('参加朋友婚礼', ArrangementType.personal),
        ('取快递', ArrangementType.task),
        ('报名英语考试', ArrangementType.task),
        ('预约体检', ArrangementType.task),
      ];
      for (var i = 0; i < samples.length; i++) {
        await service.commit(requestId: '$i', title: samples[i].$1, type: samples[i].$2);
        expect(store.all.firstWhere((a) => a.arrangementTitle == samples[i].$1).arrangementType,
            samples[i].$2, reason: samples[i].$1);
      }
    });

    test('没有时间的任务也能落库，不会被补成 00:00 的"精确时间"', () async {
      final TaskCommitService service = boot();
      await service.commit(requestId: 'r1', title: '交表');

      final Arrangement saved = store.all.single;
      expect(saved.dueAt, isNull);
      expect(saved.dueHasTime, isTrue);
    });
  });

  group('二、重复与并发', () {
    test('同一请求执行两次 → 只建一条，第二次报 duplicate', () async {
      final TaskCommitService service = boot();
      await service.commit(requestId: 'r1', title: '交表');
      final TaskCommitOutcome again =
          await service.commit(requestId: 'r1', title: '交表');

      expect(again.status, TaskCommitStatus.duplicate);
      expect(again.reason, 'already_committed');
      expect(store.all.length, 1);
      expect(repo.rows.length, 1);
    });

    test('两个不同请求、同样的文字 → 建两条（用户真的要两件）', () async {
      final TaskCommitService service = boot();
      final TaskCommitOutcome a =
          await service.commit(requestId: 'r1', title: '交作业');
      final TaskCommitOutcome b =
          await service.commit(requestId: 'r2', title: '交作业');

      expect(a.status, TaskCommitStatus.created);
      expect(b.status, TaskCommitStatus.created);
      expect(store.all.length, 2);
    });

    test('同一请求并发 → 第二次拿 busy，不会写第二条', () async {
      final TaskCommitService service = boot();
      final Future<TaskCommitOutcome> first =
          service.commit(requestId: 'r1', title: '交表');
      final Future<TaskCommitOutcome> second =
          service.commit(requestId: 'r1', title: '交表');
      final List<TaskCommitOutcome> results =
          await Future.wait(<Future<TaskCommitOutcome>>[first, second]);

      expect(
        results.map((TaskCommitOutcome r) => r.status).toList(),
        <TaskCommitStatus>[TaskCommitStatus.created, TaskCommitStatus.busy],
      );
      expect(store.all.length, 1);
    });

    test('用户删掉之后重试同一请求 → 不复活，也不给一个点不开的卡片', () async {
      final TaskCommitService service = boot();
      final TaskCommitOutcome created =
          await service.commit(requestId: 'r1', title: '交表');
      await store.removeArrangement(created.arrangement!.id);
      expect(store.all.length, 0);

      final TaskCommitOutcome again =
          await service.commit(requestId: 'r1', title: '交表');
      expect(again.status, TaskCommitStatus.duplicate);
      expect(again.reason, 'committed_but_removed');
      expect(again.arrangement, isNull);
      expect(store.all.length, 0, reason: '不得把用户删掉的任务重新建出来');
    });

    test('开新对话后清空登记，同一 requestId 才可能再次写入', () async {
      final TaskCommitService service = boot();
      await service.commit(requestId: 'r1', title: '交表');
      service.reset();
      final TaskCommitOutcome again =
          await service.commit(requestId: 'r1', title: '交表');

      expect(again.status, TaskCommitStatus.created);
      expect(store.all.length, 2);
    });
  });

  group('三、保存失败', () {
    test('库写失败 → failed，清单一条都不多，可以重试且只建一条', () async {
      final TaskCommitService service = boot();
      repo.failWrites = true;

      final TaskCommitOutcome failed =
          await service.commit(requestId: 'r1', title: '交表');
      expect(failed.status, TaskCommitStatus.failed);
      expect(failed.persisted, isFalse);
      expect(failed.reason, 'write_failed');
      expect(store.all, isEmpty);
      expect(repo.rows, isEmpty);

      // 失败没有登记过 requestId，所以重试是允许的。
      repo.failWrites = false;
      final TaskCommitOutcome retried =
          await service.commit(requestId: 'r1', title: '交表');
      expect(retried.status, TaskCommitStatus.created);
      expect(store.all.length, 1);
    });

    test('创建接口抛意外异常时也不说成功', () async {
      final TaskCommitService service = TaskCommitService(
        createTask: (String title, DateTime? dueAt, bool dueHasTime) async {
          throw StateError('模拟：通道断开');
        },
      );
      final TaskCommitOutcome outcome =
          await service.commit(requestId: 'r1', title: '交表');

      expect(outcome.status, TaskCommitStatus.failed);
      expect(outcome.persisted, isFalse);
      expect(outcome.reason, 'unexpected');
    });
  });
}
