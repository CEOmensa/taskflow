import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// V2.18.2：**来源隔离**。
///
/// ## 要挡住的事
///
/// 「升级后认回旧消息」原来只比正文、时间、通知 key、群名/发送人。但两个
/// 应用完全可以弹出正文相同、时间相近的通知——微信和 QQ 里同一句「收到」
/// 就是最普通的例子。只凭这些就把新通知认成旧消息，等于把另一个应用的消息
/// 吞进这条记录里：用户看到的是「QQ 那条不见了」，比多一条重复难发现得多。
///
/// 所以包名（系统实际给的身份）必须先过一遍。这份文件把三件事固定下来：
///
/// 1. 来源不同 → 一定不合并，哪怕正文、时间、key 全都一样；
/// 2. 来源相同 → 才轮到 key / 时间 / 正文这些判据；
/// 3. 旧数据没有包名时 → 只能退到枚举比一层，**比不出来就不合并**。
///
/// 第 3 条会产生「同一句话出现两次」的可见重复。这是有意的取舍：宁可多
/// 一条用户能删掉的重复，也不要少一条用户永远不知道存在的消息。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);
  const String wechat = 'com.tencent.mm';
  const String qq = 'com.tencent.mobileqq';
  const String unknownApp = 'com.example.notinchatalog';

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

  /// 造一条旧消息。默认**不带包名**，模拟 V2.18.2 之前落库的数据。
  Future<InboxMessage> insertOld({
    String id = 'notif-old-1',
    String body = '收到',
    String key = '',
    String originPackage = '',
    MessageSource? app = MessageSource.wechat,
    String? groupName = '测试群',
    DateTime? receivedAt,
  }) async {
    final InboxMessage message = InboxMessage(
      id: id,
      origin: MessageOrigin(
        app: app,
        type: MessageSourceType.group,
        groupName: groupName,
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

  group('不同来源：正文与时间再像也不合并', () {
    test('微信与 QQ 同一分钟弹出同一句话，都收成两条', () async {
      final NotificationIngest ingest = await boot();
      final DateTime posted = DateTime(2026, 11, 29, 11, 0);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: posted,
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: qq,
          key: null,
          text: '收到',
          postedAt: posted,
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 1, reason: 'QQ 那条是新消息，不是微信那条的重复');
      expect(second.duplicated, 0);
      expect(store.messages, hasLength(2));
      expect(
        store.messages.map((Arrangement m) => m.originPackage).toSet(),
        <String>{wechat, qq},
      );
    });

    test('两个来源复用了同一个通知 key：仍然各存一条', () async {
      final NotificationIngest ingest = await boot();
      final DateTime posted = DateTime(2026, 11, 29, 11, 0);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: 'k-shared',
          text: '收到',
          postedAt: posted,
        ),
      ];
      expect((await ingest.pull()).added, 1);

      // 同一个 key 字符串、同一段正文，但来自 QQ。
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: qq,
          key: 'k-shared',
          text: '收到',
          postedAt: posted,
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 1, reason: '包名不同 → 通知身份不同');
      expect(store.messages, hasLength(2));
    });

    test('新通知与旧微信消息正文相同：不会并进那条旧消息', () async {
      final NotificationIngest ingest = await boot();
      // 旧数据带包名（v8 之后落的）。
      await insertOld(
        body: '收到',
        originPackage: wechat,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: qq,
          key: null,
          text: '收到',
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.duplicated, 0);
      expect(store.messages, hasLength(2), reason: '旧微信那条不能被 QQ 的内容改掉');
      expect(
        store.messages
            .where((Arrangement m) => m.originPackage == wechat)
            .single
            .originalText,
        '收到',
      );
    });
  });

  group('同来源：才轮到时间与 key 这些判据', () {
    test('同来源、同内容、10 分钟内（无 key）：算重复', () async {
      final NotificationIngest ingest = await boot();
      final DateTime posted = DateTime(2026, 11, 29, 11, 0);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: posted,
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: posted.add(const Duration(minutes: 3)),
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.duplicated, 1);
      expect(second.added, 0);
      expect(store.messages, hasLength(1));
    });

    test('同来源、同内容、隔天又说一遍（无 key）：收成两条', () async {
      final NotificationIngest ingest = await boot();
      final DateTime posted = DateTime(2026, 11, 28, 11, 0);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: posted,
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: posted.add(const Duration(days: 1)),
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 1, reason: '时间窗只覆盖 10 分钟，隔天是另一件事');
      expect(store.messages, hasLength(2));
    });
  });

  group('旧数据没有包名：保守处理，宁可重复也不合并', () {
    test('旧消息无包名、来源枚举是微信，新通知也来自微信：认回，不重复', () async {
      final NotificationIngest ingest = await boot();
      await insertOld(
        body: '收到',
        originPackage: '',
        app: MessageSource.wechat,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          conversationTitle: '测试群',
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.duplicated, 1, reason: '枚举能证明是微信，允许认回');
      expect(store.messages, hasLength(1));
    });

    test('旧消息无包名、来源枚举是微信，新通知来自 QQ：不认回', () async {
      final NotificationIngest ingest = await boot();
      await insertOld(
        body: '收到',
        originPackage: '',
        app: MessageSource.wechat,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: qq,
          key: null,
          text: '收到',
          // 群名也故意给成一样：除了包名，其它判据全都对得上。
          conversationTitle: '测试群',
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1, reason: '只有来源不同，也必须各存一条');
      expect(store.messages, hasLength(2));
      expect(
        store.messages.firstWhere((Arrangement m) => m.id == 'notif-old-1').originalText,
        '收到',
        reason: '旧记录少一个字段，但也不能被另一个应用的内容顶掉',
      );
    });

    test('旧数据与新通知都归到「其他应用」：比不出来就不合并，出现一条可见重复', () async {
      final NotificationIngest ingest = await boot();
      await insertOld(
        id: 'notif-old-other',
        body: '收到',
        originPackage: '',
        app: MessageSource.other,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: unknownApp,
          key: null,
          text: '收到',
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      // 这是**已知限制**：枚举装不下具体应用，两边都是 other 无法证明同一款。
      // 取舍是「多一条用户能删的重复」，不是「把两款应用的消息并成一条」。
      expect(report.added, 1);
      expect(store.messages, hasLength(2));
    });

    test('旧消息连来源枚举都没有：不认回', () async {
      final NotificationIngest ingest = await boot();
      await insertOld(
        body: '收到',
        originPackage: '',
        app: null,
        receivedAt: DateTime(2026, 11, 29, 11, 0),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          packageName: wechat,
          key: null,
          text: '收到',
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(store.messages, hasLength(2));
    });
  });

  group('包名要真的落库', () {
    test('新收的消息带上来源包名，升级后再收同一条能认出来', () async {
      final NotificationIngest ingest = await boot();

      gateway.queue = <CapturedNotification>[
        capturedNotification(packageName: wechat, key: 'k-1', text: '收到'),
      ];
      expect((await ingest.pull()).added, 1);
      expect(store.messages.single.originPackage, wechat);

      // 回执被人为清掉，模拟「库还在、回执丢了」。
      receipts.rows.clear();
      gateway.queue = <CapturedNotification>[
        capturedNotification(packageName: wechat, key: 'k-1', text: '收到'),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.duplicated, 1);
      expect(store.messages, hasLength(1));
    });
  });
}
