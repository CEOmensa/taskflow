import 'dart:io';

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

  test('旧队列没搬完（可恢复）：报剩余条数，并说明会再试', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'write_failed';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyPending, 3);
    expect(report.legacyHalted, isFalse);
    expect(report.corrupt, 0);
    expect(report.summary, contains('还有 3 条没写进暂存'));
    expect(report.summary, contains('稍后重试'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('进度已停住且有条目被挡：必须说清"已搬进新队列、暂不收取"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_progress_unreadable';
    gateway.legacyHalted = true;
    gateway.legacyHeldBack = 2;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHeldBack, 2, reason: '被挡的条数要如实报出来');
    expect(report.summary, contains('另有 2 条已搬进新队列'));
    expect(report.summary, contains('暂不收取'));
    expect(
      report.summary,
      isNot(contains('下次会再试')),
      reason: '进度读不出来不会自己恢复，不能承诺',
    );
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('进度可补记时被挡：说"补记后会收取"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 1;
    gateway.legacyError = 'legacy_progress_unwritable';
    gateway.legacyHeldBack = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isFalse);
    expect(report.summary, contains('另有 1 条已搬进新队列'));
    expect(report.summary, contains('补记后会收取'));
  });

  test('没有被挡的条目时不画蛇添足', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'write_failed';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHeldBack, 0);
    expect(report.summary, isNot(contains('另有')));
  });

  test('整轮报错时被挡的条数也不能丢', () async {
    final NotificationIngest ingest = await boot();
    gateway.drainErrorCode = 'keystore_unavailable';
    gateway.legacyPending = 1;
    gateway.legacyError = 'keystore_unavailable';
    gateway.legacyHeldBack = 2;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.ok, isFalse);
    expect(report.legacyHeldBack, 2, reason: '这批内容确实在暂存里，不能因为报错就不提');
    expect(report.summary, contains('另有 2 条已搬进新队列'));
  });

  test('旧队列迁移已停住：说"暂停搬迁"，不许诺"下次会再试"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_progress_truncated';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isTrue);
    expect(report.legacyPending, 3);
    expect(report.summary, contains('无法验证完整性'));
    expect(report.summary, contains('已暂停搬迁'));
    expect(
      report.summary,
      isNot(contains('下次会再试')),
      reason: '这句话是保证不了的承诺：它不会自动恢复',
    );
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('原生报错时已隔离的旧条目不能丢：错误和隔离数都要看得见', () async {
    final NotificationIngest ingest = await boot();
    // 旧条目已经进了隔离目录，随后密钥检查失败——这一整轮以错误返回。
    gateway.corrupt = 1;
    gateway.legacyPending = 2;
    gateway.legacyError = 'legacy_progress_unwritable';
    gateway.drainErrorCode = 'keystore_unavailable';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.ok, isFalse);
    expect(report.corrupt, 1, reason: '隔离已经发生了，报错不能把它抹掉');
    expect(report.legacyPending, 2, reason: '旧队列还剩几条也要如实带出来');
    expect(report.legacyError, 'legacy_progress_unwritable');
    expect(report.summary, contains('读取通知队列失败'));
    expect(report.summary, contains('无法读取'), reason: '隔离数必须出现在用户看到的话里');
  });

  test('原生报错时旧队列停住的原因也不许丢', () async {
    final NotificationIngest ingest = await boot();
    gateway.corrupt = 2;
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_progress_truncated';
    gateway.legacyHalted = true;
    gateway.drainErrorCode = 'keystore_unavailable';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isTrue);
    expect(report.summary, contains('读取通知队列失败'));
    expect(report.summary, contains('无法验证完整性'));
    expect(
      report.summary,
      isNot(contains('下次会再试')),
      reason: '已停住的迁移不会自己恢复',
    );
  });

  test('原生报错但这一轮确实什么都没发生：只说错误，不拼多余的话', () async {
    final NotificationIngest ingest = await boot();
    gateway.drainErrorCode = 'keystore_unavailable';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.ok, isFalse);
    expect(report.corrupt, 0);
    expect(report.summary, '读取通知队列失败（keystore_unavailable）');
  });

  test('暂存已满：说明会自动继续，不算"没有新通知"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'spool_full';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.summary, contains('暂存已满'));
    expect(report.summary, contains('腾出空间后会自动继续'));
    expect(report.summary, isNot('没有新的系统通知'));
  });

  test('只有旧队列里的坏条目：这一轮也要报"无法读取"', () async {
    final NotificationIngest ingest = await boot();
    // 迁移里隔离了一条，暂存里没有可处理的内容。
    gateway.corrupt = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.corrupt, 1);
    expect(report.total, 1);
    expect(report.summary, contains('无法读取'));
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

  // ---------------------------------------------------------------------------
  // 原生侧的聚合：这条只能在源码层面钉住（drainEntries 要 Context 与
  // Keystore，JVM 单测跑不了；设备上的实际表现见交付文档的设备验证）。
  //
  // 它挡住的是 V2.18.2 验收里发现的那个具体缺陷：迁移中已经隔离的条目
  // 没有进当轮报告，只有旧队列坏条目时界面显示"没有新的系统通知"。
  // ---------------------------------------------------------------------------
  group('原生 drain 的聚合（源码断言）', () {
    final String spool = File(
      'android/app/src/main/kotlin/cn/edu/cumt/taskflow/NotificationSpool.kt',
    ).readAsStringSync();

    test('迁移中隔离的条数要加进当轮 corrupt', () {
      expect(
        spool.contains('"corrupt" to (migratedQuarantined + corrupt)'),
        isTrue,
        reason: '只报读取阶段的 corrupt，等于把迁移里隔离掉的那几条藏起来',
      );
    });

    test('提前返回的分支也要带上已经隔离的条数', () {
      expect(spool.contains('corrupt = migratedQuarantined'), isTrue);
      expect(
        spool.contains('"corrupt" to corrupt'),
        isTrue,
        reason: 'emptyDrain 必须能带上迁移阶段的隔离数',
      );
    });

    test('迁移结果要带回隔离条数与"已停住"标记', () {
      expect(spool.contains('val quarantined: Int = 0'), isTrue);
      expect(spool.contains('val halted: Boolean = false'), isTrue);
      expect(
        spool.contains('if (migration.fatal)'),
        isFalse,
        reason: '进度不可信不该连新通知都收不了',
      );
    });

    test('证明不了记过进度的迁移条目不能交给上层确认删除', () {
      expect(
        spool.contains('if (migration.unproven.contains(fileId))'),
        isTrue,
        reason: '这类条目一旦被确认删除，下一轮进度恢复后会再搬一遍',
      );
      expect(
        spool.contains('continue'),
        isTrue,
        reason: '只是跳过这一条，同一批里别的新通知要继续处理',
      );
      final String migrator = File(
        'android/app/src/main/kotlin/cn/edu/cumt/taskflow/LegacySpoolMigrator.kt',
      ).readAsStringSync();
      expect(
        migrator.contains('val unproven: Set<String> = emptySet()'),
        isTrue,
        reason: '迁移要把"挡住了哪些"明确交出来，而不是让调用方猜',
      );
      expect(
        migrator.contains('deleteEntryOverride?.invoke(target) ?: target.delete()'),
        isTrue,
        reason: '撤销暂存副本不能假定删除一定成功',
      );
    });

    test('只有"确定没有重复风险"的两处才允许直接返回空集合', () {
      final String migrator = File(
        'android/app/src/main/kotlin/cn/edu/cumt/taskflow/LegacySpoolMigrator.kt',
      ).readAsStringSync();
      // 其余提前返回一律走 result(...)，由它扫一遍现状填 unproven。
      // 直接 `return Result(` 只允许两处：
      //   1) 旧文件根本不在 —— 没有一行能再搬，不存在重复；
      //   2) 全部搬完且旧文件已删、进度刚被清掉。
      final int direct = RegExp(r'return Result\(')
          .allMatches(migrator)
          .length;
      expect(
        direct,
        2,
        reason: '多一个直接返回就多一条漏挡的路径（扫不到的后续行会逃出去）',
      );
      expect(
        migrator.contains('unproven = withheldEntries()'),
        isTrue,
        reason: '统一出口：每次早退都按"暂存有文件、进度没记录"重算',
      );
      expect(
        migrator.contains('SpoolRules.isLegacyEntryId(it)'),
        isTrue,
        reason: '只挡旧迁移留下的条目，不能连坐新通知',
      );
    });

    test('迁移整体抛异常时按"全都证明不了"处理', () {
      expect(
        spool.contains('legacyPendingIds(context)'),
        isTrue,
        reason: '连哪几行搬过都不知道，只能保守挡住所有旧迁移副本',
      );
      expect(
        spool.contains('unproven = held,'),
        isTrue,
        reason: '保守集合要真的交出去，不能算完就扔',
      );
      expect(
        spool.contains('"legacyHeldBack" to migration.unproven.size'),
        isTrue,
        reason: '被挡的条数要如实报给用户，否则这批内容看起来凭空消失了',
      );
    });
  });
}
