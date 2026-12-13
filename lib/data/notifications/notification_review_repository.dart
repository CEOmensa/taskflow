import 'dart:convert';

import 'package:sqflite_common/sqlite_api.dart';

import '../local/database_schema.dart';
import 'captured_notification.dart';
import 'notification_content_policy.dart';

class HeldNotification {
  const HeldNotification({
    required this.id,
    required this.captured,
    required this.disposition,
    required this.reason,
  });
  final String id;
  final CapturedNotification captured;
  final NotificationDisposition disposition;
  final String reason;
}

abstract class NotificationReviewRepository {
  Future<void> hold(
    String id,
    CapturedNotification captured,
    NotificationDecision decision,
  );
  Future<List<HeldNotification>> load();
  Future<void> remove(String id);
}

class SqliteNotificationReviewRepository
    implements NotificationReviewRepository {
  SqliteNotificationReviewRepository(this.db);
  final Database db;

  @override
  Future<void> hold(
    String id,
    CapturedNotification c,
    NotificationDecision d,
  ) async {
    await db.insert(Tables.notificationReview, <String, Object?>{
      'id': id,
      'payload': jsonEncode(<String, Object?>{
        'packageName': c.packageName,
        'key': c.key,
        'postTime': c.postedAt.millisecondsSinceEpoch,
        'title': c.title,
        'text': c.text,
        'bigText': c.bigText,
        'subText': c.subText,
        'textLines': c.textLines,
        'category': c.category,
        'conversationTitle': c.conversationTitle,
        'messages': c.messages
            .map(
              (m) => <String, Object?>{
                'text': m.text,
                'sender': m.sender,
                'timestamp': m.timestamp?.millisecondsSinceEpoch,
              },
            )
            .toList(),
        'capturedAt': c.capturedAt?.millisecondsSinceEpoch,
      }),
      'disposition': d.disposition.name,
      'rule_id': d.ruleId,
      'reason': d.reason,
      'rule_version': NotificationDecision.version,
      'posted_at': c.postedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<List<HeldNotification>> load() async {
    final rows = await db.query(
      Tables.notificationReview,
      orderBy: 'posted_at DESC',
    );
    return rows.map((row) {
      final captured = CapturedNotification.fromMap(
        jsonDecode(row['payload']! as String),
      );
      if (captured == null)
        throw const FormatException('Invalid held notification');
      return HeldNotification(
        id: row['id']! as String,
        captured: captured,
        disposition: NotificationDisposition.values.byName(
          row['disposition']! as String,
        ),
        reason: row['reason']! as String,
      );
    }).toList();
  }

  @override
  Future<void> remove(String id) async {
    await db.delete(
      Tables.notificationReview,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }
}
