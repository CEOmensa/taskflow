/// 通知去重回执（项目五，schema v5）。
///
/// ## 它不存正文
///
/// 回执只有指纹：包名、系统 key、发布时间、内容哈希。正文在
/// `arrangements.original_text` 里只有一份。这样即使这张表被导出来，
/// 也读不到用户的通知内容。
///
/// ## 为什么消息被删了还要留回执
///
/// 用户删掉一条通知消息之后，同一条通知仍可能被系统再次投递（应用重发、
/// 手机重连、用户点了「同步当前通知」）。如果没有回执，每投递一次就
/// 长出一条新消息——用户会觉得「删除不生效」。
///
/// 所以回执的生命周期比消息长：**消息删了，回执留着**。
library;

import '../local/database_schema.dart';

class NotificationReceipt {
  const NotificationReceipt({
    required this.id,
    required this.packageName,
    this.notificationKey,
    required this.postedAt,
    required this.contentFingerprint,
    this.messageId,
    this.revisions = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  /// 主键。等于这条**通知**的稳定身份（`notif-xxxx`，由包名 + 系统 key 决定）。
  ///
  /// 不是消息 id：同一条通知的多次更新共用一行回执，`revisions` 记它改了几次，
  /// [messageId] 指向当前对应的那条消息。
  final String id;

  final String packageName;

  /// `StatusBarNotification.key`。为空表示拿不到稳定身份。
  final String? notificationKey;

  /// `sbn.postTime`。
  final DateTime postedAt;

  /// 内容指纹（包名 + 标题 + 正文 + MessagingStyle 行）。
  final String contentFingerprint;

  /// 生成的消息 id。消息被永久删除后仍保留这个值。
  final String? messageId;

  /// 正文变化次数。
  ///
  /// 通知被更新、正文变了，**不覆盖已经保存的原文**（那是用户可能已经
  /// 看过的内容），只在这里 +1，让界面能说「这条通知后来更新过 N 次」。
  final int revisions;

  final DateTime createdAt;
  final DateTime updatedAt;

  NotificationReceipt copyWith({
    String? contentFingerprint,
    String? messageId,
    int? revisions,
    DateTime? postedAt,
    DateTime? updatedAt,
  }) {
    return NotificationReceipt(
      id: id,
      packageName: packageName,
      notificationKey: notificationKey,
      postedAt: postedAt ?? this.postedAt,
      contentFingerprint: contentFingerprint ?? this.contentFingerprint,
      messageId: messageId ?? this.messageId,
      revisions: revisions ?? this.revisions,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toRow() {
    return <String, Object?>{
      'id': id,
      'package_name': packageName,
      'notification_key': notificationKey,
      'posted_at': postedAt.millisecondsSinceEpoch,
      'content_fingerprint': contentFingerprint,
      'message_id': messageId,
      'revisions': revisions,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// 一行 → 回执。**数据结构不认识就抛**：回执读错等于去重失效，
  /// 那会让同一条通知反复变成新消息，比"少收一条"严重得多。
  static NotificationReceipt fromRow(Map<String, Object?> row) {
    final Object? id = row['id'];
    final Object? postedAt = row['posted_at'];
    if (id == null || id.toString().isEmpty) {
      throw const FormatException('notification_receipts.id is empty');
    }
    if (postedAt == null) {
      throw const FormatException('notification_receipts.posted_at is empty');
    }
    return NotificationReceipt(
      id: id.toString(),
      packageName: (row['package_name'] as String?) ?? '',
      notificationKey: _textOrNull(row['notification_key']),
      postedAt: DateTime.fromMillisecondsSinceEpoch(_intOf(postedAt)),
      contentFingerprint: (row['content_fingerprint'] as String?) ?? '',
      messageId: _textOrNull(row['message_id']),
      revisions: _intOf(row['revisions']),
      createdAt: _dateOf(row['created_at']),
      updatedAt: _dateOf(row['updated_at']),
    );
  }

  /// 表名，供仓储少写一次 import。
  static const String table = Tables.notificationReceipts;
}

int _intOf(Object? raw) {
  if (raw is int) {
    return raw;
  }
  if (raw is num) {
    return raw.toInt();
  }
  return int.tryParse(raw?.toString() ?? '') ?? 0;
}

DateTime _dateOf(Object? raw) {
  final String? text = _textOrNull(raw);
  if (text == null) {
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
  return DateTime.tryParse(text) ?? DateTime.fromMillisecondsSinceEpoch(0);
}

String? _textOrNull(Object? raw) {
  if (raw == null) {
    return null;
  }
  final String text = raw.toString().trim();
  return text.isEmpty ? null : text;
}
