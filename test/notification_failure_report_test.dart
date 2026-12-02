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
    expect(report.summary, contains('下一轮再试'));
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

  test('进度可补记时被挡：写条件，不写"一定会收取"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 1;
    gateway.legacyError = 'legacy_progress_unwritable';
    gateway.legacyHeldBack = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isFalse);
    expect(report.summary, contains('另有 1 条已搬进新队列'));
    expect(report.summary, contains('等迁移把进度补记上之后才会收取'));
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
    expect(report.summary, contains('腾出空间后的下一轮会接着搬'));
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

  // ------------------------------------------- V2.18.6：新增的停住原因

  test('进度文件丢失：说清"核对不了"，不承诺不会重复', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_progress_lost';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isTrue);
    expect(report.summary, contains('迁移进度文件已不存在'));
    expect(report.summary, contains('无法核对哪几条已经收过'));
    expect(
      report.summary,
      isNot(contains('不会重复')),
      reason: '进度丢了就说不清哪几条已经入库，不能替它保证',
    );
    expect(report.summary, isNot(contains('下次会再试')));
  });

  test('旧文件是否还在判断不了：报"读取异常"，不报条数', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyError = 'legacy_presence_unknown';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.summary, contains('无法确认旧版本暂存文件是否还在'));
    expect(
      report.summary,
      isNot(contains('还有 0 条')),
      reason: '这种情况数不出条数，不能编一个 0 条出来',
    );
  });

  test('进度不可信：不承诺"不会重复"，也不承诺内容可读', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_progress_truncated';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.summary, contains('未被删除、也未被改写'));
    for (final String promise in <String>['不会重复', '一定会', '内容可读', '自动恢复']) {
      expect(
        report.summary,
        isNot(contains(promise)),
        reason: '进度不可信时这句话证明不了：$promise',
      );
    }
  });

  // ------------------------------------- V2.18.7：副本核对与裁剪取舍

  test('有副本但核对不上：说清"副本也无法确认"，不承诺内容可读', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'legacy_rebuild_unproven';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isTrue);
    expect(report.summary, contains('副本也无法确认'));
    expect(report.summary, contains('原文件里'), reason: '要说清旧内容还在哪儿');
    for (final String promise in <String>['不会重复', '一定会', '自动恢复', '内容可读']) {
      expect(
        report.summary,
        isNot(contains(promise)),
        reason: '副本核对不上时这句话证明不了：$promise',
      );
    }
  });

  test('写法读不全：说清是"读不全"不是损坏，也不承诺下一轮就会好', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'legacy_content_unsupported';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.summary, contains('至少有一条'));
    expect(report.summary, contains('旧版本可以读'), reason: '要说清这行原本是可用的');
    expect(report.summary, contains('未隔离'), reason: '不能被当成损坏挪走');
    expect(report.summary, contains('暂停'));
    expect(
      report.summary,
      isNot(contains('下一轮')),
      reason: '阅读器不会因为时间过去就支持这种写法，不能让人一直等',
    );
    expect(
      report.summary,
      isNot(contains('进度')),
      reason: '格式处理不了与迁移进度无关，不能说成进度损坏',
    );
    expect(
      report.summary,
      isNot(contains('一条都没搬')),
      reason: '暂停之前搬好的行照常收取，不能暗示本轮什么都没搬',
    );
    expect(
      report.summary,
      contains('剩余 2 条'),
      reason: '这 2 条是剩余行数，不能说成"这 2 条格式都不支持"',
    );
  });

  test('前一行已搬好、后一行格式不支持：摘要仍要报出本轮新收进来的通知', () async {
    final NotificationIngest ingest = await boot();
    // 同批已经正常入库的一条新通知（与旧队列无关）。
    gateway.queue = <CapturedNotification>[
      capturedNotification(key: 'k-1', text: '正常的一条'),
    ];
    // 旧队列在第 2 行停下：第 1 行已搬好，后面那行读不全。
    gateway.legacyPending = 2;
    gateway.legacyError = 'legacy_content_unsupported';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.added, 1, reason: '旧队列暂停不该拖住新通知');
    expect(report.legacyHalted, isTrue);
    expect(
      report.summary,
      contains('新增 1 条'),
      reason: '不能把"后续迁移暂停"说成"本轮一条都没搬"',
    );
    expect(report.summary, contains('至少有一条'));
    expect(report.summary, isNot(contains('本轮没有搬迁任何一条')));
  });

  test('隔离目录没按容量清理：如实说是取舍，不说"已清理"', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'write_failed';
    gateway.quarantinePruneDeferred = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.quarantinePruneDeferred, isTrue);
    expect(report.summary, contains('超过保留上限'));
    expect(report.summary, contains('暂时没有按容量清理'));
    expect(report.summary, contains('恢复依据'), reason: '要说清为什么宁可多占空间');
    expect(
      report.summary,
      isNot(contains('已清理')),
      reason: '没清就是没清，不能把取舍写成完成',
    );
  });

  test('没有裁剪取舍时不画蛇添足', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 2;
    gateway.legacyError = 'write_failed';

    final NotificationIngestReport report = await ingest.pull();

    expect(report.quarantinePruneDeferred, isFalse);
    expect(report.summary, isNot(contains('保留上限')));
  });

  test('整轮报错时裁剪取舍也不能丢', () async {
    final NotificationIngest ingest = await boot();
    gateway.drainErrorCode = 'keystore_unavailable';
    gateway.quarantinePruneDeferred = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.ok, isFalse);
    expect(report.quarantinePruneDeferred, isTrue);
    expect(report.summary, contains('暂时没有按容量清理'));
  });

  // ------------------------------------- V2.18.9：身份不一致与清理失败

  test('暂存编号与文件名不一致：说清"按文件名处理"，不承诺内容可读', () async {
    final NotificationIngest ingest = await boot();
    gateway.idMismatch = 2;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.idMismatch, 2);
    expect(report.summary, contains('编号与文件名不一致'));
    expect(report.summary, contains('按文件名处理'));
    expect(
      report.summary,
      isNot(contains('不会重复')),
      reason: '文件可能被换过，这里给不了"不会重复"的保证',
    );
  });

  test('缺编号是可修复的历史形态：措辞与"冲突"分开', () async {
    final NotificationIngest ingest = await boot();
    gateway.idMissing = 1;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.idMissing, 1);
    expect(report.summary, contains('没有编号'));
    expect(report.summary, contains('补上'));
    expect(report.summary, isNot(contains('改动过')), reason: '缺字段不是被换过');
  });

  test('身份正常时不多说一句', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 0;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.summary, isNot(contains('编号')));
  });

  test('隔离目录没能清理：说成失败，不说成"为了保证据"', () async {
    final NotificationIngest ingest = await boot();
    gateway.quarantinePruneFailed = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.quarantinePruneFailed, isTrue);
    expect(report.summary, contains('没能清理'));
    expect(report.summary, contains('下一轮再试'));
    expect(
      report.summary,
      isNot(contains('恢复依据')),
      reason: '删除失败与"为了保护证据"是两回事，不能混成一句',
    );
  });

  test('首次迁移与进度丢失不可区分：说"无法判断"，不猜是哪一种', () async {
    final NotificationIngest ingest = await boot();
    gateway.legacyPending = 3;
    gateway.legacyError = 'legacy_first_run_ambiguous';
    gateway.legacyHalted = true;

    final NotificationIngestReport report = await ingest.pull();

    expect(report.legacyHalted, isTrue);
    expect(report.summary, contains('无法判断'));
    expect(report.summary, contains('新升级'));
    expect(report.summary, contains('进度丢失'));
    expect(report.summary, contains('原样保留'), reason: '要说清内容还在');
    for (final String promise in <String>['下次会再试', '自动恢复', '不会重复']) {
      expect(report.summary, isNot(contains(promise)), reason: promise);
    }
  });

  // ---------------------------------------------------------------------------
  // 原生侧的接线（结构断言）
  //
  // 这一组只剩"接线"：`drainEntries` 要把迁移阶段的数字塞进报告。**行为**
  // 部分（提前返回会不会抹掉已发生的计数、被挡的条目会不会被读）已经在
  // JVM 单测里用真实文件跑过了，见 SpoolDrainLoopTest / DrainReportTest /
  // LegacySpoolMigratorTest。V2.18.5 时这里是一大段源码字符串断言，那种写法
  // 只能证明"某个字符串还在文件里"，证明不了行为——所以按验收意见改成
  // "行为放 JVM，接线留在这里"。
  // ---------------------------------------------------------------------------
  group('原生 drain 的接线（结构断言）', () {
    final String spool = File(
      'android/app/src/main/kotlin/cn/edu/cumt/taskflow/NotificationSpool.kt',
    ).readAsStringSync();

    test('迁移阶段的隔离数要进当轮 corrupt（正常返回与提前返回两条路）', () {
      expect(
        spool.contains('"corrupt" to (migratedQuarantined + report.corrupt)'),
        isTrue,
        reason: '只报读取阶段的 corrupt，等于把迁移里隔离掉的那几条藏起来',
      );
      expect(
        spool.contains('corrupt = migratedQuarantined + report.corrupt'),
        isTrue,
        reason: '提前返回时同样要带上迁移阶段已经隔离的条数',
      );
    });

    test('提前返回必须带上"已停住"与被挡条数', () {
      expect(
        spool.contains('legacyHalted = migration.halted'),
        isTrue,
        reason: '固定写 false 会把"已暂停"说成"下次会再试"',
      );
      expect(
        spool.contains('legacyHeldBack = migration.unproven.size'),
        isTrue,
        reason: '被挡的条数要如实报给用户，否则这批内容看起来凭空消失了',
      );
    });

    test('提前返回要用同一个报告出口，不能各写一套', () {
      final int early = RegExp(r'DrainReport\.earlyReturn\(').allMatches(spool).length;
      expect(
        early,
        3,
        reason: '三处：密钥预检、读取中密钥失效、drain 整体抛异常',
      );
      expect(
        spool.contains('legacyFatal'),
        isFalse,
        reason: '进度不可信不该连新通知都收不了',
      );
    });

    test('只有"确定没有重复风险"的两处才允许直接返回空集合', () {
      final String migrator = File(
        'android/app/src/main/kotlin/cn/edu/cumt/taskflow/LegacySpoolMigrator.kt',
      ).readAsStringSync();
      // 其余提前返回一律走 result(...)，由它扫一遍现状填 unproven。
      // 直接 `return Result(` 只允许两处：
      //   1) 旧文件确认不在 —— 没有一行能再搬，不存在重复；
      //   2) 全部搬完且旧文件已删、进度刚被清掉。
      final int direct = RegExp(r'return Result\(').allMatches(migrator).length;
      expect(
        direct,
        2,
        reason: '多一个直接返回就多一条漏挡的路径（扫不到的后续行会逃出去）',
      );
      expect(
        migrator.contains('unproven = withheldEntries()'),
        isTrue,
        reason: '统一出口：每次早退都按"暂存有文件、进度没可信记录"重算',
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
    });
  });
}
