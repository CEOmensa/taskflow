import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_title.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// 项目五：系统通知收集的**解析、去重、入库**。
///
/// 这一组全部在 Dart 侧，因为这三件事都是判断——判断就必须能写测试。
/// 原生侧只负责"把 Bundle 抄成 Map"和"按白名单过滤"，那部分由
/// `notification_native_test.dart` 守配置，真机走查守行为。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  late FakeNotificationListenerGateway gateway;
  late InMemoryNotificationReceiptRepository receipts;
  late FailingArrangementRepository repository;

  /// 装一套干净的运行环境：空库 + 空回执 + fake 网关。
  Future<NotificationIngest> boot({DateTime Function()? clock}) async {
    await store.loadFromRepository(
      repository,
      // 空列表：不要演示种子，否则"新增了几条"根本数不清。
      seedIfEmpty: const <Arrangement>[],
    );
    return NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
      clock: clock ?? () => fixedNow,
    );
  }

  setUp(() {
    gateway = FakeNotificationListenerGateway();
    receipts = InMemoryNotificationReceiptRepository();
    // 生产中回执仓储与安排仓储是同一个 SQLite 库：事务里写的回执，
    // 下一次去重查询必须读得到。测试里两个对象要显式接上。
    repository = FailingArrangementRepository(receiptTarget: receipts);
    store.resetForTest();
    NotificationIngest.detachForTest();
  });

  tearDown(() {
    store.resetForTest();
    store.detachRepositoryForTest();
    NotificationIngest.detachForTest();
  });

  // -------------------------------------------------------------------------
  group('授权状态', () {
    test('未授权：如实报未授权，不是"不支持"', () async {
      gateway.auth = const NotificationAuthorization(
        supported: true,
        granted: false,
        connected: false,
      );

      final NotificationAuthorization auth = await gateway.status();

      expect(auth.state, NotificationAuthState.revoked);
      expect(auth.state.canReceive, isFalse);
      // 设备本身支持，只是没授权——这两件事不能混为一谈。
      expect(auth.supported, isTrue);
    });

    test('已授权但服务未连接：这是正常状态，不当作失败', () async {
      gateway.auth = const NotificationAuthorization(
        supported: true,
        granted: true,
        connected: false,
        lastConnectedAt: null,
      );

      final NotificationAuthorization auth = await gateway.status();

      expect(auth.state, NotificationAuthState.grantedNotConnected);
      expect(auth.state.canReceive, isFalse);
      // 「授权了但还没连上」和「没授权」必须是两个不同的状态：
      // 前者只需要等，后者需要用户去系统设置。
      expect(auth.state, isNot(NotificationAuthState.revoked));
    });

    test('撤销授权：状态回到未授权，但已保存的消息一条不少', () async {
      gateway.auth = const NotificationAuthorization(
        supported: true,
        granted: true,
        connected: true,
      );
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-revoke'),
      ];
      final NotificationIngestReport first = await ingest.pull();
      expect(first.added, 1);
      final int beforeRevoke = store.messages.length;
      expect(beforeRevoke, 1);

      // 用户到系统设置里取消了勾选。
      gateway.auth = const NotificationAuthorization(
        supported: true,
        granted: false,
        connected: false,
      );

      expect((await gateway.status()).state, NotificationAuthState.revoked);
      // 权限变了不等于数据要清：已收进来的消息仍在待处理里等用户处理。
      expect(store.messages.length, beforeRevoke);
    });

    test('服务断开后重连：同一批通知不会再写一遍', () async {
      gateway.auth = const NotificationAuthorization(
        supported: true,
        granted: true,
        connected: true,
      );
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-reconnect'),
      ];
      expect((await ingest.pull()).added, 1);

      // 断开 → 重连（系统会重新投递未清除的通知）。
      gateway.auth = NotificationAuthorization(
        supported: true,
        granted: true,
        connected: false,
        lastDisconnectedAt: fixedNow,
      );
      gateway.auth = NotificationAuthorization(
        supported: true,
        granted: true,
        connected: true,
        lastConnectedAt: fixedNow,
      );
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-reconnect'),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 0);
      expect(second.duplicated, 1);
      expect(store.messages.length, 1);
    });

    test('drain 抛错：整体报错，不装作成功也不吞掉', () async {
      final NotificationIngest ingest = await boot();
      gateway.drainError = StateError('channel broken');

      final NotificationIngestReport report = await ingest.pull();

      expect(report.ok, isFalse);
      expect(report.error, contains('StateError'));
      expect(report.added, 0);
      expect(store.messages, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  group('通知解析', () {
    test('普通文本通知：标题是会话名，摘要从正文提取，正文一字不改', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(text: '李四：明天高数作业记得交到第三章'),
      );

      expect(draft, isNotNull);
      expect(draft!.body, '李四：明天高数作业记得交到第三章');
      // 标题是群名（聊天类应用里的短标题），不能当摘要；
      // 摘要从正文里提，并去掉「李四：」这种说话人前缀。
      expect(draft.summary, '明天高数作业记得交到第三章');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
      // 系统原样给的标题要留着，详情页把它作为来源信息展示。
      expect(draft.notificationTitle, '2024级高数A班学习交流群');
      expect(draft.origin.app, MessageSource.wechat);
      expect(draft.origin.appName, '微信');
      // 普通通知没有 MessagingStyle：群名与发送人都拿不到，就都留空。
      expect(draft.origin.groupName, isNull);
      expect(draft.origin.sender, isNull);
      expect(draft.receivedAt, DateTime(2026, 11, 29, 12, 0));
    });

    test('多行通知：textLines 逐行保留，用换行连接', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: '收件箱',
          text: null,
          textLines: const <String>['第一条：作业提醒', '第二条：实验报告'],
        ),
      );

      expect(draft, isNotNull);
      expect(draft!.body, '第一条：作业提醒\n第二条：实验报告');
      expect(draft.body.split('\n').length, 2);
    });

    test('bigText 优先于 text：展开态才是用户真正看到的内容', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          text: '李四：明天…',
          bigText: '李四：明天高数作业记得交到第三章，别交错了',
        ),
      );

      expect(draft!.body, '李四：明天高数作业记得交到第三章，别交错了');
    });

    test('MessagingStyle：会话名当群名，多发送人时不挑一个代表全部', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: null,
          text: null,
          conversationTitle: '2024级高数A班学习交流群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(
              text: '第一章的习题还差两题',
              sender: '王五',
              timestamp: DateTime(2026, 11, 29, 11, 58),
            ),
            CapturedMessageLine(
              text: '明天高数作业记得交到第三章',
              sender: '李四',
              timestamp: DateTime(2026, 11, 29, 12, 0),
            ),
          ],
        ),
      );

      expect(draft, isNotNull);
      expect(draft!.origin.groupName, '2024级高数A班学习交流群');
      // V2.18：王五、李四两位发送人，不能挑一个人代表整段对话。
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isTrue);
      expect(draft.origin.type, MessageSourceType.group);
      expect(draft.body, '第一章的习题还差两题\n明天高数作业记得交到第三章');
    });

    test('MessagingStyle 私聊：会话名等于发送人时判为私聊', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: null,
          conversationTitle: '李四',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '作业交了吗', sender: '李四'),
          ],
        ),
      );

      expect(draft!.origin.type, MessageSourceType.direct);
      expect(draft.origin.groupName, '李四');
      expect(draft.origin.sender, '李四');
    });

    test('没有标题可当摘要时：从正文提不到主题就用正文开头，不编造', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: null,
          text: '这是一条特别长的通知正文，用来验证摘要会不会在不该截断的地方'
              '随便截断而且接上一堆奇怪的省略号',
        ),
      );

      expect(draft, isNotNull);
      // 第一句里有「通知」，按主题词规则提出来当标题；正文本身一个字不动。
      expect(draft!.summary, '这是一条特别长的通知正文');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
      expect(
        draft.body,
        contains('这是一条特别长的通知正文，用来验证摘要会不会在不该截断的地方'),
      );
    });

    test('正文里没有任何主题词：摘要退回正文开头，超过 30 字才截断', () {
      const String longBody =
          '我们那时候都说好了要一起过去看看，结果最后谁也没有动身，事情就这样搁下了';
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(title: null, text: longBody),
      );

      expect(draft, isNotNull);
      expect(draft!.summarySource, BrowsingTitleSource.bodyOpening);
      expect(draft.summary.endsWith('…'), isTrue);
      expect(draft.summary.length, 31); // 30 字 + 省略号
      // 摘要被截断，但原文一个字都不能少。
      expect(draft.body, longBody);
    });

    test('群名缺失：不把普通标题当群名', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(title: '微信', text: '李四：在吗'),
      );

      // 标题是"微信"（很多机型折叠通知都这么写），拿它当群名就是猜。
      expect(draft!.origin.groupName, isNull);
      expect(draft.origin.type, isNull);
      // 它也不能当摘要——摘要来自正文，并去掉说话人前缀。
      expect(draft.summary, '在吗');
      expect(draft.notificationTitle, '微信');
    });

    test('发送人缺失：保留应用与群名，发送人就是空', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: null,
          conversationTitle: '实验报告提交群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '今晚 10 点截止'),
          ],
        ),
      );

      expect(draft!.origin.groupName, '实验报告提交群');
      expect(draft.origin.sender, isNull);
      // 有会话名没发送人：是群聊形态，但不编一个"某同学"出来。
      expect(draft.origin.type, MessageSourceType.group);
    });

    test('未知包名：应用名用系统 label；连 label 都没有就用包名', () {
      final NotificationMessageDraft withLabel = draftOf(
        capturedNotification(packageName: 'com.example.campusapp'),
        systemAppLabel: '校园助手',
      )!;
      expect(withLabel.origin.app, MessageSource.other);
      expect(withLabel.origin.appName, '校园助手');
      expect(withLabel.origin.appLabel, '校园助手');

      final NotificationMessageDraft noLabel = draftOf(
        capturedNotification(packageName: 'com.example.campusapp'),
      )!;
      // 宁可显示包名，也不显示"其他应用"——后者把已知信息丢了。
      expect(noLabel.origin.appLabel, 'com.example.campusapp');
    });

    test('钉钉 / 学习通等来源有自己的枚举与图标，不都归"其他"', () {
      expect(
        draftOf(capturedNotification(packageName: 'com.alibaba.android.rimet'))!
            .origin
            .app,
        MessageSource.dingtalk,
      );
      expect(
        draftOf(capturedNotification(packageName: 'com.chaoxing.mobile'))!
            .origin
            .app,
        MessageSource.chaoxing,
      );
      expect(
        draftOf(capturedNotification(packageName: 'com.tencent.wework'))!
            .origin
            .app,
        MessageSource.wecom,
      );
    });

    test('正文里的换行与首尾空白原样保留', () {
      const String raw = '  第一条：作业提醒\n\n第二条：实验报告  ';
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(text: raw),
      );

      expect(draft!.body, raw);
    });

    test('完全没有文本的通知：解析为空，不算错误', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(title: '', text: '', key: 'k-empty'),
      );

      expect(draft, isNull);
    });

    test('接收时间用系统 postTime，不用"现在"顶替', () {
      final DateTime posted = DateTime(2026, 11, 28, 23, 40);
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(postedAt: posted),
      );

      expect(draft!.receivedAt, posted);
    });
  });

  // -------------------------------------------------------------------------
  group('去重与更新', () {
    test('同一通知（同 key）再次到达：不生成第二条消息', () async {
      final NotificationIngest ingest = await boot();
      final CapturedNotification notification =
          capturedNotification(key: 'k-same');

      gateway.queue = <CapturedNotification>[notification];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[notification];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 0);
      expect(second.duplicated, 1);
      expect(store.messages.length, 1);
    });

    test('同一通知正文被替换：旧记录保留，新内容另存一条', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-update', text: '原话：作业交到第三章'),
      ];
      expect((await ingest.pull()).added, 1);
      final String originalBody = store.messages.single.originalText;

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-update',
          text: '改口：作业交到第四章',
          postedAt: DateTime(2026, 11, 29, 12, 5),
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      // V2.18：新内容必须可见，旧内容不能被覆盖或清空。
      expect(second.added, 1);
      expect(second.superseded, 1);
      expect(store.messages.length, 2);
      expect(
        store.messages.any((m) => m.originalText == originalBody),
        isTrue,
        reason: '旧记录必须原样保留',
      );
      expect(
        store.messages.any((m) => m.originalText == '改口：作业交到第四章'),
        isTrue,
      );
      final NotificationReceipt receipt = (await receipts.loadAll()).single;
      expect(receipt.revisions, 1);
    });

    test('没有 key 时按内容指纹去重：同一句话十分钟内只收一条', () async {
      final NotificationIngest ingest = await boot();

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: null, text: '同一句话'),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          text: '同一句话',
          postedAt: DateTime(2026, 11, 29, 12, 3),
        ),
      ];
      final NotificationIngestReport second = await ingest.pull();

      expect(second.added, 0);
      expect(second.duplicated, 1);
    });

    test('没有 key 且超过时间窗：算新的一条，不吞掉', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          text: '同一句话',
          postedAt: DateTime(2026, 11, 29, 12, 0),
        ),
      ];
      expect((await ingest.pull()).added, 1);

      // 隔了半小时又说了一遍同一句话：这是两条不同的消息。
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          text: '同一句话',
          postedAt: DateTime(2026, 11, 29, 12, 45),
        ),
      ];
      expect((await ingest.pull()).added, 1);
    });

    test('不同群说同一句话：不合并', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          conversationTitle: '高数群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '收到', sender: '李四'),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          conversationTitle: '英语群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '收到', sender: '李四'),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);
      expect(store.messages.length, 2);
    });

    test('同一群里不同人说同一句话：不合并', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          conversationTitle: '高数群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '收到', sender: '李四'),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          conversationTitle: '高数群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '收到', sender: '王五'),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);
      expect(store.messages.length, 2);
    });

    test('消息 id 由通知身份决定：正文变了 id 不变', () {
      final CapturedNotification a =
          capturedNotification(key: 'k-stable', text: '第一版');
      final CapturedNotification b =
          capturedNotification(key: 'k-stable', text: '第二版');

      expect(messageIdOf(a), messageIdOf(b));
      // 但内容指纹必须不同，否则"正文变了"永远发现不了。
      expect(fingerprintOf(a), isNot(fingerprintOf(b)));
    });

    test('重启（重新装配）后再收同一批通知：一条不重复', () async {
      final NotificationIngest first = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-restart'),
      ];
      expect((await first.pull()).added, 1);

      // 模拟进程重启：Store 与 ingest 都重新装配，回执还在库里。
      NotificationIngest.detachForTest();
      final NotificationIngest second = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-restart'),
      ];
      final NotificationIngestReport report = await second.pull();

      expect(report.added, 0);
      expect(report.duplicated, 1);
      expect(store.messages.length, 1);
    });
  });

  // -------------------------------------------------------------------------
  group('入库', () {
    test('收取后消息进入待处理，接收方式标记为系统通知', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-store'),
      ];
      await ingest.pull();

      final Arrangement message = store.messages.single;
      expect(message.messageState, MessageState.pending);
      expect(message.arrangementState, ArrangementState.none);
      expect(message.captureChannel, CaptureChannel.notification);
      expect(message.originalText, '李四：明天高数作业记得交到第三章');
      expect(message.origin?.app, MessageSource.wechat);
      // 没有安排：收进来只是消息，用户确认后才会变成安排。
      expect(message.arrangementType, isNull);
      expect(message.dueAt, isNull);
    });

    test('同一条消息不能生成第二条安排', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-convert'),
      ];
      await ingest.pull();
      final String messageId = store.messages.single.messageId!;

      final Arrangement? created = await store.convert(
        messageId,
        type: ArrangementType.task,
        title: '交高数作业',
        dueAt: DateTime(2026, 11, 30, 22, 0),
        dueHasTime: true,
        durationMinutes: 30,
      );
      expect(created, isNotNull);

      // 再转一次：既有幂等规则必须挡住——它返回的还是同一条安排，
      // 不会长第二条，也不会把新标题写进去。
      final Arrangement? again = await store.convert(
        messageId,
        type: ArrangementType.task,
        title: '交高数作业（第二次）',
        dueAt: DateTime(2026, 12, 1, 22, 0),
        dueHasTime: true,
        durationMinutes: 30,
      );
      expect(again?.id, created!.id);
      expect(again?.arrangementTitle, '交高数作业');
      expect(store.activeOfMessage(messageId), isNotNull);
      expect(
        store.arrangements.where((Arrangement a) => a.messageId == messageId).length,
        1,
      );
    });

    test('写库失败：计入 failed，不写回执，下次能补上', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-fail'),
      ];

      repository.failWrites = true;
      final NotificationIngestReport failed = await ingest.pull();

      expect(failed.added, 0);
      expect(failed.failed, 1);
      expect(store.messages, isEmpty);
      // 回执不能写：写了就等于告诉下次"这条收过了"，消息却不存在。
      expect(receipts.rows, isEmpty);

      // 磁盘恢复正常后再收一次：这一次必须补上。
      repository.failWrites = false;
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-fail'),
      ];
      final NotificationIngestReport retried = await ingest.pull();
      expect(retried.added, 1);
      expect(store.messages.length, 1);
    });

    test('回执写失败：消息不单独落库，整条留待重试（V2.18 补修口径）', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-receipt-fail'),
      ];
      receipts.failWrites = true;

      final NotificationIngestReport report = await ingest.pull();

      // 旧口径是「回执只是优化，消息进库就算成功」。那条规则会留下
      // 「有消息、没回执」的半截状态：下一次同一 key 的通知来了查不到回执，
      // 同一段内容会被再存一遍。V2.18 补修把两者定义成同一笔事务，
      // 所以回执写不进去 = 这条没处理成功 = 暂存项留着、下次重试。
      expect(report.failed, 1);
      expect(report.added, 0);
      expect(store.messages, isEmpty);
      expect(gateway.queue, hasLength(1), reason: '失败不能确认删除暂存');
      expect(await receipts.loadAll(), isEmpty);

      // 恢复后重试：一条不差地进来，且只进来一条。
      receipts.failWrites = false;
      final NotificationIngestReport retried = await ingest.pull();
      expect(retried.added, 1);
      expect(store.messages.length, 1);
      expect(await receipts.loadAll(), hasLength(1));
      expect(gateway.queue, isEmpty);
    });

    test('一条通知只生成一条消息：同一批里重复出现也不翻倍', () async {
      final NotificationIngest ingest = await boot();
      final CapturedNotification duplicated = capturedNotification(key: 'k-dup');
      // 同一批里出现两次（系统重复投递）。
      gateway.queue = <CapturedNotification>[duplicated, duplicated];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.duplicated, 1);
      expect(store.messages.length, 1);
    });

    test('来源、发送人、时间在收取过程中不被改写', () async {
      final NotificationIngest ingest = await boot();
      final DateTime posted = DateTime(2026, 11, 29, 9, 15);
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-fields',
          postedAt: posted,
          // 这条只有 MessagingStyle 内容，没有汇总正文：显式传 null，
          // 不能用"没传"来表示"没有"（否则辅助函数会塞默认正文）。
          text: null,
          conversationTitle: '2024级高数A班学习交流群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(
              text: '作业交到第三章',
              sender: '李四',
              timestamp: DateTime(2026, 11, 29, 9, 14),
            ),
          ],
        ),
      ];
      await ingest.pull();

      final Arrangement message = store.messages.single;
      expect(message.origin?.appLabel, '微信');
      expect(message.origin?.groupName, '2024级高数A班学习交流群');
      expect(message.origin?.sender, '李四');
      expect(message.receivedAt, posted);
      expect(message.originalText, '作业交到第三章');
    });

    test('取消勾选的来源不会再被收取（网关白名单是唯一真源）', () async {
      gateway.sources = <String>['com.tencent.mm'];
      final NotificationIngest ingest = await boot();

      // 原生侧只把白名单内的通知放进 spool，Dart 侧收到什么就收什么。
      // 这里验证"清单读写是同一条链路"，过滤本身由原生按白名单执行。
      expect(await gateway.enabledSources(), <String>['com.tencent.mm']);

      await gateway.setEnabledSources(<String>['com.tencent.mm', 'com.chaoxing.mobile']);
      expect(
        await gateway.enabledSources(),
        <String>['com.chaoxing.mobile', 'com.tencent.mm'],
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(packageName: 'com.chaoxing.mobile', key: 'k-cx'),
      ];
      expect((await ingest.pull()).added, 1);
    });
  });

  // -------------------------------------------------------------------------
  group('同步当前通知', () {
    test('用户主动同步：走同一条解析入库链路', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-sync', text: '通知栏里现存的'),
      ];

      final NotificationIngestReport report = await ingest.syncActive();

      expect(gateway.syncCalls, 1);
      expect(report.added, 1);
      expect(store.messages.single.originalText, '通知栏里现存的');
    });

    test('服务没连上：明确报错，不假装同步成功', () async {
      final NotificationIngest ingest = await boot();
      gateway.activeResult = const NotificationSyncResult(
        errorMessage: '通知监听服务还没有连接，先在系统设置里授权，或稍后再试。',
      );

      final NotificationIngestReport report = await ingest.syncActive();

      expect(report.ok, isFalse);
      expect(report.error, contains('还没有连接'));
      expect(report.added, 0);
    });
  });
}
