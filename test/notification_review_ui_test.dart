import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_content_policy.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_review_repository.dart';
import 'package:taskflow/features/inbox/presentation/notification_review_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

import 'support/fake_notification_gateway.dart';

class MemoryReview implements NotificationReviewRepository {
  final items = <HeldNotification>[];
  @override
  Future<void> hold(
    String id,
    CapturedNotification c,
    NotificationDecision d,
  ) async => items.add(
    HeldNotification(
      id: id,
      captured: c,
      disposition: d.disposition,
      reason: d.reason,
    ),
  );
  @override
  Future<List<HeldNotification>> load() async => List.of(items);
  @override
  Future<void> remove(String id) async => items.removeWhere((e) => e.id == id);
}

void main() {
  testWidgets('群名摘要替换为具体正文，原始消息不变', (tester) async {
    const item = Arrangement(
      id: '1',
      messageId: '1',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
      captureChannel: CaptureChannel.notification,
      messageSummary: '高数作业交流群',
      notificationTitle: '高数作业交流群',
      originalText: '大家好，周五前提交实验报告。',
      origin: MessageOrigin(groupName: '高数作业交流群'),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InboxMessageCard(
            message: item,
            now: DateTime(2026),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('周五前提交实验报告'), findsOneWidget);
    expect(item.originalText, '大家好，周五前提交实验报告。');
  });

  testWidgets('旧通知卡片隐藏合并条数和发送人但保留原文', (tester) async {
    const body = '[6条]小明：晚上7点有一场联欢晚会，同学们记得准时参加。';
    const item = Arrangement(
      id: 'party',
      messageId: 'party',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
      captureChannel: CaptureChannel.notification,
      messageSummary: body,
      originalText: body,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InboxMessageCard(
            message: item,
            now: DateTime(2026),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.text('晚上7点有一场联欢晚会，同学们记得准时参加。'), findsOneWidget);
    expect(item.originalText, body);
  });

  testWidgets('笼统的考试安排摘要显示具体时间', (tester) async {
    const item = Arrangement(
      id: 'exam-1',
      messageId: 'exam-1',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
      captureChannel: CaptureChannel.notification,
      messageSummary: '考试安排',
      notificationTitle: '高数群',
      originalText: '考试安排：高数期末考试12月20日14:00。',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InboxMessageCard(
            message: item,
            now: DateTime(2026),
            onTap: () {},
          ),
        ),
      ),
    );
    expect(find.textContaining('高数期末考试12月20日14:00'), findsOneWidget);
  });

  testWidgets('过滤列表和详情隐藏条数及发送人，存储原通知不变', (tester) async {
    final repo = MemoryReview();
    const raw = '[21条]小明：晚上7点有一场联欢晚会，同学们记得准时参加。';
    final captured = CapturedNotification(
      packageName: 'app.example',
      postedAt: DateTime(2026),
      text: raw,
    );
    await repo.hold(
      'filtered',
      captured,
      const NotificationDecision(
        NotificationDisposition.filtered,
        'test',
        '测试',
      ),
    );
    final ingest = NotificationIngest(
      gateway: FakeNotificationListenerGateway(),
      receipts: InMemoryNotificationReceiptRepository(),
      reviewRepository: repo,
    );
    await tester.pumpWidget(
      MaterialApp(home: NotificationReviewPage(ingest: ingest)),
    );
    await tester.pumpAndSettle();
    const content = '晚上7点有一场联欢晚会，同学们记得准时参加。';
    expect(find.text(content), findsOneWidget);
    expect(find.text(raw), findsNothing);
    await tester.tap(find.text(content));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((w) => w is SelectableText && w.data == content),
      findsOneWidget,
    );
    expect(repo.items.single.captured.text, raw);
  });

  testWidgets('待确认区可查看原文并确认删除', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = MemoryReview();
    final captured = CapturedNotification(
      packageName: 'app.example',
      postedAt: DateTime(2026),
      text: '下周可能有作业',
    );
    await repo.hold(
      '1',
      captured,
      NotificationContentPolicy.classify(captured.text!),
    );
    final ingest = NotificationIngest(
      gateway: FakeNotificationListenerGateway(),
      receipts: InMemoryNotificationReceiptRepository(),
      reviewRepository: repo,
    );
    await tester.pumpWidget(
      MaterialApp(home: NotificationReviewPage(ingest: ingest)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('待确认'), findsWidgets);
    await tester.tap(find.text('下周可能有作业'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.text('永久删除这条通知？'), findsOneWidget);
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('暂无待确认或已过滤通知'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
