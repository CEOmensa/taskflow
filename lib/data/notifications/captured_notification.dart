/// 原生侧抄过来的一条系统通知（项目五）。
///
/// ## 这个类只做一件事：把 `Bundle` 原样搬到 Dart
///
/// 原生侧（[NotificationSpool]）只负责读 `Notification.extras`，不判断
/// "哪一行是群名""哪个是发送人"。所有需要解释的动作都在 Dart 侧做，
/// 因为只有 Dart 侧的代码能写单元测试。
///
/// ## 字段缺失一律用 null 表示
///
/// **不用空字符串代替 null**。「系统没提供」和「提供了但内容是空」
/// 在界面上是两种说法（「未提供」 vs 空白），在去重指纹里也不该等价。
library;

/// 一条 `MessagingStyle` 消息（系统通知里唯一的结构化消息来源）。
class CapturedMessageLine {
  const CapturedMessageLine({
    this.text,
    this.timestamp,
    this.sender,
  });

  /// 正文。保留原始换行与空白。
  final String? text;

  /// 系统给的这条消息的时间戳。可能为空（少见）。
  final DateTime? timestamp;

  /// 系统给的发送人显示名。**只有 MessagingStyle 明确提供时才有**。
  final String? sender;

  static CapturedMessageLine? fromMap(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    // 0 表示「系统没给时间」——原生侧 `bundle.getLong("time", 0L)` 的缺省值。
    // 不能把它变成 1970-01-01，那会被当成一个真实存在的时间显示出来。
    final Object? stamp = raw['timestamp'];
    DateTime? at;
    if (stamp is int) {
      at = stamp > 0 ? DateTime.fromMillisecondsSinceEpoch(stamp) : null;
    } else if (stamp is num) {
      at = stamp.toInt() > 0
          ? DateTime.fromMillisecondsSinceEpoch(stamp.toInt())
          : null;
    }
    final CapturedMessageLine line = CapturedMessageLine(
      text: _textOf(raw['text']),
      timestamp: at,
      sender: _textOf(raw['sender']),
    );
    if (line.text == null && line.sender == null) {
      return null;
    }
    return line;
  }

  /// 只用于指纹与调试。**不出现在界面上**。
  String get fingerprintPart =>
      '${timestamp?.millisecondsSinceEpoch ?? 0}|${sender ?? ''}|${text ?? ''}';
}

/// 一条系统通知的原始字段。
class CapturedNotification {
  const CapturedNotification({
    required this.packageName,
    this.key,
    required this.postedAt,
    this.title,
    this.text,
    this.bigText,
    this.subText,
    this.textLines = const <String>[],
    this.category,
    this.conversationTitle,
    this.messages = const <CapturedMessageLine>[],
    this.capturedAt,
    this.entryId,
  });

  /// 发通知的应用包名。**唯一必填字段**——没有它连来源都写不出来。
  final String packageName;

  /// Android 的 `StatusBarNotification.key`。同一通知被更新时保持不变。
  ///
  /// 可能为空：部分系统实现或"主动同步当前通知"路径拿不到稳定 key。
  /// 为空时去重完全退化成内容指纹 + 时间窗。
  final String? key;

  /// `sbn.postTime`，即系统记录的通知发布时间。**这就是「接收时间」**，
  /// 不用 `DateTime.now()` 顶替——那会把重连后补收的旧通知写成"刚刚"。
  final DateTime postedAt;

  final String? title;
  final String? text;
  final String? bigText;
  final String? subText;

  /// `EXTRA_TEXT_LINES`（例如邮件列表、多条消息摘要）。
  final List<String> textLines;

  /// 系统分类（`msg` / `email` / `social` 等）。目前只用于判断"像不像消息"，
  /// 不展示给用户。
  final String? category;

  /// `MessagingStyle.conversationTitle`。**群名的唯一合法来源**。
  ///
  /// 普通通知的 `title` 是什么（群名？应用名？"微信"？）系统没有保证，
  /// 所以绝不拿 `title` 当群名——那正是需求禁止的"猜"。
  final String? conversationTitle;

  /// `MessagingStyle` 里的消息行。
  final List<CapturedMessageLine> messages;

  /// 原生侧把这条通知写进队列的时间。与 [postedAt] 不同：
  /// 一次"同步当前通知"会把几小时前的通知一起收进来。
  final DateTime? capturedAt;

  /// 原生暂存里这一条的唯一标识（V2.18）。
  ///
  /// Dart 侧处理完、写库成功后用它逐条确认删除；在此之前暂存项一直留着。
  /// 从测试或 `syncActive` 直接构造时可以为空——为空表示「不在暂存里」，
  /// 不需要确认。
  final String? entryId;

  /// 换一个暂存条目 id（测试与 fake 网关用）。
  CapturedNotification withEntryId(String id) {
    return CapturedNotification(
      packageName: packageName,
      key: key,
      postedAt: postedAt,
      title: title,
      text: text,
      bigText: bigText,
      subText: subText,
      textLines: textLines,
      category: category,
      conversationTitle: conversationTitle,
      messages: messages,
      capturedAt: capturedAt,
      entryId: id,
    );
  }

  /// 有没有任何可保存的文本。
  bool get hasAnyText {
    bool nonBlank(String? value) => value != null && value.trim().isNotEmpty;
    if (nonBlank(title) || nonBlank(text) || nonBlank(bigText)) {
      return true;
    }
    if (textLines.any((String line) => line.trim().isNotEmpty)) {
      return true;
    }
    return messages.any((CapturedMessageLine m) => nonBlank(m.text));
  }

  /// 从 MethodChannel 返回的 Map 解析。**不抛异常**：字段类型不对就当没有。
  ///
  /// 为什么不抛：一条通知解析失败不该让整批收取中断，其余通知仍然要进来。
  /// 调用方拿到 null 就把这条计为"无法解析"，不写库、不显示。
  static CapturedNotification? fromMap(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final String? packageName = _textOf(raw['packageName']);
    if (packageName == null) {
      return null;
    }

    final Object? postTime = raw['postTime'];
    DateTime postedAt;
    if (postTime is int) {
      postedAt = DateTime.fromMillisecondsSinceEpoch(postTime);
    } else if (postTime is num) {
      postedAt = DateTime.fromMillisecondsSinceEpoch(postTime.toInt());
    } else {
      // 没有发布时间就无法回答"什么时候收到的"，宁可整条丢弃也不编一个。
      return null;
    }

    final List<String> lines = <String>[];
    final Object? rawLines = raw['textLines'];
    if (rawLines is List) {
      for (final Object? line in rawLines) {
        final String? text = _textOf(line);
        if (text != null) {
          lines.add(text);
        }
      }
    }

    final List<CapturedMessageLine> messages = <CapturedMessageLine>[];
    final Object? rawMessages = raw['messages'];
    if (rawMessages is List) {
      for (final Object? item in rawMessages) {
        final CapturedMessageLine? line = CapturedMessageLine.fromMap(item);
        if (line != null) {
          messages.add(line);
        }
      }
    }

    final Object? captured = raw['capturedAt'];
    return CapturedNotification(
      packageName: packageName,
      key: _textOf(raw['key']),
      postedAt: postedAt,
      title: _textOf(raw['title']),
      text: _textOf(raw['text']),
      bigText: _textOf(raw['bigText']),
      subText: _textOf(raw['subText']),
      textLines: List<String>.unmodifiable(lines),
      category: _textOf(raw['category']),
      conversationTitle: _textOf(raw['conversationTitle']),
      messages: List<CapturedMessageLine>.unmodifiable(messages),
      capturedAt: captured is int
          ? DateTime.fromMillisecondsSinceEpoch(captured)
          : (captured is num
              ? DateTime.fromMillisecondsSinceEpoch(captured.toInt())
              : null),
      entryId: _textOf(raw['entryId']),
    );
  }
}

/// 只做 null / 空串判断，**不 trim**：原文的换行与缩进要原样保留。
String? _textOf(Object? raw) {
  if (raw == null) {
    return null;
  }
  final String text = raw.toString();
  return text.isEmpty ? null : text;
}
