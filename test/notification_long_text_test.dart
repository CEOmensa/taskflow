import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/data/local/app_database.dart';
import 'package:taskflow/data/local/arrangement_mapper.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_title.dart';
import 'package:taskflow/data/repositories/sqlite_repositories.dart';
import 'package:taskflow/design_system/components/app_bottom_sheet.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/inbox_message.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';
import 'support/workbench_nav.dart';

/// 长正文展示与标题生成（2026-11-29）。
///
/// 三组断言分别对应需求的三段：
///
/// 1. **正文不能少字**：系统在同一份 extras 里可能同时给 `bigText`、`text`、
///    `textLines` 和 `MessagingStyle` 的消息行，取哪一段必须由「谁更完整」
///    决定，而不是写死优先级；
/// 2. **标题不是来源**：通知标题常常是发送人 / 群名，不能当消息摘要；
///    摘要要么用应用给的真标题，要么从正文里提，提不出就用正文开头；
/// 3. **原文不改写**：详情页、转清单面板、重启之后，正文与来源都逐字一致。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 29, 12, 30);

  setUpAll(sqfliteFfiInit);

  // ---------------------------------------------------------------------------
  group('正文完整性：取系统提供的最完整一段', () {
    test('bigText 比 text 长：整段 bigText 都保存，空行不丢', () {
      const String longBody = '第一段：明天上午 8:00 在 A101 集合，带学生证。\n'
          '\n'
          '第二段：考试范围是第三章到第五章。\n'
          '第三段：迟到 15 分钟不得入场。';
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: '李四',
          text: '第一段：明天上午 8:00 在 A101 集合，带学生证。',
          bigText: longBody,
          conversationTitle: '李四',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(
              text: '第一段：明天上午 8:00 在 A101 集合，带学生证。',
              sender: '李四',
            ),
          ],
        ),
      );

      expect(draft, isNotNull);
      expect(draft!.body, longBody);
      // 段间空行是原文的一部分，不能被"整理"掉。
      expect(draft.body.contains('\n\n'), isTrue);
    });

    test('text 比 bigText 长（罕见）：取更长的那段，不写死 bigText 优先', () {
      const String full = '第一行完整内容\n第二行也在 text 里\n第三行同样';
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: '通知',
          bigText: '第一行',
          text: full,
        ),
      );

      expect(draft!.body, full);
    });

    test('群聊 MessagingStyle 两条：text 只有最后一条，正文要含全部消息行', () {
      // 2026-11-29 在 Android 14 模拟器实测：两条消息的群通知
      // android.text = "第二条消息内容"，android.messages = 2 条。
      // 旧实现优先取 text，前一条就此消失。
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: '测试群A: 成员乙',
          text: '第二条消息内容',
          conversationTitle: '测试群A',
          messages: <CapturedMessageLine>[
            CapturedMessageLine(text: '第一条消息内容', sender: '成员甲'),
            CapturedMessageLine(text: '第二条消息内容', sender: '成员乙'),
          ],
        ),
      );

      expect(draft, isNotNull);
      expect(draft!.body, '第一条消息内容\n第二条消息内容');
      expect(draft.origin.groupName, '测试群A');
      // V2.18：两条消息两个发送人，不再拿最后一条的发送人代表全部。
      expect(draft.origin.sender, isNull);
      expect(draft.origin.multipleSenders, isTrue);
      expect(draft.origin.type, MessageSourceType.group);
      expect(draft.messageLines.length, 2);
      expect(draft.messageLines.first.sender, '成员甲');
      expect(draft.messageLines.last.sender, '成员乙');
    });

    test('系统只给了截断正文：原样保存，不补写、不猜后半句', () {
      const String clipped = '李四：明天高数作业记得交到第三章，别交错了，还有…';
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(title: '李四', text: clipped),
      );

      expect(draft, isNotNull);
      expect(draft!.body, clipped);
      expect(draft.body.length, clipped.length);
      // 截断痕迹保留：用户一眼能看出系统只给到这里。
      expect(draft.body.endsWith('…'), isTrue);
    });

    test('多行 textLines：中间的空行保留，首尾空行去掉', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(
          title: '收件箱',
          text: null,
          textLines: const <String>['', '第一条：作业提醒', '', '第二条：实验报告', ''],
        ),
      );

      expect(draft!.body, '第一条：作业提醒\n\n第二条：实验报告');
    });

    test('只有标题、没有任何正文：不生成消息', () {
      final NotificationMessageDraft? draft = draftOf(
        capturedNotification(title: '一条空壳通知', text: null),
      );

      expect(draft, isNull);
    });
  });

  // ---------------------------------------------------------------------------
  group('标题角色：发送人 / 群名 / 主题', () {
    test('标题就是发送人：不当摘要，发送人仍由结构字段给出', () {
      final CapturedNotification captured = capturedNotification(
        title: '李四',
        text: '明天高数作业记得交到第三章',
        conversationTitle: '李四',
        messages: <CapturedMessageLine>[
          CapturedMessageLine(text: '明天高数作业记得交到第三章', sender: '李四'),
        ],
      );

      expect(
        titleRoleOf(captured, sender: '李四', groupName: '李四', appLabel: '微信'),
        NotificationTitleRole.sender,
      );

      final NotificationMessageDraft draft = draftOf(captured)!;
      expect(draft.summary, '明天高数作业记得交到第三章');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
      // 原始标题原样留着，详情页会把它作为来源信息展示。
      expect(draft.notificationTitle, '李四');
      expect(draft.origin.sender, '李四');
    });

    test('标题就是群名：不当摘要', () {
      final CapturedNotification captured = capturedNotification(
        title: '2024级高数A班学习交流群',
        text: '明天交作业',
        conversationTitle: '2024级高数A班学习交流群',
      );

      expect(
        titleRoleOf(captured, groupName: '2024级高数A班学习交流群', appLabel: '微信'),
        NotificationTitleRole.conversation,
      );
      expect(draftOf(captured)!.summary, '明天交作业');
    });

    test('标题是「群名: 发送人」拼接：判为来源拼接，不当摘要', () {
      final CapturedNotification captured = capturedNotification(
        title: '测试群A: 成员乙',
        text: '第二条消息内容',
        conversationTitle: '测试群A',
        messages: <CapturedMessageLine>[
          CapturedMessageLine(text: '第二条消息内容', sender: '成员乙'),
        ],
      );

      expect(
        titleRoleOf(captured, sender: '成员乙', groupName: '测试群A', appLabel: '微信'),
        NotificationTitleRole.senderInGroup,
      );
      expect(draftOf(captured)!.summary, isNot(contains('成员乙')));
    });

    test('标题是应用名（微信）：既不是群名也不是摘要', () {
      final CapturedNotification captured =
          capturedNotification(title: '微信', text: '李四：在吗');

      expect(
        titleRoleOf(captured, appLabel: '微信'),
        NotificationTitleRole.appLabel,
      );
      expect(draftOf(captured)!.summary, '在吗');
    });

    test('标题是普通主题：直接当摘要，不动正文', () {
      final CapturedNotification captured = capturedNotification(
        packageName: 'com.chaoxing.mobile',
        title: '关于 2024 级高数期中考试的通知',
        text: '时间：周五 8:00-10:00，地点 A101。',
      );

      expect(
        titleRoleOf(captured, appLabel: '学习通'),
        NotificationTitleRole.subject,
      );

      final NotificationMessageDraft draft = draftOf(captured)!;
      expect(draft.summary, '关于 2024 级高数期中考试的通知');
      expect(draft.summarySource, BrowsingTitleSource.systemTitle);
      expect(draft.body, '时间：周五 8:00-10:00，地点 A101。');
    });

    test('聊天类应用的短标题（像人名）：从正文取标题，不拿它当摘要', () {
      // 私聊里系统只给「标题=联系人、text=消息」，没有 MessagingStyle，
      // 无法可靠区分人名与群名——那就两个都不写进来源，摘要改从正文取。
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(title: '小明', text: '明天交作业'),
      )!;

      expect(draft.summary, '明天交作业');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
      expect(draft.origin.sender, isNull, reason: '拿不准就不填，不能猜');
      expect(draft.origin.groupName, isNull);
      expect(draft.notificationTitle, '小明');
    });

    test('非聊天类应用的短标题（像人名）：同样不当摘要，改从正文取', () {
      // 2026-11-29 模拟器复现：`cmd notification post` 投递的通知来自
      // com.android.shell，标题「小明」、正文「明天考试注意事项：…」。
      // 旧规则只对聊天类应用保留这层判断，Shell 这种应用会把「小明」
      // 直接印在卡片标题上——正是需求里点名要避免的那种。
      // category 也是 null：`cmd notification post` 不写 category。
      final CapturedNotification captured = capturedNotification(
        title: '小明',
        text: '明天考试注意事项：带学生证和 2B 铅笔。',
        category: null,
      );

      expect(
        titleRoleOf(captured, appLabel: 'Shell'),
        NotificationTitleRole.shortLabel,
      );

      final NotificationMessageDraft draft = draftOf(captured)!;
      expect(draft.summary, '明天考试注意事项');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
      // 原始标题照旧留着当来源信息，不参与摘要。
      expect(draft.notificationTitle, '小明');
      expect(draft.origin.sender, isNull, reason: '长得像人名不是证据');
    });

    test('非聊天类应用的长标题仍是主题：不被短标签规则误伤', () {
      // 没有任何主题词，但它是完整的一句话，撑得住当标题。
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          packageName: 'com.chaoxing.mobile',
          title: '图书馆周三下午闭馆检修',
          text: '请同学们提前借还图书。',
          category: null,
        ),
      )!;

      expect(draft.summary, '图书馆周三下午闭馆检修');
      expect(draft.summarySource, BrowsingTitleSource.systemTitle);
    });

    test('短标签 + 正文提不出主题：用正文开头，不退回人名', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '小明',
          text: '好的我知道了',
          category: null,
        ),
      )!;

      expect(draft.summary, '好的我知道了');
      expect(draft.summarySource, BrowsingTitleSource.bodyOpening);
    });
  });

  group('标题生成：主题提取与兜底', () {
    test('正文里有明确主题：截到第一个标点的那半句', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: null,
          text: '明天考试注意事项：带学生证、2B 铅笔，提前 20 分钟入场。',
        ),
      )!;

      expect(draft.summary, '明天考试注意事项');
      expect(draft.summarySource, BrowsingTitleSource.bodyTopic);
    });

    test('主题在第二句：跳过没有主题词的第一句', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: null,
          text: '各位同学请注意，明天开会讨论毕业设计。',
        ),
      )!;

      expect(draft.summary, '明天开会讨论毕业设计');
    });

    test('提不出主题：用正文开头，超过 30 字才截断', () {
      const String body =
          '我们那时候都说好了要一起过去看看，结果最后谁也没有动身，事情就这样搁下了';
      final NotificationMessageDraft draft =
          draftOf(capturedNotification(title: null, text: body))!;

      expect(draft.summarySource, BrowsingTitleSource.bodyOpening);
      expect(draft.summary.length, 31);
      expect(draft.summary.endsWith('…'), isTrue);
      expect(draft.body, body, reason: '标题截断不能影响原文');
    });

    test('时间里的冒号不切句：标题不会变成「00 在 A101 集合」', () {
      // 2026-11-29 模拟器实见：'第一段：明天上午 8:00 在 A101 集合'
      // 被冒号切成 '明天上午 8' / '00 在 A101 集合'，后半句含「集合」，
      // 于是列表标题成了「00 在 A101 集合」。
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: '长文测试',
          bigText: '第一段：明天上午 8:00 在 A101 集合，带学生证。\n\n'
              '第二段：考试范围是第三章到第五章。',
          text: '第一段：明天上午 8:00 在 A101 集合，带学生证。',
          category: null,
        ),
      )!;

      expect(draft.summary, '明天上午 8:00 在 A101 集合');
    });

    test('以时间开头：19:30 开会整体当标题，不把「19」当说话人', () {
      final NotificationMessageDraft draft = draftOf(
        capturedNotification(
          title: null,
          text: '19:30 开会，地点 A101。',
          category: null,
        ),
      )!;

      expect(draft.summary, '19:30 开会');
    });

    test('标题只是辅助：原文的换行、标点、空白一个字不动', () {
      const String body = '  第一行前有两个空格\n\n倒数第二行\n\n';
      final NotificationMessageDraft draft =
          draftOf(capturedNotification(title: '群公告', text: body))!;

      expect(draft.body, body);
      expect(draft.summary, isNotEmpty);
      expect(draft.summary, isNot(body));
    });
  });

  // ---------------------------------------------------------------------------
  group('持久化：重启后原文与来源不变', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() async {
      await AppDatabase.instance?.close();
      tempDir = await Directory.systemTemp.createTemp('taskflow_longtext');
      dbPath = '${tempDir.path}/taskflow.db';
    });

    tearDown(() async {
      await AppDatabase.instance?.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<AppDatabase> openDb() => AppDatabase.open(
          password: '',
          path: dbPath,
          factory: databaseFactoryFfi,
        );

    test('原文（含空行）、系统原始标题、来源四件套都原样读回', () async {
      const String body = '第一行：明天考试注意事项\n\n第三行：带学生证\n';
      const Arrangement message = Arrangement(
        id: 'msg-long-1',
        messageId: 'msg-long-1',
        originalText: body,
        messageSummary: '明天考试注意事项',
        notificationTitle: '小明',
        origin: MessageOrigin(
          app: MessageSource.wechat,
          appName: '微信',
          type: MessageSourceType.direct,
          groupName: '小明',
          sender: '小明',
        ),
        captureChannel: CaptureChannel.notification,
        messageState: MessageState.pending,
        arrangementState: ArrangementState.none,
      );

      final AppDatabase first = await openDb();
      await SqliteArrangementRepository(SqliteDatabaseContext(first.db))
          .save(message);
      await first.close();

      // 重新打开同一个库文件：模拟杀掉进程后重启。
      final AppDatabase second = await openDb();
      final Arrangement? loaded =
          await SqliteArrangementRepository(SqliteDatabaseContext(second.db))
              .findMessage('msg-long-1');

      expect(loaded, isNotNull);
      expect(loaded!.originalText, body);
      expect(loaded.notificationTitle, '小明');
      expect(loaded.messageSummary, '明天考试注意事项');
      expect(loaded.captureChannel, CaptureChannel.notification);
      expect(loaded.origin!.sender, '小明');
      expect(loaded.origin!.groupName, '小明');
      expect(loaded.origin!.appName, '微信');
    });

    test('DB 往返：notification_title 缺失时读成空串，不报错', () async {
      final AppDatabase database = await openDb();
      await database.db.insert('arrangements', <String, Object?>{
        'id': 'manual-1',
        'message_state': 'processed',
        'arrangement_state': 'active',
        'created_at': DateTime(2026, 11, 29).toIso8601String(),
        'updated_at': DateTime(2026, 11, 29).toIso8601String(),
      });

      final List<Map<String, Object?>> rows = await database.db
          .query('arrangements', where: 'id = ?', whereArgs: <Object?>['manual-1']);
      final Arrangement loaded = arrangementFromRow(rows.single);
      expect(loaded.notificationTitle, '');
    });
  });

  // ---------------------------------------------------------------------------
  group('转为清单：原文仍可查、不重复生成安排', () {
    late FakeNotificationListenerGateway gateway;
    late InMemoryNotificationReceiptRepository receipts;
    late FailingArrangementRepository repository;

    setUp(() async {
      gateway = FakeNotificationListenerGateway();
      receipts = InMemoryNotificationReceiptRepository();
      // 同库语义：事务里写的回执，下一次去重查询必须读得到。
      repository = FailingArrangementRepository(receiptTarget: receipts);
      ArrangementStore.instance.resetForTest();
      NotificationIngest.detachForTest();
      await ArrangementStore.instance.loadFromRepository(
        repository,
        seedIfEmpty: const <Arrangement>[],
      );
    });

    tearDown(() {
      ArrangementStore.instance.resetForTest();
      ArrangementStore.instance.detachRepositoryForTest();
      NotificationIngest.detachForTest();
    });

    test('收一条 → 转清单 → 再收同一条：不新增安排，原文不动', () async {
      const String body = '李四：明天考试注意事项\n第二行：8:00 开始';
      final CapturedNotification captured = capturedNotification(
        key: 'k-long-convert',
        title: '2024级高数A班学习交流群',
        text: body,
      );
      final NotificationIngest ingest = NotificationIngest(
        gateway: gateway,
        receipts: receipts,
        store: ArrangementStore.instance,
        clock: () => fixedNow,
      );

      gateway.queue = <CapturedNotification>[captured];
      final NotificationIngestReport first = await ingest.pull();
      expect(first.added, 1);

      final Arrangement message = ArrangementStore.instance.messages.single;
      expect(message.originalText, body);
      expect(message.notificationTitle, '2024级高数A班学习交流群');

      final Arrangement? created = await ArrangementStore.instance.convert(
        message.id,
        type: ArrangementType.task,
        title: '明天考试注意事项',
      );
      expect(created, isNotNull);
      expect(created!.originalText, body);
      expect(created.messageId, message.id);

      // 系统重连后又投递了一次同一条通知：应该被回执拦住。
      gateway.queue = <CapturedNotification>[captured];
      final NotificationIngestReport again = await ingest.pull();
      expect(again.added, 0);
      expect(again.duplicated, 1);

      // 安排只有一条，消息只有一条，原文与系统标题都没被改写。
      final List<Arrangement> active = ArrangementStore.instance.all
          .where((Arrangement a) => a.arrangementState == ArrangementState.active)
          .toList();
      expect(active.length, 1);
      expect(ArrangementStore.instance.messages.length, 1);
      expect(
        ArrangementStore.instance.messages.single.originalText,
        body,
        reason: '转清单 / 重复收取都不该覆盖已保存的原文',
      );
    });
  });

  // ---------------------------------------------------------------------------
  group('详情页：完整正文与标题分区', () {
    const String longBody = '第一行：明天考试注意事项\n'
        '\n'
        '第二行：时间 8:00-10:00，地点 A101。\n'
        '第三行：请带学生证和 2B 铅笔，迟到 15 分钟不得入场。\n'
        '第四行：这条正文很长，长到必须在详情面板里滚动才能看完。\n'
        '第五行：以上内容仅用于测试。';

    setUp(() {
      AppClock.use(() => fixedNow);
      AppTicker.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      ArrangementStore.instance.resetForTest();
    });

    tearDown(() {
      AppClock.reset();
      AppTicker.instance.resetForTest();
      DemoInboxStore.instance.resetForTest();
      DemoTaskStore.instance.resetForTest();
      ArrangementStore.instance.resetForTest();
      NotificationIngest.detachForTest();
    });

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> insertLongMessage({String summary = '明天考试注意事项'}) async {
      await ArrangementStore.instance.insertMessage(
        0,
        InboxMessage(
          id: 'notif-long-1',
          origin: const MessageOrigin(
            app: MessageSource.wechat,
            appName: '微信',
            type: MessageSourceType.direct,
            sender: '小明',
          ),
          summary: summary,
          detail: longBody,
          receivedAt: fixedNow,
          status: MessageStatus.review,
          notificationTitle: '小明',
        ),
        captureChannel: CaptureChannel.notification,
      );
    }

    Future<void> openDetail(WidgetTester tester) async {
      tester.binding.platformDispatcher.localeTestValue =
          const Locale('zh', 'CN');
      addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();
      await openWorkbenchTab(tester, '消息');
      await settle(tester);

      final Finder card = find.text('明天考试注意事项').first;
      await tester.ensureVisible(card);
      await settle(tester);
      await tester.tap(card);
      await settle(tester);
      expect(find.byType(AppBottomSheet), findsOneWidget);
    }

    testWidgets('长正文逐字渲染，换行与空行都在，且能滚动', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await insertLongMessage();
      await openDetail(tester);

      final SelectableText body =
          tester.widget<SelectableText>(find.byType(SelectableText).first);
      expect(body.data, longBody, reason: '详情必须显示系统给的完整正文');

      final Finder scrollable = find.ancestor(
        of: find.byType(SelectableText),
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsWidgets, reason: '长正文要在面板里滚动查看');

      final ScrollableState state = tester.state<ScrollableState>(
        scrollable.first,
      );
      expect(
        state.position.maxScrollExtent,
        greaterThan(0),
        reason: '正文比一屏长，应当有可滚动距离',
      );
    });

    testWidgets('通知来源写明「内容来自系统通知，可能不完整」', (WidgetTester tester) async {
      await insertLongMessage();
      await openDetail(tester);

      expect(
        find.textContaining('内容来自系统通知，可能不完整'),
        findsOneWidget,
      );
      expect(
        find.textContaining('不会读取应用内部的完整聊天记录'),
        findsOneWidget,
      );
    });

    testWidgets('系统原始标题与本地生成标题分开显示，不合并成一行', (
      WidgetTester tester,
    ) async {
      await insertLongMessage();
      await openDetail(tester);

      expect(find.text('系统标题'), findsOneWidget);
      expect(find.text('小明'), findsWidgets);
      expect(find.text('列表标题'), findsOneWidget);
      expect(find.text('明天考试注意事项'), findsWidgets);
      expect(
        find.textContaining('原文没有被它覆盖或改写'),
        findsOneWidget,
      );
    });

    testWidgets('转清单面板里仍能看到完整原文，名称可改', (WidgetTester tester) async {
      await insertLongMessage();
      await openDetail(tester);

      final Finder convertButton = find
          .descendant(
            of: find.byType(AppBottomSheet),
            matching: find.text('转为清单'),
          )
          .first;
      // 长正文把面板撑长了，「转为清单」可能在可视区外：
      // 不先滚动到位，tap 会点在空白处，面板根本不会切过去。
      await tester.ensureVisible(convertButton);
      await settle(tester);
      await tester.tap(convertButton);
      await tester.pumpAndSettle();

      // 转清单面板「原消息」区块照抄原文（这里按 trim 后的内容显示）。
      expect(find.text('原消息'), findsOneWidget);
      expect(find.text(longBody.trim()), findsOneWidget);
      // 名称输入框预填本地生成的标题，用户可以改。
      expect(
        find.widgetWithText(TextFormField, '明天考试注意事项'),
        findsOneWidget,
      );
    });
  });
}
