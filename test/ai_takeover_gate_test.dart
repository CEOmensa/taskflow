import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// V2.7 B7 第九节 + 第十二节「数据门禁」七条。
///
/// AI 接管**复用** B1 / B3 的状态门禁，没有另开一条写入路径：
/// 唯一的写入口是 [ArrangementStore.convert]，它的判断顺序就是下面这些表。
/// 所以这组测试既是「AI 的边界」，也是那个门禁的回归。
/// 中央数据源。放在顶层而不是 main 里的局部 getter——Dart 不允许在函数体
/// 内部声明 getter。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 21, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  group('数据门禁', () {
    test('已有 active 安排：不覆盖标题 / 类型 / 时间 / 耗时', () async {
      final Arrangement first = (await store.convert(
        'msg-002',
        type: ArrangementType.task,
        title: '用户确认过的标题',
        dueAt: DateTime(2026, 11, 22, 20),
        durationMinutes: 45,
      ))!;

      final Arrangement? second = await store.convert(
        'msg-002',
        type: ArrangementType.exam,
        title: 'AI 想改写成的标题',
        dueAt: DateTime(2026, 11, 25, 8),
        durationMinutes: 120,
      );

      expect(second?.id, first.id);
      final Arrangement now = store.byMessageId('msg-002')!;
      expect(now.arrangementTitle, '用户确认过的标题');
      expect(now.arrangementType, ArrangementType.task);
      expect(now.dueAt, DateTime(2026, 11, 22, 20));
      expect(now.durationMinutes, 45);
      // 只有一条记录，没有第二条
      expect(
        store.all.where((Arrangement a) => a.messageId == 'msg-002').length,
        1,
      );
    });

    test('processed + deleted 不能直接转换', () async {
      // 种子里 msg-003「已转化但任务不存在」正是这一档。
      final Arrangement before = store.byMessageId('msg-003')!;
      expect(before.messageState, MessageState.processed);
      expect(before.arrangementState, ArrangementState.deleted);

      final Arrangement? created = await store.convert(
        'msg-003',
        type: ArrangementType.task,
        title: '复活它',
      );

      expect(created, isNull);
      expect(store.byMessageId('msg-003')!.arrangementState,
          ArrangementState.deleted);
      expect(store.byMessageId('msg-003')!.arrangementTitle, isNull);
    });

    test('recycle + active 不能直接转换', () async {
      await store.convert(
        'msg-002',
        type: ArrangementType.task,
        title: '高数作业',
      );
      await store.moveToRecycle('msg-002');

      final Arrangement? created = await store.convert(
        'msg-002',
        type: ArrangementType.task,
        title: '再转一次',
      );

      expect(created, isNull);
      final Arrangement now = store.byMessageId('msg-002')!;
      // 回收站只归档消息，安排仍然 active（B2 / B5 口径）
      expect(now.messageState, MessageState.recycle);
      expect(now.arrangementState, ArrangementState.active);
      expect(now.arrangementTitle, '高数作业');
    });

    test('recycle + deleted 不能直接转换', () async {
      await store.moveToRecycle('msg-003');
      final Arrangement before = store.byMessageId('msg-003')!;
      expect(before.messageState, MessageState.recycle);
      expect(before.arrangementState, ArrangementState.deleted);

      expect(
        await store.convert(
          'msg-003',
          type: ArrangementType.task,
          title: '复活它',
        ),
        isNull,
      );
    });

    test('processed + none 不能直接转换', () async {
      expect(await store.markProcessed('msg-002'), isTrue);
      final Arrangement before = store.byMessageId('msg-002')!;
      expect(before.messageState, MessageState.processed);
      expect(before.arrangementState, ArrangementState.none);

      expect(
        await store.convert(
          'msg-002',
          type: ArrangementType.task,
          title: '迟到的转化',
        ),
        isNull,
      );
      expect(store.byMessageId('msg-002')!.arrangementState,
          ArrangementState.none);
    });

    test('手动安排不会进入消息域，也不会被 AI 拿去当消息', () async {
      final Arrangement manual = await store.createArrangement(
        type: ArrangementType.task,
        title: '我自己加的复习计划',
        dueAt: DateTime(2026, 11, 23, 19),
      );

      expect(manual.messageId, isNull);
      expect(store.messages.any((Arrangement a) => a.id == manual.id), isFalse);
      expect(
        store.pendingMessages.any((Arrangement a) => a.id == manual.id),
        isFalse,
      );
      expect(DemoInboxStore.instance.items.any((dynamic m) => m.id == manual.id),
          isFalse);

      // AI 开启后也不会给它生成草稿：草稿只挂在待处理消息上。
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);
      expect(AiTakeoverStore.instance.draftOf(manual.id), isNull);
    });

    test('回收站里的消息不会被 AI 自动处理', () async {
      await store.moveToRecycle('msg-002');
      final Arrangement? before = store.byMessageId('msg-002');
      expect(before!.messageState, MessageState.recycle);

      final ({int drafted, int converted}) result =
          await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      // msg-002 本来是高置信度的「作业」，但它在回收站：一个字都不能动。
      expect(result.converted, 5, reason: '本该转 6 条，回收站那条要跳过');
      final Arrangement after = store.byMessageId('msg-002')!;
      expect(after.messageState, MessageState.recycle);
      expect(after.arrangementState, ArrangementState.none);
      expect(after.arrangementTitle, isNull);
      expect(AiTakeoverStore.instance.draftOf('msg-002'), isNull);
      // 也不能被顺手从回收站捞回来
      expect(store.recycledCount, 1);
    });
  });
}
