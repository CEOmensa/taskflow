import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/local/migrations.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_title.dart';
import 'package:taskflow/design_system/components/message_origin_view.dart';
import 'package:taskflow/features/inbox/presentation/widgets/message_detail_sheet.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/message_line.dart';
import 'package:taskflow/shared/models/message_origin.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

/// 通知可靠性专项（V2.18）。
///
/// 四组断言对应需求四块：
///
/// 1. **谁说了哪句**：结构化消息逐条保留发送人与时间，多发送人不再合并署名；
/// 2. **同一通知更新**：重复 / 追加 / 替换 / 无法确定分开处理，新内容必须可见，
///    已处理与已转清单的记录一个字不动；
/// 3. **暂存交接**：先写库、后确认；失败留下重试，确认失败也不重复；
/// 4. **容量与升级**：正文不静默截断，v6 旧库能读、能继续收新通知。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  late FakeNotificationListenerGateway gateway;
  late InMemoryNotificationReceiptRepository receipts;
  late FailingArrangementRepository repository;

  setUpAll(sqfliteFfiInit);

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
    // 生产中安排仓储与回执仓储是同一个 SQLite 库：事务里写进去的回执，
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
  // 一、多条消息与发送人对应
  // -------------------------------------------------------------------------
  group('多条消息与发送人', () {
    test('两位发送人：正文与发送人一一对应，不合并署名', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '测试群A',
          text: '考试地点改到 A101。',
          conversationTitle: '测试群A',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(
              text: '明天上午考试。',
              sender: '张三',
              timestamp: DateTime(2026, 11, 29, 10, 0),
            ),
            CapturedMessageLine(
              text: '考试地点改到 A101。',
              sender: '李四',
              timestamp: DateTime(2026, 11, 29, 10, 1),
            ),
          ],
        ),
      )!;

      expect(draft.messageLines.length, 2);
      expect(draft.messageLines[0].sender, '张三');
      expect(draft.messageLines[0].text, '明天上午考试。');
      expect(draft.messageLines[1].sender, '李四');
      expect(draft.messageLines[1].text, '考试地点改到 A101。');
      // 不能把最后一条的发送人当成全部消息的发送人。
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isTrue);
      expect(draft.origin.type, MessageSourceType.group);
      expect(draft.body, '明天上午考试。\n考试地点改到 A101。');
    });

    test('同一发送人连续两条：发送人保留，不误标多位发送人', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '张三',
          text: '第二条',
          conversationTitle: '张三',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '明天上午考试。', sender: '张三'),
            CapturedMessageLine(text: '记得带学生证。', sender: '张三'),
          ],
        ),
      )!;

      expect(draft.origin.sender, '张三');
      expect(draft.origin.multipleSenders, isFalse);
      expect(draft.origin.type, MessageSourceType.direct);
      expect(draft.messageLines.every((MessageLine l) => l.sender == '张三'), isTrue);
    });

    test('有正文但无发送人：逐条标空，界面会写「发送人未提供」', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: null,
          text: null,
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '第一条没有发送人'),
            CapturedMessageLine(text: '第二条也没有'),
          ],
        ),
      )!;

      expect(draft.messageLines.every((MessageLine l) => l.sender == null), isTrue);
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isFalse);
      expect(draft.body, '第一条没有发送人\n第二条也没有');
    });

    test('有发送人但缺时间：时间留空，不拿接收时间顶替', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '李四',
          text: '作业交了吗',
          conversationTitle: '李四',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '作业交了吗', sender: '李四'),
          ],
        ),
      )!;

      expect(draft.origin.sender, '李四');
      expect(draft.messageLines.single.sentAt, isNull);
      expect(draft.messageLines.single.hasSentAt, isFalse);
      // 接收时间仍然是通知的发布时间，与「消息时间」是两件事。
      expect(draft.receivedAt, DateTime(2026, 11, 29, 12, 0));
    });

    test('有会话名但缺发送人：群名保留，发送人不猜', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '2024级高数A班学习交流群',
          text: '明天交作业',
          conversationTitle: '2024级高数A班学习交流群',
        ),
      )!;

      expect(draft.origin.groupName, '2024级高数A班学习交流群');
      expect(draft.origin.type, MessageSourceType.group);
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isFalse);
    });

    test('中文、表情、换行与空行原样保留', () {
      const String body = '第一段：明天考试 📚\n\n第二段：地点 A101 🏫\n第三段：别迟到';
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '李四',
          text: null,
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: body, sender: '李四'),
          ],
        ),
      )!;

      expect(draft.messageLines.single.text, body);
      expect(draft.body, body);
      expect(draft.body.contains('\n\n'), isTrue);
      expect(draft.body, contains('📚'));
    });

    test('多位发送人时「群名: 某人」的标题仍不当消息主题', () {
      final CapturedNotification captured = capturedNotification(
        title: '测试群B: 李四',
        text: '考试地点改到 A101。',
        conversationTitle: '测试群B',
        messages: <CapturedMessageLine>[
          CapturedMessageLine(text: '明天上午考试。', sender: '张三'),
          CapturedMessageLine(text: '考试地点改到 A101。', sender: '李四'),
        ],
      );

      expect(
        titleRoleOf(captured, groupName: '测试群B', appLabel: 'Shell'),
        NotificationTitleRole.senderInGroup,
        reason: '逐字的群名前缀 + 短尾，是结构证据，不是猜人名',
      );
      final NotificationMessageDraft draft = draftOf(captured)!;
      expect(draft.summary, '明天上午考试');
    });

    test('普通通知没有结构化字段：正文照常，发送人保持未提供', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '明天考试注意事项',
          text: '带学生证和 2B 铅笔。',
          conversationTitle: null,
        ),
      )!;

      expect(draft.messageLines, isEmpty);
      expect(draft.body, '带学生证和 2B 铅笔。');
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isFalse);
      expect(draft.origin.groupName, isNull);
    });

    test('结构化行之外、别处独有的文本不丢，也不塞进某条消息', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '群',
          text: '第三条',
          bigText: '更早的历史：第一条\n第二条\n第三条',
          conversationTitle: '群',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '第二条', sender: '张三'),
            CapturedMessageLine(text: '第三条', sender: '李四'),
          ],
        ),
      )!;

      expect(draft.messageLines.length, 2, reason: '只有系统结构化给出的两条');
      expect(draft.extraText, contains('更早的历史：第一条'));
      expect(draft.body, contains('更早的历史：第一条'));
      expect(draft.bodyMerged, isTrue);
      // 补进来的内容不能冒充某条消息的正文。
      expect(
        draft.messageLines.any((MessageLine l) => l.text.contains('更早的历史')),
        isFalse,
      );
    });
  });

  // -------------------------------------------------------------------------
  // 二、同一通知的更新
  // -------------------------------------------------------------------------
  group('同一通知更新', () {
    test('完全相同重复投递：不产生第二条', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-same', text: '同一句话'),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-same', text: '同一句话'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.duplicated, 1);
      expect(store.messages.length, 1);
    });

    test('同一通知标识新增第二条消息：就地扩展，两条都能看到', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-chat',
          text: '第一条消息内容',
          conversationTitle: '测试群A',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '第一条消息内容', sender: '成员甲'),
          ],
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-chat',
          text: '第二条消息内容',
          conversationTitle: '测试群A',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '第一条消息内容', sender: '成员甲'),
            CapturedMessageLine(text: '第二条消息内容', sender: '成员乙'),
          ],
        ),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.extended, 1);
      expect(report.added, 0);
      expect(store.messages.length, 1);
      final Arrangement message = store.messages.single;
      expect(message.messageLines.length, 2);
      expect(message.messageLines[1].text, '第二条消息内容');
      expect(message.originalText, contains('第一条消息内容'));
      expect(message.originalText, contains('第二条消息内容'));
      expect(message.notificationRevision, 0, reason: '同一条消息就地扩展，不另立记录');
    });

    test('同一通知正文被替换：旧记录保留，新内容另存并可见', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-replace', text: '包裹正在派送'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-replace', text: '包裹已送达，放在门口'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.superseded, 1);
      expect(store.messages.length, 2);
      final Arrangement oldOne = store.byMessageId(oldId)!;
      expect(oldOne.originalText, '包裹正在派送', reason: '旧内容不能清空');
      final Arrangement fresh =
          store.messages.firstWhere((Arrangement m) => m.id != oldId);
      expect(fresh.originalText, '包裹已送达，放在门口');
      expect(fresh.messageState, MessageState.pending);
      expect(fresh.notificationRevision, 1);
    });

    test('不同通知标识但正文相同：不误判为同一条', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-a', text: '收到'),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-b', text: '收到'),
      ];
      expect((await ingest.pull()).added, 1);
      expect(store.messages.length, 2);
    });

    test('相同文字在不同时间再次出现：超过时间窗就是两条', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          text: '好的',
          postedAt: DateTime(2026, 11, 29, 9, 0),
        ),
      ];
      expect((await ingest.pull()).added, 1);

      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: null,
          text: '好的',
          postedAt: DateTime(2026, 11, 29, 15, 0),
        ),
      ];
      expect((await ingest.pull()).added, 1);
      expect(store.messages.length, 2);
    });

    test('已处理的消息收到更新：旧记录状态不变，新内容另存为待处理', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-processed', text: '原内容'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;
      expect(await store.markProcessed(oldId), isTrue);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-processed', text: '完全不同的新内容'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      final Arrangement oldOne = store.byMessageId(oldId)!;
      expect(oldOne.messageState, MessageState.processed, reason: '不能把已处理打回待处理');
      expect(oldOne.originalText, '原内容');
      final Arrangement fresh =
          store.messages.firstWhere((Arrangement m) => m.id != oldId);
      expect(fresh.messageState, MessageState.pending);
      expect(fresh.originalText, '完全不同的新内容');
    });

    test('已转清单的消息收到更新：旧安排不受影响，也不会重复生成安排', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-converted', text: '明天交高数作业'),
      ];
      expect((await ingest.pull()).added, 1);
      final String oldId = store.messages.single.id;
      final Arrangement? arrangement = await store.convert(
        oldId,
        type: ArrangementType.task,
        title: '交高数作业',
      );
      expect(arrangement, isNotNull);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-converted', text: '作业改到后天交'),
      ];
      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      final Arrangement oldOne = store.byMessageId(oldId)!;
      expect(oldOne.arrangementState, ArrangementState.active);
      expect(oldOne.arrangementTitle, '交高数作业');
      expect(oldOne.messageState, MessageState.processed);
      // 旧安排只有一条；新消息没有自动生成安排。
      expect(store.activeCount, 1);
      final Arrangement fresh =
          store.messages.firstWhere((Arrangement m) => m.id != oldId);
      expect(fresh.arrangementState, ArrangementState.none);
    });

    test('重启后新旧内容与处理状态保持一致，再投递同一通知不新增', () async {
      final NotificationIngest first = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-restart', text: '第一版'),
      ];
      expect((await first.pull()).added, 1);
      final String oldId = store.messages.single.id;
      await store.markProcessed(oldId);

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-restart', text: '第二版'),
      ];
      expect((await first.pull()).added, 1);

      // 「重启」：从同一个仓储重新装载，换一个新的 ingest 实例。
      final NotificationIngest second = await boot();
      expect(store.messages.length, 2);
      expect(store.byMessageId(oldId)!.messageState, MessageState.processed);
      expect(
        store.messages.where((Arrangement m) => m.messageState == MessageState.pending),
        hasLength(1),
      );

      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-restart', text: '第二版'),
      ];
      final NotificationIngestReport again = await second.pull();
      expect(again.duplicated, 1);
      expect(store.messages.length, 2);
    });
  });

  // -------------------------------------------------------------------------
  // 三、暂存交接到数据库
  // -------------------------------------------------------------------------
  group('暂存确认与重试', () {
    test('写库失败：暂存不删，恢复后能重试成功且不重复', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-fail', text: '写不进去的一条'),
      ];
      repository.failWrites = true;

      final NotificationIngestReport failed = await ingest.pull();
      expect(failed.ok, isTrue);
      expect(failed.failed, 1);
      expect(store.messages, isEmpty);
      expect(gateway.queue, hasLength(1), reason: '没写库就不能确认删除');
      expect(gateway.ackedIds, isEmpty);

      repository.failWrites = false;
      final NotificationIngestReport retried = await ingest.pull();
      expect(retried.added, 1);
      expect(store.messages.length, 1);
      expect(gateway.queue, isEmpty, reason: '成功后应确认删除');
    });

    test('写库成功但确认失败：报告如实说，下一次不重复入库', () async {
      final NotificationIngest ingest = await boot();
      gateway.ackError = StateError('文件被占用');
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-ackfail', text: '已经写进库了'),
      ];

      final NotificationIngestReport first = await ingest.pull();
      expect(first.added, 1);
      expect(first.retryPending, 1);
      expect(store.messages.length, 1);
      expect(gateway.queue, hasLength(1), reason: '确认失败，暂存项还在');

      gateway.ackError = null;
      final NotificationIngestReport second = await ingest.pull();
      expect(second.duplicated, 1);
      expect(store.messages.length, 1, reason: '重放不能多出一条');
      expect(gateway.queue, isEmpty);
    });

    test('确认只删名单里的项：处理旧批次不会误删新通知', () async {
      final FakeNotificationListenerGateway fake = FakeNotificationListenerGateway();
      fake.queue = <CapturedNotification>[
        capturedNotification(key: 'old', text: '旧批次'),
        capturedNotification(key: 'new', text: '新到达'),
      ];
      final NotificationDrainResult drained = await fake.drain();
      final String oldId = drained.items.first.entryId!;
      final String newId = drained.items.last.entryId!;

      final NotificationAckResult ackResult = await fake.ack(<String>[oldId]);

      expect(ackResult.deleted, <String>[oldId]);
      expect(fake.queue.map((CapturedNotification c) => c.key), <String>['new']);
      expect(fake.ackedIds, <String>[oldId]);
      expect(newId, isNot(oldId));
    });

    test('一条损坏记录不阻塞其他正常记录，损坏条数如实上报', () async {
      final NotificationIngest ingest = await boot();
      gateway.corrupt = 2;
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-ok', text: '正常的一条'),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      expect(report.corrupt, 2);
      expect(report.summary, contains('无法读取'));
      expect(store.messages.length, 1);
    });

    test('同步当前通知也走「写库后再确认」', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(key: 'k-sync', text: '通知栏里现存的'),
      ];

      final NotificationIngestReport report = await ingest.syncActive();

      expect(report.added, 1);
      expect(gateway.queue, isEmpty);
      expect(gateway.ackedIds, hasLength(1));
    });

    test('队列读不出时整体报错，不假装成功', () async {
      final NotificationIngest ingest = await boot();
      gateway.drainError = StateError('channel broken');

      final NotificationIngestReport report = await ingest.pull();

      expect(report.ok, isFalse);
      expect(report.error, contains('StateError'));
      expect(store.messages, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // 四、容量、升级与界面
  // -------------------------------------------------------------------------
  group('容量与升级', () {
    test('长正文不截断：6 万字的系统正文原样保存', () {
      final String longText = List<String>.generate(
        600,
        (int i) => '第 $i 段：' + ('考试注意事项 ' * 20),
      ).join('\n');
      expect(longText.length, greaterThan(40000));

      final NotificationMessageDraft draft = draftOf(
        capturedNotification(title: '长通知', text: longText),
      )!;

      expect(draft.body, longText);
      expect(draft.body.length, longText.length);
    });

    test('原生容量上限与逐条暂存写在代码里', () {
      final String spool = File(
        'android/app/src/main/kotlin/cn/edu/cumt/taskflow/NotificationSpool.kt',
      ).readAsStringSync();
      // 容量判定的常量与算法搬到了 SpoolRules.kt（纯逻辑，能在 JVM 上测）。
      // 这里仍然逐项确认数值没被悄悄改大。
      final String rules = File(
        'android/app/src/main/kotlin/cn/edu/cumt/taskflow/SpoolRules.kt',
      ).readAsStringSync();

      // 64 KiB 单条 / 4 MiB 总量：超限丢弃并计数，不截断。
      expect(rules.contains('MAX_LINE_BYTES = 64 * 1024'), isTrue);
      expect(rules.contains('MAX_SPOOL_BYTES = 4L * 1024L * 1024L'), isTrue);
      expect(rules.contains('MAX_ENTRIES = 512'), isTrue);
      expect(spool.contains('SpoolRules.MAX_LINE_BYTES'), isTrue);
      // 每条一个文件 + 逐条确认，才可能「写库失败不丢、确认失败不重复」。
      expect(spool.contains('ENTRY_SUFFIX'), isTrue);
      expect(spool.contains('fun ack('), isTrue);
      expect(spool.contains('fun drainEntries('), isTrue);
      // 绝不能把明文写进暂存。
      expect(spool.contains('seal('), isTrue);
    });

    test('v6 旧库升到 v7：旧行逐条消息为 NULL，原文可读且不回填', () async {
      final Database db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(db.close);
      for (final String statement in kCreateTableStatements) {
        await db.execute(statement);
      }
      // 把新列拆掉，模拟 v6 的表结构。
      for (final String column in <String>[
        'notification_messages',
        'notification_extra_text',
        'notification_revision',
        'notification_key',
        'body_merged',
      ]) {
        await db.execute('ALTER TABLE ${Tables.arrangements} DROP COLUMN $column');
      }
      await db.insert(Tables.arrangements, <String, Object?>{
        'id': 'old-1',
        'message_id': 'old-1',
        'original_text': '旧版本收进来的原文',
        'message_summary': '旧摘要',
        'notification_title': '旧标题',
        'capture_channel': 'notification',
        'message_state': 'pending',
        'arrangement_state': 'none',
        'legacy_priority': 'medium',
        'legacy_category': 'personal',
        'created_at': '2026-11-01T10:00:00.000',
        'updated_at': '2026-11-01T10:00:00.000',
      });

      await runMigrations(db, from: 6, to: 7);

      final List<Map<String, Object?>> rows = await db.query(
        Tables.arrangements,
        where: 'id = ?',
        whereArgs: <Object?>['old-1'],
      );
      expect(rows.single['original_text'], '旧版本收进来的原文');
      expect(
        rows.single['notification_messages'],
        isNull,
        reason: '历史数据没有逐条记录，必须保持 NULL，不能伪造',
      );
      expect(rows.single['notification_revision'], 0);
      expect(rows.single['body_merged'], 0);

      // 可重复执行：再跑一遍不报错、不覆盖。
      await runMigrations(db, from: 6, to: 7);
      final List<Map<String, Object?>> again = await db.query(
        Tables.arrangements,
        where: 'id = ?',
        whereArgs: <Object?>['old-1'],
      );
      expect(again.single['original_text'], '旧版本收进来的原文');
    });

    test('升级后仍能继续收新通知', () async {
      final NotificationIngest ingest = await boot();
      gateway.queue = <CapturedNotification>[
        capturedNotification(
          key: 'k-after-upgrade',
          text: '升级后的一条',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '升级后的一条', sender: '张三'),
          ],
        ),
      ];

      final NotificationIngestReport report = await ingest.pull();

      expect(report.added, 1);
      final Arrangement message = store.messages.single;
      expect(message.messageLines.single.sender, '张三');
      expect(message.notificationKey, 'k-after-upgrade');
    });
  });

  // -------------------------------------------------------------------------
  // 五、界面：逐条展示与多位发送人
  // -------------------------------------------------------------------------
  group('界面展示', () {
    Future<void> pumpDetail(WidgetTester tester, Arrangement message) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MessageDetailSheet(message: message),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Arrangement messageWith({
      required List<MessageLine> lines,
      bool linesUnknown = false,
      MessageOrigin? origin,
    }) {
      return Arrangement(
        id: 'm-1',
        messageId: 'm-1',
        originalText: lines.map((MessageLine l) => l.text).join('\n'),
        messageSummary: '明天上午考试',
        notificationTitle: '测试群A',
        origin: origin ??
            const MessageOrigin(
              app: MessageSource.wechat,
              type: MessageSourceType.group,
              groupName: '测试群A',
              sender: null,
              multipleSenders: true,
            ),
        captureChannel: CaptureChannel.notification,
        receivedAt: DateTime(2026, 11, 29, 10, 2),
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
        messageLines: lines,
        messageLinesUnknown: linesUnknown,
      );
    }

    testWidgets('详情页按顺序逐条显示发送人、时间与正文', (WidgetTester tester) async {
      final Arrangement message = messageWith(
        lines: <MessageLine>[
          MessageLine(
            text: '明天上午考试。',
            sender: '张三',
            sentAt: DateTime(2026, 11, 29, 10, 0),
          ),
          MessageLine(
            text: '考试地点改到 A101。',
            sender: '李四',
            sentAt: DateTime(2026, 11, 29, 10, 1),
          ),
        ],
      );

      await pumpDetail(tester, message);

      expect(find.text('系统通知里的 2 条消息（按系统给出的顺序）'), findsOneWidget);
      expect(find.text('张三'), findsOneWidget);
      expect(find.text('李四'), findsOneWidget);
      expect(find.text('明天上午考试。'), findsOneWidget);
      expect(find.text('考试地点改到 A101。'), findsOneWidget);
      // 来源块里必须是「多位发送人」，不能挑一个人代表全部。
      expect(find.text('多位发送人'), findsOneWidget);
    });

    testWidgets('缺发送人与缺时间都写「未提供」，不冒充', (WidgetTester tester) async {
      final Arrangement message = messageWith(
        lines: <MessageLine>[MessageLine(text: '一条没有发送人和时间的消息')],
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '测试群A',
        ),
      );

      await pumpDetail(tester, message);

      expect(find.text('发送人未提供'), findsWidgets);
      expect(find.text('时间未提供'), findsWidgets);
    });

    testWidgets('历史数据写明「当时没有逐条记录」，不反推', (WidgetTester tester) async {
      final Arrangement message = messageWith(
        lines: const <MessageLine>[],
        linesUnknown: true,
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '测试群A',
        ),
      );
      // 原文由外部保留，界面要能读到。
      final Arrangement withText = message.copyWith(originalText: '升级前收到的一段原文');

      await pumpDetail(tester, withText);

      expect(find.text('升级前收到的一段原文'), findsOneWidget);
      expect(find.textContaining('历史数据'), findsOneWidget);
    });

    testWidgets('卡片来源行在多位发送人时显示「多位发送人」', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: MessageOriginLine(
              origin: MessageOrigin(
                app: MessageSource.wechat,
                type: MessageSourceType.group,
                groupName: '测试群A',
                multipleSenders: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('多位发送人'), findsOneWidget);
      expect(find.textContaining('张三'), findsNothing);
    });
  });
}
