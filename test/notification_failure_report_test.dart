import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// V2.18.2：**失败要分得开、说得准**。
///
/// ## 这条链路上最要命的一句话是「没有新的系统通知」
///
/// 用户看到它，就会认为"这一轮确实没有东西进来"。可下面这些情况原来都会
/// 落到同一句话上：
///
/// - 文件暂时读不出来（I/O）；
/// - Keystore 还没就绪；
/// - 密文真的坏了；
/// - 隔离目录写不进去；
/// - 旧队列还没搬完。
///
/// 前两种**内容还在**，后两种才是真没了。所以每一档都必须能单独报出来，
/// 并且不能出现"什么都没收到"这种听起来正常的结论。这份测试逐档固定住
/// 给用户看的那句话。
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

  test('文件 I/O 失败：报"这次读不出来"，不能说"没有新通知"', () async {
    final NotificationIngest ingest = await boot();
    gateway.readFailed = 2;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.readFailed, 2);
    expect(report.corrupt, 0, reason: '读不到不等于内容坏了');
    expect(report.total, 2);
    expect(report.summary, contains('读不出来'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('密钥暂不可用：整轮报错，不谎报空队列', () async {
    final NotificationIngest ingest = await boot();
    gateway.drainErrorCode = 'keystore_unavailable';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.ok, isFalse);
    expect(report.summary, isNot('没有新的系统通知'));
    expect(report.summary, contains('读取通知队列失败'));
    expect(report.added, 0);
    expect(report.corrupt, 0, reason: '密钥不可用不能算成内容损坏');
  });

  test('认证失败被隔离：同一批其他通知照常入库', () async {
    final NotificationIngest ingest = await boot();
    gateway.corrupt = 1;
    gateway.queue = <CapturedNotification>[
      capturedNotification(key: 'k-1', text: '正常的一条'),
    ];

    final NotificationIngestReport report = await ingest.pull();

    expect(report.added, 1, reason: '一条坏掉不能拖住整批');
    expect(report.corrupt, 1);
    expect(store.messages, hasLength(1));
    expect(report.summary, contains('新增 1 条'));
    expect(report.summary, contains('无法读取'));
  });

  test('隔离失败：说"仍留在暂存里"，不说已跳过', () async {
    final NotificationIngest ingest = await boot();
    gateway.quarantineFailed = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.stuck, 1);
    expect(report.corrupt, 0, reason: '隔离失败不是"已放弃"');
    expect(report.summary, contains('仍留在暂存里'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('未知异常：不当成损坏，原文件保留', () async {
    final NotificationIngest ingest = await boot();
    gateway.unknownFailed = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.unknownFailed, 1);
    expect(report.corrupt, 0);
    expect(report.summary, contains('出现异常'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('结构不合格的条目：报无法解析，并逐条确认删除', () async {
    final NotificationIngest ingest = await boot();
    gateway.invalidEntryIds.addAll(<String>['e-bad-1', 'e-bad-2']);

    final NotificationIngestReport report = await ingest.pull();

    expect(report.unparsable, 2);
    expect(gateway.ackedIds, containsAll(<String>['e-bad-1', 'e-bad-2']));
    expect(report.summary, contains('无法解析'));
  });

  test('旧队列没搬完：报剩余条数，不混进"没有新通知"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_delete_failed';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyPending, 3);
    expect(report.corrupt, 0);
    expect(report.summary, contains('还有 3 条没搬完'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('各档条数之和就是用户看到的总数，不会漏也不会重复计', () async {
    final NotificationIngest ingest = await boot();
    gateway.corrupt = 1;
    gateway.quarantineFailed = 2;
    gateway.readFailed = 1;
    gateway.unknownFailed = 1;
    gateway.legacyPending = 4;
    gateway.invalidEntryIds.add('e-bad');
    gateway.queue = <CapturedNotification>[
      capturedNotification(key: 'k-1', text: '第一条'),
      capturedNotification(key: 'k-2', text: '第二条'),
    ];

    final NotificationIngestReport report = await ingest.pull();

    expect(report.added, 2);
    expect(report.total, 2 + 1 + 2 + 1 + 1 + 1);
    // legacyPending 不进 total（不是"这一批"的条数），但必须单独显示。
    expect(report.summary, contains('旧版本暂存还有 4 条没搬完'));
  });
}
