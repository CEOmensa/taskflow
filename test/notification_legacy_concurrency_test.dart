import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// V2.18 补修：**旧版本数据**与**用户并发操作**。
///
/// ## 两个真实风险
///
/// 1. 消息 id 的口径在本轮变了（从「包名 + key」变成「包名 + key + 内容指纹」）。
///    老消息的 id 按新算法算不出来，所以「消息在库里、回执丢了」时必须靠
///    「同一通知 + 同一正文」认出来，否则用户升级后看到两条一样的消息。
/// 2. 「查到状态」和「写进去」之间隔着写队列。用户完全可能在这段时间里
///    把消息标成已处理、转成清单或删掉。判断必须和提交在同一个串行边界里。
ArrangementStore get store => ArrangementStore.instance;

void main() {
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

  /// 造一条「V2.17 / V2.18 首版」口径的消息：id 与正文指纹无关。
  Future<InboxMessage> insertLegacyMessage({
    required String id,
    required String body,
    String key = 'k-legacy',
    String summary = '旧消息',
    DateTime? receivedAt,
  }) async {
    final InboxMessage message = InboxMessage(
      id: id,
      origin: const MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '测试群',
      ),
      summary: summary,
      detail: body,
      receivedAt: receivedAt ?? DateTime(2026, 11, 29, 11, 0),
      status: MessageStatus.review,
      notificationKey: key,
      notificationTitle: '测试群',
    );
    await store.insertMessage(0, message);
    return message;
  }

  NotificationReceipt legacyReceipt({
    required String messageId,
    required String fingerprint,
    String key = 'k-legacy',
    int revisions = 0,
    DateTime? postedAt,
  }) {
    return NotificationReceipt(
      id: 'notif-old-$key',
      packageName: 'com.tencent.mm',
      notificationKey: key,
      postedAt: postedAt ?? DateTime(2026, 11, 29, 11, 0),
      contentFingerprint: fingerprint,
      messageId: messageId,
      revisions: revisions,
      createdAt: DateTime(2026, 11, 29, 11, 0),
      updatedAt: DateTime(2026, 11, 29, 11, 0),
    );
  }

  group('旧版本数据', () {
    test('旧 id 的消息还在、回执丢了：同内容再来不新增，补回执', () async {
      final NotificationIngest ingest = await boot();
      const String body = '旧版本收进来的一段原文';
      await insertLegacyMessage(id: 'notif-legacy-1', body: body);

      gateway.queue = <CapturedNotification>[
        // 时间必须与旧记录一致：V2.18.3 起，「同 key + 同正文」也要落在
        // 双侧 10 分钟窗口内才认回（key 会被应用复用，隔一小时的同句话
        // 更可能是一次新通知）。这里造的是"同一条通知被重读"。
        capturedNotification(
          key: 'k-legacy',
          text: body,
          postedAt: DateTime(2026, 11, 29, 11, 0),
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.duplicated, 1);
      expect(report.added, 0);
      expect(store.messages, hasLength(1), reason: '不能把同一段内容存两遍');
      expect(
        (await receipts.loadAll()).single.messageId,
        'notif-legacy-1',
        reason: '补上的回执要指向那条真实存在的旧消息',
      );
      expect(gateway.queue, isEmpty);
    });

    test('V2.17 的老消息没有 notificationKey：靠时间 + 群名 + 正文认回来', () async {
      final NotificationIngest ingest = await boot();
      const String body = 'V2.17 时期收进来的原文';
      final DateTime posted = DateTime(2026, 11, 29, 11, 0);
      // V2.17 那一版的 arrangements 还没有 notification_key 列（v7 才加），
      // 读出来是空串；只有 receivedAt / 群名 / 正文可用。
      await store.insertMessage(
        0,
        InboxMessage(
          id: 'notif-v217-1',
          origin: const MessageOrigin(
            app: MessageSource.wechat,
            type: MessageSourceType.group,
            groupName: '测试群',
          ),
          summary: '旧消息',
          detail: body,
          receivedAt: posted,
          status: MessageStatus.review,
          notificationKey: '',
        ),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-legacy',
          text: body,
          conversationTitle: '测试群',
          postedAt: posted,
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.duplicated, 1);
      expect(store.messages, hasLength(1));
      expect((await receipts.loadAll()).single.messageId, 'notif-v217-1');
    });

    test('旧 id 的消息被用户改过正文：不覆盖用户的修改', () async {
      final NotificationIngest ingest = await boot();
      await insertLegacyMessage(id: 'notif-legacy-2', body: '用户改过的正文');
      // 回执丢了，系统又把原始正文推了一遍。
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-legacy', text: '系统原始的正文'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(
        store.byMessageId('notif-legacy-2')!.originalText,
        '用户改过的正文',
        reason: '用户编辑过的内容不能被一次重复投递改回去',
      );
      // 认不出来时保守处理：宁可多一条可见的重复，也不覆盖用户操作。
      expect(report.added + report.duplicated, 1);
    });

    test('旧回执指向旧消息：新内容另存，旧消息与回执版本号一起前进', () async {
      final NotificationIngest ingest = await boot();
      await insertLegacyMessage(id: 'notif-legacy-3', body: '原内容');
      await receipts.save(
        legacyReceipt(messageId: 'notif-legacy-3', fingerprint: 'old-fp'),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-legacy', text: '完全不同的新内容'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      final Arrangement old = store.byMessageId('notif-legacy-3')!;
      expect(old.originalText, '原内容');
      expect(store.messages, hasLength(2));
      final NotificationReceipt receipt = (await receipts.loadAll()).single;
      expect(receipt.revisions, 1);
      expect(
        receipt.messageId,
        isNot('notif-legacy-3'),
        reason: '回执要指向当前这条新消息',
      );
    });

    test('回执指向的消息已被永久删除：同内容不复活', () async {
      final NotificationIngest ingest = await boot();
      await insertLegacyMessage(id: 'notif-legacy-4', body: '删掉的那条');
      await store.purgeMessage('notif-legacy-4');
      expect(store.messages, isEmpty);

      // 回执里的指纹必须与真实投递一致——它记录的是「这段内容收过」，
      // 不是随便造的值。用户删除消息后回执仍然留着（设计的生命周期）。
      final CapturedNotification captured = capturedNotification(
        key: 'k-legacy',
        text: '删掉的那条',
      );
      final String fingerprint = draftOf(captured)!.fingerprint;
      await receipts.save(
        legacyReceipt(
          messageId: 'notif-legacy-4',
          fingerprint: fingerprint,
        ),
      );

      gateway.queue = <CapturedNotification>[captured];
      final NotificationIngestReport again = await ingest.pull();

      expect(again.duplicated, 1, reason: '用户删掉的通知不能被重投复活');
      expect(store.messages, isEmpty);
      expect(gateway.queue, isEmpty, reason: '已经决定不收，暂存项要清掉');
    });

    test('旧消息已在回收站：新内容另存，回收站那条不动', () async {
      final NotificationIngest ingest = await boot();
      await insertLegacyMessage(id: 'notif-legacy-5', body: '原内容');
      await receipts.save(
        legacyReceipt(messageId: 'notif-legacy-5', fingerprint: 'fp-5'),
      );
      expect(await store.moveToRecycle('notif-legacy-5'), isTrue);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-legacy', text: '更新后的内容'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      final Arrangement recycled = store.byMessageId('notif-legacy-5')!;
      expect(recycled.isRecycled, isTrue, reason: '回收站里的记录不能被拉回来');
      expect(recycled.originalText, '原内容');
      expect(store.pendingMessages, hasLength(1));
    });

    test('旧消息已转清单：更新只新增消息，不碰安排', () async {
      final NotificationIngest ingest = await boot();
      await insertLegacyMessage(id: 'notif-legacy-6', body: '明天交作业');
      await receipts.save(
        legacyReceipt(messageId: 'notif-legacy-6', fingerprint: 'fp-6'),
      );
      await store.convert(
        'notif-legacy-6',
        type: ArrangementType.task,
        title: '交作业',
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-legacy', text: '作业改到后天'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      final Arrangement converted = store.byMessageId('notif-legacy-6')!;
      expect(converted.arrangementState, ArrangementState.active);
      expect(converted.arrangementTitle, '交作业');
      expect(converted.messageState, MessageState.processed);
      expect(store.activeCount, 1, reason: '不能凭空多出一条清单记录');
    });
  });

  group('用户操作与收取并发', () {
    test('收取排队期间用户已标记处理：不把状态打回待处理，新内容另存', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-race', text: '第一行'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;

      // 让下一笔事务停在闸门上，制造「判断之后、提交之前」的窗口。
      final Completer<void> gate = Completer<void>();
      repository.gate = gate;
      final Future<bool> processing = store.markProcessed(oldId);
      // 让 markProcessed 先进入写队列并读到当前状态。
      await Future<void>.delayed(Duration.zero);

      // 通知更新到达：它看到的还是「待处理」，于是排进写队列等待提交。
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-race', text: '第一行\n第二行'),
      ];
      final Future<NotificationIngestReport> pulling = ingest.pull();
      await Future<void>.delayed(Duration.zero);

      gate.complete();
      repository.gate = null;
      expect(await processing, isTrue);
      final NotificationIngestReport report = await pulling;

      final Arrangement old = store.byMessageId(oldId)!;
      expect(
        old.messageState,
        MessageState.processed,
        reason: '用户刚标记的处理状态不能被一次通知更新覆盖',
      );
      expect(old.originalText, '第一行', reason: '旧原文一个字都不动');
      expect(report.extended, 0, reason: '状态已变，不能就地扩展');
      expect(store.pendingMessages, hasLength(1));
      expect(
        store.pendingMessages.single.originalText,
        contains('第二行'),
        reason: '新内容必须可见',
      );
    });

    test('收取排队期间用户删除了消息：不复活、不覆盖', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-race-del', text: '第一行'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;

      final Completer<void> gate = Completer<void>();
      repository.gate = gate;
      final Future<bool> deleting = store.moveToRecycle(oldId);
      await Future<void>.delayed(Duration.zero);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-race-del', text: '第一行\n第二行'),
      ];
      final Future<NotificationIngestReport> pulling = ingest.pull();
      await Future<void>.delayed(Duration.zero);

      gate.complete();
      repository.gate = null;
      expect(await deleting, isTrue);
      await pulling;

      final Arrangement old = store.byMessageId(oldId)!;
      expect(old.isRecycled, isTrue, reason: '删除不能被一次通知更新撤销');
      expect(old.originalText, '第一行');
    });
  });

  group('通知更新的判据', () {
    Future<String> ingestFirst({String key = 'k-update'}) async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: key,
          text: '第一条内容',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(
              text: '第一条内容',
              sender: '成员甲',
              timestamp: DateTime(2026, 11, 29, 12, 0),
            ),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);
      return store.messages.single.id;
    }

    test('旧记录有逐条消息、新内容缺结构化字段：另存而不是覆盖', () async {
      final String oldId = await ingestFirst();
      final NotificationIngest ingest = NotificationIngest(
        gateway: gateway,
        receipts: receipts,
        store: store,
        clock: () => fixedNow,
      );
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-update', text: '第一条内容\n追加的一行'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      expect(store.byMessageId(oldId)!.messageLines, hasLength(1));
      expect(store.byMessageId(oldId)!.originalText, '第一条内容');
    });

    test('空行变了也算内容变了：不悄悄覆盖', () async {
      final String oldId = await ingestFirst(key: 'k-blank');
      final NotificationIngest ingest = NotificationIngest(
        gateway: gateway,
        receipts: receipts,
        store: store,
        clock: () => fixedNow,
      );
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-blank', text: '第一条内容\n\n追加的一段'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      expect(store.byMessageId(oldId)!.originalText, '第一条内容');
    });

    test('顺序变了：不就地扩展', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-order', text: 'A\nB'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-order', text: 'B\nA'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      expect(store.byMessageId(oldId)!.originalText, 'A\nB');
    });

    test('重复行少了一次：不算「包含」，另存', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-repeat', text: '收到\n收到\n收到'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-repeat', text: '收到\n收到'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.superseded, 1);
      expect(store.byMessageId(oldId)!.originalText, '收到\n收到\n收到');
    });
  });
}
