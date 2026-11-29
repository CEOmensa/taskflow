/// 系统通知里的一条结构化消息（项目五补充，V2.18）。
///
/// ## 为什么需要它
///
/// 一条 `MessagingStyle` 通知里可以带好几条消息，每条各有自己的发送人与
/// 时间。旧实现把正文拼成一整段、发送人只取最后一条——于是「张三说的」
/// 和「李四说的」被粘在一起，卡片上却写着李四的名字，用户读到的是
/// **一个人替全群发言**。
///
/// 这个类只搬家，不做判断：字段全部来自系统给的
/// `Notification.EXTRA_MESSAGES`，缺就是 `null`，**不拿正文去猜**。
///
/// ## 三个字段的缺失语义
///
/// - [text] 为空：这条消息在系统里没有正文（可能只有发送人）；
/// - [sender] 为 null：系统没给这条消息的发送人。界面写「发送人未提供」；
/// - [sentAt] 为 null：系统没给时间。界面写「时间未提供」，不拿接收时间顶替。
library;

import 'dart:convert';

class MessageLine {
  const MessageLine({
    required this.text,
    this.sender,
    this.sentAt,
  });

  /// 正文。**原样保存**：换行、空行、表情、标点都不动。
  final String text;

  /// 系统给的发送人显示名。私聊里是对方，群聊里是群成员。
  ///
  /// 只认 `MessagingStyle` 的结构化字段；正文里的「张三：」是文本，不是这里。
  final String? sender;

  /// 系统给的这条消息的时间。缺失就是 `null`，不编。
  final DateTime? sentAt;

  bool get hasText => text.trim().isNotEmpty;

  bool get hasSender {
    final String? value = sender;
    return value != null && value.trim().isNotEmpty;
  }

  bool get hasSentAt => sentAt != null;

  /// 落库用。时间存毫秒时间戳，缺失就不写这个键。
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'text': text,
      if (hasSender) 'sender': sender!.trim(),
      if (sentAt != null) 'at': sentAt!.millisecondsSinceEpoch,
    };
  }

  /// 读库用。**解析失败返回 null，不抛**：一条坏行不该让整条消息打不开。
  static MessageLine? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final Object? text = raw['text'];
    final Object? sender = raw['sender'];
    final Object? at = raw['at'];
    DateTime? sentAt;
    if (at is int) {
      sentAt = at > 0 ? DateTime.fromMillisecondsSinceEpoch(at) : null;
    } else if (at is num) {
      sentAt = at.toInt() > 0
          ? DateTime.fromMillisecondsSinceEpoch(at.toInt())
          : null;
    }
    final MessageLine line = MessageLine(
      text: text?.toString() ?? '',
      sender: (sender is String && sender.trim().isNotEmpty) ? sender.trim() : null,
      sentAt: sentAt,
    );
    if (!line.hasText && !line.hasSender) {
      return null;
    }
    return line;
  }

  /// 编码成一列 JSON 文本。
  static String encodeList(List<MessageLine> lines) {
    return jsonEncode(
      lines.map((MessageLine line) => line.toJson()).toList(growable: false),
    );
  }

  /// 从一列 JSON 文本解码。空串 / 坏 JSON 一律当空表——**宁少不多**。
  static List<MessageLine> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const <MessageLine>[];
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const <MessageLine>[];
    }
    if (decoded is! List) {
      return const <MessageLine>[];
    }
    final List<MessageLine> out = <MessageLine>[];
    for (final Object? item in decoded) {
      final MessageLine? line = MessageLine.fromJson(item);
      if (line != null) {
        out.add(line);
      }
    }
    return List<MessageLine>.unmodifiable(out);
  }

  @override
  bool operator ==(Object other) =>
      other is MessageLine &&
      other.text == text &&
      other.sender == sender &&
      other.sentAt == sentAt;

  @override
  int get hashCode => Object.hash(text, sender, sentAt);

  @override
  String toString() =>
      'MessageLine(${sender ?? '发送人未提供'} · ${sentAt ?? '时间未提供'})';
}
