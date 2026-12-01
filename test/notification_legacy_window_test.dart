import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// V2.18.3：**旧消息认回必须卡时间窗**。
///
/// ## 要挡住的事
///
/// 升级后「认回旧消息」原来有一条只看 key 的判据：来源相同 + 正文相同 +
/// `notification_key` 相同，就认为这条通知以前存过。但 key 是应用自己定的，
/// **会被复用**：微信同一个会话的通知 key 常年不变。于是"隔了三小时又发一条
/// 一模一样的话"会被当成旧消息直接吞掉——用户看不到，也不知道有这条。
///
/// 交付说明里写的是「双侧 10 分钟」，代码里却只对"没有 key"那一档生效。
/// 这份测试把这个缺口钉住：
///
/// 1. 窗口内（同 key、同正文、回执丢了）→ 认回，不重复入库；
/// 2. 窗口外 → **不当成旧消息**，另存一条，用户看得到；
/// 3. 系统时间被往前调过（旧记录比这次还晚）→ 也不算窗口内；
/// 4. 旧版没有 key 的记录（V2.17）仍按"时间精确相等 + 群名 + 发送人"认回。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  const String wechat = 'com.tencent.mm';
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  late FakeNotificationListenerGateway gateway;
  late InMemoryNotificationReceiptRepository receipts;
  late GatedArrangementRepository repository;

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
    repository = GatedArrangementRepository(receiptTarget: receipts);
    store.resetForTest();
    NotificationIngest.detachForTest();
  });

  tearDown(() {
    store.resetForTest();
    store.detachRepositoryForTest();
    NotificationIngest.detachForTest();
  });

  /// 造一条旧消息：默认带 key、带包名、带群名，正文「收到」。
  ///
  /// 回执**故意不写**：这一档要测的正是「消息在库里、回执却丢了」。
  Future<InboxMessage> insertOld({
    String id = 'notif-old-1',
    String body = '收到',
    String key = 'k-session',
    String originPackage = wechat,
    String? sender = '李四',
    DateTime? receivedAt,
  }) async {
    final InboxMessage message = InboxMessage(
      id: id,
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '测试群',
        sender: sender,
      ),
      summary: '旧消息',
      detail: body,
      receivedAt: receivedAt ?? DateTime(2026, 11, 29, 11, 0),
      status: MessageStatus.review,
      notificationKey: key,
      originPackage: originPackage,
    );
    await store.insertMessage(0, message);
    return message;
  }

  Future<NotificationIngestReport> pullOnce({
    required DateTime postedAt,
    String? key = 'k-session',
    String packageName = wechat,
    String text = '收到',
  }) async {
    gateway.queue = <CapturedNotification>[
      capturedNotification(
        packageName: packageName,
        key: key,
        text: text,
        conversationTitle: '测试群',
        postedAt: postedAt,
      ),
    ];
    return NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
      clock: () => fixedNow,
    ).pull();
  }

  group('同 key 认回：必须落在双侧 10 分钟窗口内', () {
    test('窗口内（3 分钟）：认回，不重复入库', () async {
      await boot();
      await insertOld(receivedAt: DateTime(2026, 11, 29, 11, 0));

      final NotificationIngestReport report =
          await pullOnce(postedAt: DateTime(2026, 11, 29, 11, 3));

      expect(report.duplicated, 1, reason: '同一通知被重读，不该多一条');
      expect(report.added, 0);
      expect(store.messages, hasLength(1));
    });

    test('正好 10 分钟：仍算窗口内（边界含等号）', () async {
      await boot();
      await insertOld(receivedAt: DateTime(2026, 11, 29, 11, 0));

      final NotificationIngestReport report =
          await pullOnce(postedAt: DateTime(2026, 11, 29, 11, 10));

      expect(report.duplicated, 1);
      expect(store.messages, hasLength(1));
    });

    test('窗口外（30 分钟）：当成新消息，不能被旧记录吞掉', () async {
      await boot();
      await insertOld(receivedAt: DateTime(2026, 11, 29, 11, 0));

      final NotificationIngestReport report =
          await pullOnce(postedAt: DateTime(2026, 11, 29, 11, 30));

      expect(report.added, 1, reason: 'key 被应用复用，隔半小时的「收到」是新事件');
      expect(report.duplicated, 0);
      expect(store.messages, hasLength(2));
      expect(
        store.messages.map((Arrangement m) => m.originalText),
        everyElement('收到'),
        reason: '两条内容相同，但必须是两条',
      );
    });

    test('系统时间倒退（旧记录比这次晚 30 分钟）：也不算窗口内', () async {
      await boot();
      await insertOld(receivedAt: DateTime(2026, 11, 29, 11, 30));

      final NotificationIngestReport report =
          await pullOnce(postedAt: DateTime(2026, 11, 29, 11, 0));

      expect(
        report.added,
        1,
        reason: '只判一侧时这种记录会永远匹配上，把新通知吞掉',
      );
      expect(store.messages, hasLength(2));
    });

    test('窗口内但正文变了：不认回（内容不同就是另一件事）', () async {
      await boot();
      await insertOld(body: '收到', receivedAt: DateTime(2026, 11, 29, 11, 0));

      final NotificationIngestReport report = await pullOnce(
        postedAt: DateTime(2026, 11, 29, 11, 2),
        text: '明天见',
      );

      expect(report.added + report.superseded + report.extended, greaterThan(0));
      expect(store.messages, hasLength(2));
    });
  });

  group('旧版没有 key 的记录：仍按时间精确相等认回', () {
    test('V2.17 记录（notificationKey 为空）+ 同一正文同一时间：认回', () async {
      await boot();
      await insertOld(
        key: '',
        sender: null,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      final NotificationIngestReport report = await pullOnce(
        postedAt: DateTime(2026, 11, 29, 11, 0),
        key: null,
      );

      expect(report.duplicated, 1);
      expect(store.messages, hasLength(1));
    });

    test('V2.17 记录 + 时间差 30 分钟：不认回', () async {
      await boot();
      await insertOld(
        key: '',
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      final NotificationIngestReport report = await pullOnce(
        postedAt: DateTime(2026, 11, 29, 11, 30),
        key: null,
      );

      expect(report.added, 1);
      expect(store.messages, hasLength(2));
    });
  });
}
