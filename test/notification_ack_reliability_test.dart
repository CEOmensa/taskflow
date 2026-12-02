import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// V2.18 补修：**逐条确认**的语义。
///
/// ## 这份测试在守什么
///
/// 旧实现只让原生回一个「删掉了几条」。一个数字回答不了「现在到底清干净没有」：
///
/// - 回 2 可能是「两条都删了」，也可能是「一条删了、另一条本来就不在」；
/// - 回 5（比请求数还大）说明回执本身不可信，旧代码会把它当成「全清干净」；
/// - 回 -1 会让 `请求数 - 返回值` 变成比请求数还大的「待处理」，纯属瞎报。
///
/// 所以这些用例全部断言**报告与真实剩余状态一致**，而不是只断言"没抛异常"。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  late FakeNotificationListenerGateway gateway;
  late InMemoryNotificationReceiptRepository receipts;
  late FailingArrangementRepository repository;

  Future<NotificationIngest> boot() async {
    await store.loadFromRepository(
      repository,
      seedIfEmpty: const <Arrangement>[],
    );
    return NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
      clock: () => fixedNow,
    );
  }

  setUp(() {
    gateway = FakeNotificationListenerGateway();
    receipts = InMemoryNotificationReceiptRepository();
    repository = FailingArrangementRepository(receiptTarget: receipts);
    store.resetForTest();
    NotificationIngest.detachForTest();
  });

  tearDown(() {
    store.resetForTest();
    store.detachRepositoryForTest();
    NotificationIngest.detachForTest();
  });

  group('逐项结果对账（NotificationAckResult.reconcile）', () {
    test('删除 + 缺失都算处理完', () {
      final AckReconciliation r = const NotificationAckResult(
        deleted: <String>['a'],
        missing: <String>['b'],
      ).reconcile(<String>['a', 'b']);

      expect(r.unconfirmed, 0);
      expect(r.consistent, isTrue);
      expect(r.confirmed, <String>{'a', 'b'});
    });

    test('回了没请求过的 ID：整体不可信', () {
      final AckReconciliation r = const NotificationAckResult(
        deleted: <String>['a', 'x'],
      ).reconcile(<String>['a', 'b']);

      expect(r.consistent, isFalse);
      expect(r.unconfirmed, 1, reason: 'b 没有任何交代，只能算未确认');
    });

    test('同一个 ID 既算删除又算缺失：自相矛盾', () {
      final AckReconciliation r = const NotificationAckResult(
        deleted: <String>['a'],
        missing: <String>['a'],
      ).reconcile(<String>['a']);

      expect(r.consistent, isFalse);
    });

    test('只有数量时：超出 [0, 请求数] 一律不可信', () {
      expect(
        const NotificationAckResult(unverifiedCount: 5)
            .reconcile(<String>['a', 'b'])
            .consistent,
        isFalse,
      );
      expect(
        const NotificationAckResult(unverifiedCount: -1)
            .reconcile(<String>['a', 'b'])
            .unconfirmed,
        2,
      );
      final AckReconciliation ok = const NotificationAckResult(
        unverifiedCount: 1,
      ).reconcile(<String>['a', 'b']);
      expect(ok.consistent, isTrue);
      expect(ok.unconfirmed, 1, reason: '只删掉一条，另一条还在暂存里');
    });
  });

  group('确认部分失败', () {
    test('只删掉一部分：如实说还有几条，重试不再重复入库', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-a', text: '第一条'),
        capturedNotification(key: 'k-b', text: '第二条'),
      ];
      gateway.ackDeleteLimit = 1;

      final NotificationIngestReport first = await ingest.pull();

      expect(first.added, 2);
      expect(first.retryPending, 1, reason: '一条没删掉，不能假装清干净');
      expect(first.ackError, isNull, reason: '逐个删、只是有一个没删成，不算整体失败');
      expect(store.messages.length, 2);
      expect(gateway.queue, hasLength(1), reason: '确实只剩一条在暂存里');

      gateway.ackDeleteLimit = 0;
      final NotificationIngestReport second = await ingest.pull();

      expect(second.duplicated, 1);
      expect(second.retryPending, 0);
      expect(store.messages.length, 2, reason: '重放不能多出一条');
      expect(gateway.queue, isEmpty);
    });

    test('原生只回数量且大于请求数：报未确认，不算清干净', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-c', text: '内容'),
      ];
      gateway.ackReturnOverride = 9;

      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.retryPending, 1, reason: '不可信的回执只能保守处理');
      expect(report.ackError, isNotNull);
      // 口径：只能报「确认状态未知」。原生是删完之后才回结果的，结果不可信
      // 不代表它没动手——所以既不能说"都删了"，也不能说"都还在"。
      expect(report.summary, contains('确认状态未知'));
      expect(report.summary, isNot(contains('都还在')));
      expect(store.messages.length, 1, reason: '消息已经落库，不能因为确认失败就回退');
    });

    test('原生回负数：不能算出比请求数还大的待处理', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-d', text: '内容'),
      ];
      gateway.ackReturnOverride = -1;

      final NotificationIngestReport report = await ingest.pull();

      expect(report.retryPending, 1);
      expect(report.retryPending, lessThanOrEqualTo(1));
      expect(report.ackError, isNotNull);
    });

    test('原生只回数量且在合法范围：按差额算待处理', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-e', text: '内容'),
      ];
      gateway.ackReturnOverride = 1;

      final NotificationIngestReport report = await ingest.pull();

      expect(report.retryPending, 0);
      expect(report.ackError, isNull);
      expect(gateway.queue, isEmpty);
    });

    test('确认通道整体异常：条目留在暂存，报告写明', () async {
      final NotificationIngest ingest = await boot();
      gateway.ackError = StateError('文件被占用');
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-f', text: '内容'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.retryPending, 1);
      expect(report.ackError, '通道异常');
      // V2.18.9：这里原来写"已保存的消息不会重复"。确认失败时原生可能已经删了、
      // 也可能没删，Dart 这一侧看不到——所以只陈述"下次会重新核对"。
      expect(report.summary, contains('下次会重新核对'));
      expect(
        report.summary,
        isNot(contains('不会重复')),
        reason: '确认状态未知时，这句保证给不出来',
      );
      expect(store.messages.length, 1);
      expect(gateway.queue, hasLength(1));

      // 通道恢复后再收一轮：同一条会被回执认成重复，不会多出一条。
      gateway.ackError = null;
      final NotificationIngestReport retried = await ingest.pull();

      expect(retried.duplicated, 1);
      expect(store.messages.length, 1, reason: '重放不能多出一条消息');
      expect(gateway.queue, isEmpty, reason: '这一轮才真正确认删除');
    });
  });

  group('坏条目与读取故障', () {
    test('结构不合格的条目：报成无法解析，并确认删除，不静默滞留', () async {
      final NotificationIngest ingest = await boot();
      gateway.invalidEntryIds.addAll(<String>['bad-1']);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-g', text: '正常的一条'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.unparsable, 1);
      expect(report.added, 1);
      expect(
        gateway.ackedIds,
        contains('bad-1'),
        reason: '再读一遍也是同一个结果，必须确认掉，否则永远占着暂存',
      );
      expect(store.messages.length, 1);
    });

    test('非法 entryId 被原生拒绝：不算清干净', () async {
      final NotificationIngest ingest = await boot();
      gateway.invalidEntryIds.addAll(<String>['../etc/passwd']);
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-h', text: '正常的一条'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.retryPending, 1, reason: '被拒的条目没有任何交代');
      expect(report.unparsable, 1);
    });

    test('原生读队列失败：整体报错，不是「没有新通知」', () async {
      final NotificationIngest ingest = await boot();
      gateway.drainErrorCode = 'drain_failed';
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-i', text: '还在暂存里的一条'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.ok, isFalse);
      expect(report.error, contains('读取通知队列失败'));
      expect(report.summary, isNot(contains('没有新的系统通知')));
      expect(store.messages, isEmpty);
      expect(gateway.ackedIds, isEmpty);
      expect(gateway.queue, hasLength(1), reason: '读失败不能动暂存');
    });

    test('读不出又没能隔离的条目：如实报「仍在暂存里」', () async {
      final NotificationIngest ingest = await boot();
      gateway.quarantineFailed = 2;

      final NotificationIngestReport report = await ingest.pull();

      expect(report.stuck, 2);
      expect(report.summary, contains('仍留在暂存里'));
    });
  });
}
