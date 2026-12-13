import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:taskflow/data/local/database_schema.dart';
import 'package:taskflow/data/local/migrations.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_content_policy.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_review_repository.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

class FailingReview implements NotificationReviewRepository {
  @override
  Future<void> hold(
    String id,
    CapturedNotification c,
    NotificationDecision d,
  ) async => throw StateError('write failure');
  @override
  Future<List<HeldNotification>> load() async => <HeldNotification>[];
  @override
  Future<void> remove(String id) async {}
}

void main() {
  test('内容分类优先保留明确事项，模糊内容待确认', () {
    final cases = <String, NotificationDisposition>{
      '大家晚上好，周五前提交实验报告': NotificationDisposition.visible,
      '高等数学期末考试安排：12月20日14:00，A301': NotificationDisposition.visible,
      '请完成课程调查': NotificationDisposition.visible,
      '晚上聚餐欢迎参加': NotificationDisposition.visible,
      '收到！': NotificationDisposition.filtered,
      '考试辛苦了': NotificationDisposition.review,
      '下周可能有作业': NotificationDisposition.review,
      '下周要交作业吗？': NotificationDisposition.review,
      '不用提交实验报告': NotificationDisposition.review,
      '请不要提交实验报告': NotificationDisposition.review,
      '作业已经完成': NotificationDisposition.review,
      '考试已经结束': NotificationDisposition.review,
      '本周不用交作业，周五前提交实验报告': NotificationDisposition.visible,
      '考试可能延期，请在周五前上传报告': NotificationDisposition.visible,
      '期末考试，周五举行': NotificationDisposition.visible,
      '[图片]': NotificationDisposition.review,
      '考试交流群': NotificationDisposition.review,
      '记得明天带电脑': NotificationDisposition.visible,
      '记得': NotificationDisposition.visible,
      '记得带电脑吗？': NotificationDisposition.visible,
      '记得不用提交报告': NotificationDisposition.visible,
      '早上好': NotificationDisposition.filtered,
      '在吗？': NotificationDisposition.filtered,
      '吃了吗': NotificationDisposition.filtered,
      '提醒一下，明天带学生证': NotificationDisposition.visible,
      '别忘了周五提交报告': NotificationDisposition.visible,
      '请注意，明天课程调整到三教': NotificationDisposition.visible,
      '下周课程安排已经发布': NotificationDisposition.visible,
      '明天上课地点调整到A301': NotificationDisposition.visible,
      '早上好，今天吃什么？': NotificationDisposition.review,
      '晚安，记得做个好梦': NotificationDisposition.visible,
    };
    for (final entry in cases.entries) {
      expect(
        NotificationContentPolicy.classify(entry.key).disposition,
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('补充活动、课程、自习、考勤与变更，同时避免聊天误录', () {
    final cases = <String, NotificationDisposition>{
      '明天晚上7点有一场联欢晚会': NotificationDisposition.visible,
      '周六在礼堂举行毕业晚会': NotificationDisposition.visible,
      '今晚七点在食堂聚餐': NotificationDisposition.visible,
      '周六组织志愿服务活动': NotificationDisposition.visible,
      '明晚的活动改到周五': NotificationDisposition.visible,
      '《数字信号处理》明天停课': NotificationDisposition.visible,
      '数据库课换教室': NotificationDisposition.visible,
      '周五的课调到下周一': NotificationDisposition.visible,
      '今晚晚自习换到A301': NotificationDisposition.visible,
      '明天早课点名': NotificationDisposition.visible,
      '实验报告截止时间改到周日': NotificationDisposition.visible,
      '实验报告不用提交了': NotificationDisposition.visible,
      '周三下午毕业答辩': NotificationDisposition.visible,
      '明天下午有课': NotificationDisposition.visible,
      '老师布置了新作业，周五提交': NotificationDisposition.visible,
      '今晚七点集中自习': NotificationDisposition.visible,
      '下周课表更新了': NotificationDisposition.visible,
      '昨天的晚会真好看': NotificationDisposition.review,
      '明天有晚会吗？': NotificationDisposition.review,
      '可能下周有个活动': NotificationDisposition.review,
      '晚会交流群': NotificationDisposition.review,
      '材料很好': NotificationDisposition.review,
      '聚餐明天可能举行': NotificationDisposition.visible,
      '晚会取消了吗？': NotificationDisposition.review,
      '收到': NotificationDisposition.filtered,
      '记得明天带电脑': NotificationDisposition.visible,
    };
    for (final entry in cases.entries) {
      expect(
        NotificationContentPolicy.classify(entry.key).disposition,
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('新增强场景、活动邀请、暂留和地点变更', () {
    const visible = <String>[
      '这是今年元旦长跑活动竞赛组活动为校级活动，请大家积极参与',
      '今年元旦可能有长跑活动',
      '学校将组织长跑活动',
      '请大家报名参加长跑活动',
      '更改一下，在博1C501',
      '地点：博1C501',
      '换到三教301',
      '改到明晚七点',
      '大家下了晚自习先不要走，根据意见来确定本次生活会的时间。',
      '下课先不要走',
      '请大家原地等候',
      '早自习',
      '点名',
      '停课',
      '调课',
      '补课',
      '昨天已经调到新教室了',
      '调到那里',
      '记得明天带电脑',
    ];
    for (final text in visible) {
      expect(
        NotificationContentPolicy.classify(text).disposition,
        NotificationDisposition.visible,
        reason: text,
      );
    }
    for (final text in [
      '明天有晚会吗？',
      '改一下',
      '换个地方',
      '昨天的活动很好玩',
      '这个活动真无聊',
      '可能下周有个活动',
      '大家走',
    ]) {
      expect(
        NotificationContentPolicy.classify(text).disposition,
        isNot(NotificationDisposition.visible),
        reason: text,
      );
    }
    expect(NotificationContentPolicy.summary('今年元旦，可能有长跑活动'), contains('可能'));
  });

  test('四六级听力试音通知保留，普通耳机聊天不直接录入', () {
    const visible = <String>[
      '英语四六级已开始试音，大家可以用自己的调频耳机进行试音。',
      '英语四级听力开始试音，请调试耳机',
      '六级考试听力试音通知',
      'CET-4听力试音开始',
      '四六级耳机调频通知',
    ];
    for (final text in visible) {
      expect(
        NotificationContentPolicy.classify(text).disposition,
        NotificationDisposition.visible,
        reason: text,
      );
    }
    for (final text in ['我的耳机音质很好', '昨天试音效果不错', '四六级耳机试音开始了吗？']) {
      expect(
        NotificationContentPolicy.classify(text).disposition,
        isNot(NotificationDisposition.visible),
        reason: text,
      );
    }
    expect(NotificationContentPolicy.summary(visible.first), contains('试音'));
  });

  test('活动摘要包含具体事项和时间，不使用群名称', () {
    expect(
      NotificationContentPolicy.summary(
        '活动群：明天晚上七点在学校礼堂举办联欢晚会',
        groupName: '活动群',
      ),
      contains('联欢晚会'),
    );
    expect(
      NotificationContentPolicy.summary('大家好，明天晚会，晚上七点在礼堂举行', groupName: '活动群'),
      contains('晚会'),
    );
  });

  test('更多正反例：时间、变更、跨分句与聊天边界', () {
    final cases = <String, NotificationDisposition>{
      '周六上午进行机考': NotificationDisposition.visible,
      '周三下午毕业答辩': NotificationDisposition.visible,
      '周一中午前确认名单': NotificationDisposition.visible,
      '明天提交报名表': NotificationDisposition.visible,
      '周五前递交材料': NotificationDisposition.visible,
      '请周五前缴纳报名费': NotificationDisposition.visible,
      '明天班会请准时到场': NotificationDisposition.visible,
      '周五在礼堂举办音乐会': NotificationDisposition.visible,
      '明天的课程取消': NotificationDisposition.visible,
      '明天的活动取消': NotificationDisposition.visible,
      '明天可能有聚餐，请周五前提交报告': NotificationDisposition.visible,
      '明天有晚会吗？周五前提交实验报告': NotificationDisposition.visible,
      '昨天的晚会真好看': NotificationDisposition.review,
      '可能下周有个活动': NotificationDisposition.review,
      '昨天参加了志愿活动': NotificationDisposition.review,
      '明天晚会是否取消？': NotificationDisposition.review,
      '明天晚上有晚会？': NotificationDisposition.review,
      '明天聚餐？': NotificationDisposition.review,
      '在吗？': NotificationDisposition.filtered,
      '[图片]': NotificationDisposition.review,
    };
    for (final entry in cases.entries) {
      expect(
        NotificationContentPolicy.classify(entry.key).disposition,
        entry.value,
        reason: entry.key,
      );
    }
  });

  test('摘要移除合并条数和发送人，保留正文以及正文冒号', () {
    const body = '[6条]小明：晚上7点有一场联欢晚会，同学们记得准时参加。';
    expect(NotificationContentPolicy.summary(body), '晚上7点有一场联欢晚会，同学们记得准时参加。');
    expect(
      NotificationContentPolicy.summary('小明：明天请带电脑', sender: '小明'),
      '明天请带电脑',
    );
    expect(NotificationContentPolicy.summary('【3条消息】小红: 时间：明天七点'), '时间：明天七点');
    expect(NotificationContentPolicy.summary('时间：明天七点'), '时间：明天七点');
    expect(NotificationContentPolicy.summary('张三：明天主持会议'), contains('张三'));
  });

  test('摘要从正文选取具体事项，来源名称不是摘要', () {
    expect(
      NotificationContentPolicy.summary('大家好，周五前提交实验报告。', groupName: '高数群'),
      contains('提交实验报告'),
    );
    expect(
      NotificationContentPolicy.summary(
        '高数群：期末考试12月20日14:00，地点A301',
        groupName: '高数群',
      ),
      contains('期末考试12月20日14:00'),
    );
    expect(
      NotificationContentPolicy.summary('高数群', groupName: '高数群'),
      isNot('高数群'),
    );
  });

  test('学习通和今日校园所有系统通知进入消息，其他来源照常过滤', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(kCreateNotificationReviewTable);
    final store = ArrangementStore.instance;
    final receipts = InMemoryNotificationReceiptRepository();
    final gateway = FakeNotificationListenerGateway();
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(receiptTarget: receipts),
      seedIfEmpty: const <Arrangement>[],
    );
    final review = SqliteNotificationReviewRepository(db);
    final ingest = NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
      reviewRepository: review,
    );
    final now = DateTime(2026, 12, 10);
    gateway.queue = [
      CapturedNotification(
        packageName: 'com.chaoxing.mobile',
        key: 'cx-hi',
        postedAt: now,
        text: '早上好',
      ),
      CapturedNotification(
        packageName: 'com.wisedu.cpdaily',
        key: 'campus-hi',
        postedAt: now,
        text: '收到',
      ),
      CapturedNotification(
        packageName: 'com.chaoxing.mobile',
        key: 'cx-empty',
        postedAt: now,
      ),
      CapturedNotification(
        packageName: 'com.wisedu.cpdaily',
        key: 'campus-image',
        postedAt: now,
        text: '[图片]',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'other-hi',
        postedAt: now,
        text: '早上好',
      ),
    ];
    try {
      final report = await ingest.pull();
      expect(report.added, 4);
      expect(report.held, 1);
      expect(store.pendingMessages, hasLength(4));
      expect(
        store.pendingMessages.map((e) => e.originalText),
        containsAll(['早上好', '收到', '', '[图片]']),
      );
      expect(
        store.pendingMessages
            .singleWhere(
              (e) =>
                  e.originPackage == 'com.chaoxing.mobile' &&
                  e.originalText.isEmpty,
            )
            .messageSummary,
        '通知正文不可用',
      );
      expect((await review.load()).single.captured.packageName, 'com.example');
    } finally {
      store.resetForTest();
      store.detachRepositoryForTest();
      await db.close();
    }
  });

  test('旧数据库迁移及待确认记录可重复保存并保留原文', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await runMigrations(db, from: 8, to: 9);
      await runMigrations(db, from: 8, to: 9);
      final repo = SqliteNotificationReviewRepository(db);
      final c = CapturedNotification(
        packageName: 'com.example',
        postedAt: DateTime(2026, 12, 7),
        text: '下周可能有作业',
        conversationTitle: '课程群',
      );
      final decision = NotificationContentPolicy.classify(c.text!);
      await repo.hold('a', c, decision);
      await repo.hold('a', c, decision);
      final entries = await repo.load();
      expect(entries, hasLength(1));
      expect(entries.single.captured.text, c.text);
      expect(entries.single.captured.conversationTitle, c.conversationTitle);
      expect(entries.single.reason, decision.reason);
      await repo.remove('a');
      expect(await repo.load(), isEmpty);
      expect(await db.query(Tables.notificationReview), isEmpty);
    } finally {
      await db.close();
    }
  });

  test('分流写入失败不确认暂存，成功后可恢复到待处理', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(kCreateNotificationReviewTable);
    final store = ArrangementStore.instance;
    final receipts = InMemoryNotificationReceiptRepository();
    final gateway = FakeNotificationListenerGateway();
    final repo = FailingArrangementRepository(receiptTarget: receipts);
    store.resetForTest();
    await store.loadFromRepository(repo, seedIfEmpty: const <Arrangement>[]);
    gateway.queue = <CapturedNotification>[
      CapturedNotification(
        packageName: 'com.example',
        key: 'k',
        postedAt: DateTime(2026, 12, 7),
        text: '下周可能有作业',
      ),
    ];
    try {
      final failing = NotificationIngest(
        gateway: gateway,
        receipts: receipts,
        store: store,
        reviewRepository: FailingReview(),
      );
      final failed = await failing.pull();
      expect(failed.failed, 1);
      expect(gateway.ackedIds, isEmpty);
      final heldRepo = SqliteNotificationReviewRepository(db);
      final ingest = NotificationIngest(
        gateway: gateway,
        receipts: receipts,
        store: store,
        reviewRepository: heldRepo,
      );
      final heldReport = await ingest.pull();
      expect(heldReport.held, 1);
      expect(heldReport.summary, contains('待确认与已过滤通知'));
      expect(gateway.ackedIds, hasLength(1));
      expect(store.messages, isEmpty);
      final held = (await heldRepo.load()).single;
      await ingest.restoreHeld(held);
      expect(store.messages, hasLength(1));
      expect(store.messages.single.originalText, '下周可能有作业');
      expect(await heldRepo.load(), isEmpty);
      gateway.queue = <CapturedNotification>[held.captured];
      final repeated = await ingest.pull();
      expect(repeated.duplicated, 1);
      expect(await heldRepo.load(), isEmpty);
    } finally {
      store.resetForTest();
      store.detachRepositoryForTest();
      await db.close();
    }
  });
  test('提醒、课程通知进入待处理，问候不进入主列表', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(kCreateNotificationReviewTable);
    final store = ArrangementStore.instance;
    final receipts = InMemoryNotificationReceiptRepository();
    final gateway = FakeNotificationListenerGateway();
    store.resetForTest();
    await store.loadFromRepository(
      FailingArrangementRepository(receiptTarget: receipts),
      seedIfEmpty: const <Arrangement>[],
    );
    final held = SqliteNotificationReviewRepository(db);
    final ingest = NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
      reviewRepository: held,
    );
    final now = DateTime(2026, 12, 9);
    gateway.queue = <CapturedNotification>[
      CapturedNotification(
        packageName: 'com.example',
        key: 'remember',
        postedAt: now,
        title: '课程群',
        text: '记得明天带电脑',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'lesson',
        postedAt: now,
        title: '课程群',
        text: '明天上课地点调整到A301',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'party',
        postedAt: now,
        title: '活动群',
        text: '明天晚上7点有一场联欢晚会',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'running',
        postedAt: now,
        title: '班级群',
        text: '这是今年元旦长跑活动竞赛组活动为校级活动，请大家积极参与',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'location',
        postedAt: now,
        title: '班级群',
        text: '更改一下，在博1C501',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'study',
        postedAt: now,
        title: '班级群',
        text: '大家下了晚自习先不要走，根据意见来确定本次生活会的时间。',
      ),
      CapturedNotification(
        packageName: 'com.example',
        key: 'hello',
        postedAt: now,
        title: '课程群',
        text: '早上好',
      ),
    ];
    try {
      final report = await ingest.pull();
      expect(report.added, 6);
      expect(report.held, 1);
      expect(
        store.pendingMessages.map((m) => m.originalText),
        containsAll(<String>[
          '记得明天带电脑',
          '明天上课地点调整到A301',
          '明天晚上7点有一场联欢晚会',
          '这是今年元旦长跑活动竞赛组活动为校级活动，请大家积极参与',
          '更改一下，在博1C501',
          '大家下了晚自习先不要走，根据意见来确定本次生活会的时间。',
        ]),
      );
      expect((await held.load()).single.captured.text, '早上好');
    } finally {
      store.resetForTest();
      store.detachRepositoryForTest();
      await db.close();
    }
  });
}
