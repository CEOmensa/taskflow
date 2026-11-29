/// 系统通知 → 待处理消息（项目五；V2.18 可靠性专项重写）。
///
/// ## 这一层为什么在 Dart
///
/// 「这条通知是不是重复」「正文取哪一段」「谁说了哪句」「旧消息要不要改」
/// 全是判断，判断就一定会出错，出错就必须能写测试。把它们放在 Kotlin 里，
/// 只能靠真机手点验证；放在 Dart 里，[CapturedNotification] 是普通对象，
/// 任何组合都能在测试里造出来。
///
/// ## 三条不许越界
///
/// 1. **不猜**：群名只认 `MessagingStyle.conversationTitle`，发送人只认
///    每条结构化消息自带的 sender。正文里那句「张三：你好」是文本，不是字段。
/// 2. **不改写**：正文原样保存（含空行、表情、标点），不做规则替换。
///    多个字段合并时**只去掉完全重复的行**，不重排任何一句。
/// 3. **不静默丢**：解析不出正文的算 `skipped`，写库失败的算 `failed`，
///    重复的算 `duplicated`，暂存读不出的算 `corrupt`——每一档都能被界面
///    说出来，也能被下一次收取重试。
///
/// ## V2.18 改了什么
///
/// - 逐条保存结构化消息（正文 / 发送人 / 时间），多发送人不再合并署名；
/// - 正文不再「选一个字段就丢其余」，其他字段独有的行会补在后面；
/// - 同一通知的内容变化不再只记一次数：能就地扩展的就地扩展，
///   不能的就**另存一条**，旧记录一个字都不动；
/// - 暂存改为「写库成功后再确认删除」，中途失败的消息下次还能重试。
library;

import 'dart:convert';

import '../../shared/data/arrangement_store.dart';
import '../../shared/models/arrangement.dart';
import '../../shared/models/inbox_message.dart';
import '../../shared/models/message_line.dart';
import '../models/notification_receipt.dart';
import '../repositories/repositories.dart';
import 'captured_notification.dart';
import 'notification_gateway.dart';
import 'notification_source_catalog.dart';
import 'notification_title.dart';

/// 内容指纹相同的两条通知，在多久之内算"同一条"。
///
/// 十分钟：足够覆盖"应用连发两次同一句话"（微信重复推送、重连补发），
/// 又短到不会把「同一个人下午又说了一遍」吞掉。
///
/// **只在 key 缺失时启用**：key 存在时那个才是通知的身份。
const Duration kDuplicateContentWindow = Duration(minutes: 10);

/// 一次收取的结果。
///
/// 每一档都要能单独回答「为什么我的消息没多 / 没变」。
class NotificationIngestReport {
  const NotificationIngestReport({
    this.added = 0,
    this.extended = 0,
    this.superseded = 0,
    this.duplicated = 0,
    this.unparsable = 0,
    this.skipped = 0,
    this.failed = 0,
    this.corrupt = 0,
    this.retryPending = 0,
    this.error,
  });

  /// 新进入待处理的消息条数。
  final int added;

  /// 同一通知追加了内容、**就地扩展**了原消息的条数（原文只增不减）。
  final int extended;

  /// 同一通知内容被替换、旧记录保留、**另存为新消息**的条数。
  final int superseded;

  /// 完全重复、跳过的条数。
  final int duplicated;

  /// 字段残缺到无法解析的条数。
  final int unparsable;

  /// 解析出来但没有可保存文本的条数。
  final int skipped;

  /// 写库失败条数。**这些通知不会被丢弃**：暂存项没被确认删除，下次会重试。
  final int failed;

  /// 原生暂存里读不出（密钥不可用 / 密文损坏 / JSON 坏了）的条数。
  ///
  /// 它们已被移到坏项目录，不会反复阻塞收取；内容无法恢复。
  final int corrupt;

  /// 「已经处理完，但确认删除暂存失败」的条数。
  ///
  /// 这些项下次还会被读一遍，但消息 id / 回执会把它认成重复——**不会重复入库**，
  /// 只是暂存要多留一轮。
  final int retryPending;

  /// 整体失败原因（网关不可用、drain 抛错等）。非空时上面各档都为 0。
  final String? error;

  bool get ok => error == null;

  /// 有实际变化：新建、就地扩展或另存更新。
  bool get changed => added > 0 || extended > 0 || superseded > 0;

  /// 「通知有更新」的总数（就地扩展 + 另存）。
  int get revisions => extended + superseded;

  int get total =>
      added +
      extended +
      superseded +
      duplicated +
      unparsable +
      skipped +
      failed +
      corrupt;

  /// 给用户看的一句话（界面直接用它，避免每处各写一套）。
  String get summary {
    if (error != null) {
      return error!;
    }
    if (total == 0) {
      return '没有新的系统通知';
    }
    final List<String> parts = <String>[];
    if (added > 0) {
      parts.add('新增 $added 条');
    }
    if (extended > 0) {
      parts.add('$extended 条通知追加了新内容');
    }
    if (superseded > 0) {
      parts.add('$superseded 条通知内容变了，已另存为新消息');
    }
    if (duplicated > 0) {
      parts.add('$duplicated 条重复已跳过');
    }
    if (skipped > 0) {
      parts.add('$skipped 条没有正文');
    }
    if (unparsable > 0) {
      parts.add('$unparsable 条无法解析');
    }
    if (corrupt > 0) {
      parts.add('$corrupt 条暂存内容无法读取，已跳过');
    }
    if (failed > 0) {
      parts.add('$failed 条保存失败，已留在暂存里等下次重试');
    }
    if (retryPending > 0) {
      parts.add('$retryPending 条暂存清理未完成，下次会重新核对（不会重复）');
    }
    if (parts.isEmpty) {
      return '没有新的系统通知';
    }
    return parts.join(' · ');
  }

  NotificationIngestReport copyWith({
    int? corrupt,
    int? retryPending,
  }) {
    return NotificationIngestReport(
      added: added,
      extended: extended,
      superseded: superseded,
      duplicated: duplicated,
      unparsable: unparsable,
      skipped: skipped,
      failed: failed,
      corrupt: corrupt ?? this.corrupt,
      retryPending: retryPending ?? this.retryPending,
      error: error,
    );
  }
}

/// 一条系统通知解析出来的消息草稿（还没写库）。
class NotificationMessageDraft {
  const NotificationMessageDraft({
    required this.id,
    required this.body,
    required this.summary,
    required this.origin,
    required this.receivedAt,
    required this.fingerprint,
    required this.packageName,
    this.notificationTitle = '',
    this.messageLines = const <MessageLine>[],
    this.extraText = '',
    this.bodyMerged = false,
    this.notificationKey = '',
    this.revision = 0,
    this.summarySource = BrowsingTitleSource.none,
  });

  final String id;
  final String body;

  /// 列表卡片上的短标题（本地生成，**不是**原文，也不是系统标题）。
  final String summary;

  /// [summary] 是哪来的：系统标题 / 正文主题 / 正文开头。
  final BrowsingTitleSource summarySource;

  /// 系统通知的原始标题，原样保留。
  ///
  /// 它常常是发送人或群名，所以**不能**当摘要；但它是系统给的事实，
  /// 详情页把它作为来源信息展示，并说明「未替你判断这是什么」。
  final String notificationTitle;

  /// 系统通知里携带的结构化消息（逐条带发送人与时间）。
  final List<MessageLine> messageLines;

  /// 结构化消息之外、系统另外提供的文本。
  final String extraText;

  /// 正文是否由多个字段合并而成。
  final bool bodyMerged;

  final MessageOrigin origin;
  final DateTime receivedAt;
  final String fingerprint;
  final String packageName;
  final String notificationKey;

  /// 同一通知的第几次内容变化；0 = 第一次收到。
  final int revision;

  /// 换一个 id 与序号（同一通知的后续更新另存时用）。
  NotificationMessageDraft revised({required String id, required int revision}) {
    return NotificationMessageDraft(
      id: id,
      body: body,
      summary: summary,
      origin: origin,
      receivedAt: receivedAt,
      fingerprint: fingerprint,
      packageName: packageName,
      notificationTitle: notificationTitle,
      messageLines: messageLines,
      extraText: extraText,
      bodyMerged: bodyMerged,
      notificationKey: notificationKey,
      revision: revision,
      summarySource: summarySource,
    );
  }

  /// 转成消息记录。
  ///
  /// `status: review` 是「待用户确认」，不是「AI 提取中」——
  /// 本轮不跑任何识别，收进来就停在待处理。
  InboxMessage toInboxMessage() {
    return InboxMessage(
      id: id,
      origin: origin,
      summary: summary,
      detail: body,
      receivedAt: receivedAt,
      status: MessageStatus.review,
      notificationTitle: notificationTitle,
      messageLines: messageLines,
      notificationExtraText: extraText,
      notificationRevision: revision,
      notificationKey: notificationKey,
      bodyMerged: bodyMerged,
    );
  }
}

/// 一条通知的正文组合结果。
///
/// [text] 是落库的 `original_text`；[lines] 是逐条展示用的结构化消息；
/// [extraText] 是结构化消息之外、又不重复的行。
class NotificationBody {
  const NotificationBody({
    required this.text,
    required this.lines,
    required this.extraText,
    required this.merged,
  });

  final String text;
  final List<CapturedMessageLine> lines;
  final String extraText;
  final bool merged;
}

/// 把一条系统通知解析成消息草稿。
///
/// [systemAppLabel] 是系统给的应用名（可能为空）。返回 null 表示这条通知
/// 没有任何可以保存的文本——不是错误，是系统本来就只发了一个空壳。
NotificationMessageDraft? draftOf(
  CapturedNotification captured, {
  String? systemAppLabel,
}) {
  final NotificationBody composition = bodyCompositionOf(captured);
  if (composition.text.trim().isEmpty) {
    return null;
  }

  final _SenderSummary senders = _sendersOf(composition.lines);
  final String? group = _groupOf(captured);
  final String appName = appDisplayNameOf(captured.packageName, systemAppLabel);
  final BrowsingTitle title = browsingTitleOf(
    captured,
    body: composition.text,
    sender: senders.sender,
    groupName: group,
    appLabel: appName,
  );

  return NotificationMessageDraft(
    id: messageIdOf(captured),
    body: composition.text,
    summary: title.text,
    summarySource: title.source,
    notificationTitle: (captured.title ?? '').trim(),
    messageLines: <MessageLine>[
      for (final CapturedMessageLine line in composition.lines)
        MessageLine(
          text: line.text ?? '',
          sender: _clean(line.sender),
          sentAt: line.timestamp,
        ),
    ],
    extraText: composition.extraText,
    bodyMerged: composition.merged,
    notificationKey: captured.key ?? '',
    origin: MessageOrigin(
      app: messageSourceOf(captured.packageName),
      appName: appName,
      type: _typeOf(group, senders),
      groupName: group,
      sender: senders.sender,
      multipleSenders: senders.multiple,
    ),
    receivedAt: captured.postedAt,
    fingerprint: fingerprintOf(captured),
    packageName: captured.packageName,
  );
}

/// 正文怎么来：**结构化消息打底，其他字段补独有的行**。
///
/// 旧规则是「在 bigText / text / textLines / messages 里挑字符最多的一段」。
/// 那解决了「`text` 只有最后一条」，但仍然会丢：`textLines` 可能含更早的
/// 历史行，`bigText` 可能带应用自己排的版，谁都不是永远最全。
///
/// 现在的规则：
///
/// 1. 有结构化消息 → 按系统给的顺序逐条拼接，作为主干；
///    没有 → 取字符最多的一段作为主干（并列时 bigText > text > textLines）。
/// 2. 其余字段逐行检查：**完全重复的行丢掉，独有的行原样补在末尾**。
///    比较时忽略空白差异，并剥掉「发送人：」前缀（系统常在摘要里加它）。
///
/// **不改写**：补进来的行一个字不动，也不与主干交错重排——系统没给顺序，
/// 我们就不编一个顺序。
NotificationBody bodyCompositionOf(CapturedNotification captured) {
  final List<CapturedMessageLine> lines = <CapturedMessageLine>[
    for (final CapturedMessageLine line in captured.messages)
      if ((line.text ?? '').trim().isNotEmpty) line,
  ];

  final List<String> candidates = <String>[
    captured.bigText ?? '',
    captured.text ?? '',
    _joinLines(captured.textLines),
  ];

  final Set<String> knownSenders = <String>{
    for (final CapturedMessageLine line in lines)
      if (_clean(line.sender) != null) _clean(line.sender)!,
  };

  String base;
  if (lines.isNotEmpty) {
    final String fromLines =
        lines.map((CapturedMessageLine line) => line.text ?? '').join('\n');
    // 如果某个字段**完整覆盖**了全部结构化行、而且更长，就让它当主干：
    // 它保留了应用自己的分段（空行），比我们按行拼回去更接近原文。
    String covering = '';
    for (final String candidate in candidates) {
      if (candidate.trim().length <= fromLines.trim().length) {
        continue;
      }
      if (!_coversAll(candidate, lines, knownSenders)) {
        continue;
      }
      if (candidate.length > covering.length) {
        covering = candidate;
      }
    }
    base = covering.isEmpty ? fromLines : covering;
  } else {
    String best = '';
    int bestLength = 0;
    for (final String candidate in candidates) {
      final int length = candidate.trim().length;
      if (length > bestLength) {
        best = candidate;
        bestLength = length;
      }
    }
    base = best;
  }

  // 「额外文本」是相对**结构化消息**而言的：凡是能对到某条消息上的行，
  // 都不再重复列一遍。这样详情页「逐条消息 + 额外文本」不会出现同一句两次。
  final Set<String> lineSet = <String>{
    for (final CapturedMessageLine line in lines)
      _canonicalLine(line.text ?? '', knownSenders),
  };
  final Set<String> extraSeen = <String>{...lineSet};
  final List<String> extraLines = <String>[];
  for (final String candidate in candidates) {
    // 没有结构化消息时，主干就是某一个字段本身，不必再把它当成「额外文本」。
    if (lines.isEmpty && candidate == base) {
      continue;
    }
    for (final String rawLine in candidate.split('\n')) {
      if (rawLine.trim().isEmpty) {
        continue;
      }
      final String canonical = _canonicalLine(rawLine, knownSenders);
      if (canonical.isEmpty || _isRedundant(canonical, extraSeen)) {
        continue;
      }
      extraSeen.add(canonical);
      extraLines.add(rawLine);
    }
  }
  final String extraText = extraLines.join('\n');

  // 主干若是某个字段，它本身已经包含那些额外行；只有主干是「按行拼的」
  // 或额外行来自别的字段时才需要追加，避免同一句写两遍。
  final Set<String> baseSet = <String>{
    for (final String line in base.split('\n'))
      _canonicalLine(line, knownSenders),
  };
  final List<String> append = <String>[
    for (final String line in extraLines)
      if (!_isRedundant(_canonicalLine(line, knownSenders), baseSet)) line,
  ];
  final String text =
      append.isEmpty ? base : '$base\n${append.join('\n')}';

  return NotificationBody(
    text: text,
    lines: lines,
    extraText: extraText,
    merged: extraText.isNotEmpty,
  );
}

/// 候选字段是否覆盖了全部结构化行。
bool _coversAll(
  String candidate,
  List<CapturedMessageLine> lines,
  Set<String> senders,
) {
  final List<String> candidateLines = <String>[
    for (final String line in candidate.split('\n'))
      if (line.trim().isNotEmpty) _canonicalLine(line, senders),
  ];
  for (final CapturedMessageLine line in lines) {
    final String target = _canonicalLine(line.text ?? '', senders);
    if (target.isEmpty) {
      continue;
    }
    final bool covered = candidateLines.any(
      (String candidateLine) =>
          candidateLine == target || candidateLine.contains(target),
    );
    if (!covered) {
      return false;
    }
  }
  return true;
}

/// 这一行是否没有带来新信息。
///
/// 三种情况算重复：完全一样、被已有某行包含（短摘要）、
/// 去掉末尾省略号后被已有行以它开头（截断预览，例如「明天…」）。
bool _isRedundant(String canonical, Set<String> seen) {
  if (seen.contains(canonical)) {
    return true;
  }
  for (final String existing in seen) {
    if (existing.contains(canonical)) {
      return true;
    }
  }
  final String withoutEllipsis =
      canonical.replaceFirst(RegExp(r'(…+|\.{2,}|。{2,})$'), '').trim();
  if (withoutEllipsis.isEmpty || withoutEllipsis == canonical) {
    return false;
  }
  if (seen.contains(withoutEllipsis)) {
    return true;
  }
  for (final String existing in seen) {
    if (existing.startsWith(withoutEllipsis)) {
      return true;
    }
  }
  return false;
}

/// 逐行拼回正文：**保留中间的空行**，只去掉首尾的空行。
String _joinLines(Iterable<String> lines) {
  final List<String> all = lines.toList(growable: false);
  int start = 0;
  int end = all.length;
  while (start < end && all[start].trim().isEmpty) {
    start += 1;
  }
  while (end > start && all[end - 1].trim().isEmpty) {
    end -= 1;
  }
  if (start >= end) {
    return '';
  }
  return all.sublist(start, end).join('\n');
}

/// 只用于「是不是重复行」的比较：折叠空白、剥掉已知发送人前缀。
///
/// 返回值不用于展示——展示永远用原行。
String _canonicalLine(String line, Set<String> senders) {
  String value = line.trim();
  for (final String sender in senders) {
    for (final String sep in const <String>['：', ':']) {
      final String prefix = '$sender$sep';
      if (value.startsWith(prefix)) {
        value = value.substring(prefix.length);
        break;
      }
    }
  }
  return value.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 一条通知里的发送人汇总。
class _SenderSummary {
  const _SenderSummary({this.sender, this.multiple = false});

  /// 唯一发送人。只有「每条带正文的消息都有发送人、且全同」时才敢填。
  final String? sender;

  /// 出现了多位发送人。
  final bool multiple;
}

_SenderSummary _sendersOf(List<CapturedMessageLine> lines) {
  final List<CapturedMessageLine> withText = lines
      .where((CapturedMessageLine line) => (line.text ?? '').trim().isNotEmpty)
      .toList(growable: false);
  if (withText.isEmpty) {
    return const _SenderSummary();
  }
  final Set<String> senders = <String>{};
  bool everyLineHasSender = true;
  for (final CapturedMessageLine line in withText) {
    final String? sender = _clean(line.sender);
    if (sender == null) {
      everyLineHasSender = false;
    } else {
      senders.add(sender);
    }
  }
  if (senders.length >= 2) {
    return const _SenderSummary(multiple: true);
  }
  if (senders.length == 1 && everyLineHasSender) {
    return _SenderSummary(sender: senders.single);
  }
  // 有正文但发送人缺失（哪怕只有一条）：宁可写「未提供」，
  // 也不能把整段内容算到唯一那位发送人头上。
  return const _SenderSummary();
}

/// 群名：只认 `MessagingStyle.conversationTitle`。
String? _groupOf(CapturedNotification captured) {
  return _clean(captured.conversationTitle);
}

/// 群聊 / 私聊 / 未知。
///
/// - 多位发送人 → 群聊（结构上就不可能是私聊）；
/// - 有会话名、没有发送人 → 群聊（群消息摘要常不带发送人）；
/// - 会话名与发送人相同 → 私聊；
/// - 其余 → 未知，界面「有什么显示什么」。
MessageSourceType? _typeOf(String? group, _SenderSummary senders) {
  if (senders.multiple) {
    return MessageSourceType.group;
  }
  if (group == null) {
    return null;
  }
  if (senders.sender == null) {
    return MessageSourceType.group;
  }
  return group == senders.sender ? MessageSourceType.direct : MessageSourceType.group;
}

String? _clean(String? value) {
  if (value == null) {
    return null;
  }
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

// ---------------------------------------------------------------------------
// 指纹与身份
// ---------------------------------------------------------------------------

/// 内容指纹。
///
/// 参与计算的字段：包名、会话名、发送人、标题、正文、结构化消息行。
/// **会话名与发送人必须在里面**：否则不同群发同一句话会被当成同一条。
String fingerprintOf(CapturedNotification captured) {
  final StringBuffer buffer = StringBuffer()
    ..write(captured.packageName)
    ..write('\u0001')
    ..write(captured.conversationTitle ?? '')
    ..write('\u0001')
    // 指纹沿用 V2.17 的口径（最后一条消息的发送人）。换口径会让升级后
    // 老回执全部对不上，同一条通知被当成新内容再存一遍——去重身份必须稳定。
    ..write(_lastSenderOf(captured) ?? '')
    ..write('\u0001')
    ..write(captured.title ?? '')
    ..write('\u0001')
    ..write(captured.text ?? '')
    ..write('\u0001')
    ..write(captured.bigText ?? '')
    ..write('\u0001')
    ..write(captured.textLines.join('\u0002'))
    ..write('\u0001')
    ..write(captured.messages
        .map((CapturedMessageLine m) => m.fingerprintPart)
        .join('\u0002'));
  return _hash64(buffer.toString());
}

/// 只给指纹用：最后一条带发送人的消息。
///
/// **不用于展示**。展示要看每一条自己的发送人，见 [_sendersOf]。
String? _lastSenderOf(CapturedNotification captured) {
  for (int i = captured.messages.length - 1; i >= 0; i--) {
    final String? sender = _clean(captured.messages[i].sender);
    if (sender != null) {
      return sender;
    }
  }
  return null;
}

/// 消息 id（第一条）。
///
/// - 有 `key`：身份 = 包名 + key。同一通知的更新都落在这一条上。
/// - 没有 `key`：身份 = 包名 + 内容指纹 + 发布时间。
String messageIdOf(CapturedNotification captured) {
  final String? key = captured.key;
  final String identity = (key != null && key.isNotEmpty)
      ? '${captured.packageName}\u0001key\u0001$key'
      : '${captured.packageName}\u0001fp\u0001${fingerprintOf(captured)}'
          '\u0001${captured.postedAt.millisecondsSinceEpoch}';
  return 'notif-${_hash64(identity)}';
}

/// 同一通知的「后续更新」消息 id。
///
/// 由「包名 + key + 内容指纹」决定：同一段内容无论重放多少次都是同一个 id，
/// 所以「写库成功但还没来得及确认暂存」时重试，只会被判成重复，不会多出一条。
String revisionMessageIdOf(CapturedNotification captured, String fingerprint) {
  final String identity =
      '${captured.packageName}\u0001rev\u0001${captured.key ?? ''}\u0001$fingerprint';
  return 'notif-${_hash64(identity)}';
}

/// 64 位稳定哈希（两路 FNV-1a 32 拼接）。
String _hash64(String input) => '${_fnv1a32(input)}${_fnv1a32('#taskflow\u0001$input')}';

String _fnv1a32(String input) {
  int hash = 0x811C9DC5;
  for (final int byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

// ---------------------------------------------------------------------------
// 收取与入库
// ---------------------------------------------------------------------------

/// 一次收取的内部结果：给用户看的报告 + 可以确认删除的暂存项。
class _IngestOutcome {
  _IngestOutcome({required this.report, required this.ackable});

  final NotificationIngestReport report;
  final List<String> ackable;
}

/// 把暂存队列里的通知收进消息列表。
///
/// 依赖三样东西，都可替换（测试里塞 fake）：
/// - [NotificationListenerGateway]：拿原生暂存队列、确认删除；
/// - [NotificationReceiptRepository]：去重；
/// - [ArrangementStore]：写入（**唯一**可写数据源，不直接碰 SQLite）。
class NotificationIngest {
  NotificationIngest({
    required NotificationListenerGateway gateway,
    required NotificationReceiptRepository receipts,
    ArrangementStore? store,
    DateTime Function()? clock,
  })  : _gateway = gateway,
        _receipts = receipts,
        _store = store ?? ArrangementStore.instance,
        _clock = clock ?? DateTime.now;

  static NotificationIngest? _instance;

  /// 全局实例。启动时由 [attach] 装配；未装配时返回 null。
  static NotificationIngest? get instance => _instance;

  /// 启动时装配。
  static NotificationIngest attach({
    required NotificationListenerGateway gateway,
    required NotificationReceiptRepository receipts,
  }) {
    final NotificationIngest created = NotificationIngest(
      gateway: gateway,
      receipts: receipts,
    );
    _instance = created;
    return created;
  }

  /// 测试用：摘掉全局实例，别让一个用例的网关影响下一个用例。
  static void detachForTest() {
    _instance = null;
  }

  final NotificationListenerGateway _gateway;
  final NotificationReceiptRepository _receipts;
  final ArrangementStore _store;
  final DateTime Function() _clock;

  /// 取走原生暂存队列并入库；**写库成功后才确认删除暂存项**。
  Future<NotificationIngestReport> pull() async {
    final NotificationDrainResult drained;
    try {
      drained = await _gateway.drain();
    } catch (error) {
      return NotificationIngestReport(
        error: '读取通知队列失败：${error.runtimeType}',
      );
    }
    if (drained.items.isEmpty) {
      return NotificationIngestReport(corrupt: drained.corrupt);
    }
    final _IngestOutcome outcome = await _ingest(drained.items);
    return _acknowledge(outcome, corrupt: drained.corrupt);
  }

  /// 用户主动点「同步当前通知」。**只有用户点了才会走这里**。
  Future<NotificationIngestReport> syncActive() async {
    final NotificationSyncResult result;
    try {
      result = await _gateway.syncActive();
    } catch (error) {
      return NotificationIngestReport(
        error: '同步当前通知失败：${error.runtimeType}',
      );
    }
    if (!result.ok) {
      return NotificationIngestReport(error: result.errorMessage);
    }
    if (result.items.isEmpty) {
      return NotificationIngestReport(corrupt: result.corrupt);
    }
    final _IngestOutcome outcome = await _ingest(result.items);
    return _acknowledge(outcome, corrupt: result.corrupt);
  }

  /// 把一批已拿到的通知入库。测试直接调它；**不涉及暂存确认**。
  Future<NotificationIngestReport> ingestItems(
    List<CapturedNotification> items,
  ) async {
    final _IngestOutcome outcome = await _ingest(items);
    return outcome.report;
  }

  Future<NotificationIngestReport> _acknowledge(
    _IngestOutcome outcome, {
    required int corrupt,
  }) async {
    NotificationIngestReport report = outcome.report.copyWith(corrupt: corrupt);
    if (outcome.ackable.isEmpty) {
      return report;
    }
    try {
      await _gateway.ack(outcome.ackable);
    } catch (_) {
      // 确认失败不是数据丢失：项还在暂存里，下次会再读一遍，
      // 消息 id 与回执会把它认成重复。如实告诉用户，不假装清干净了。
      report = report.copyWith(retryPending: outcome.ackable.length);
    }
    return report;
  }

  Future<_IngestOutcome> _ingest(List<CapturedNotification> items) async {
    // 应用名一次批量查：逐条查会把包管理器打成筛子。
    final Map<String, String?> labels = await _resolveLabels(items);

    int added = 0;
    int extended = 0;
    int superseded = 0;
    int duplicated = 0;
    int unparsable = 0;
    int skipped = 0;
    int failed = 0;
    final List<String> ackable = <String>[];

    for (final CapturedNotification captured in items) {
      try {
        final NotificationMessageDraft? draft = draftOf(
          captured,
          systemAppLabel: labels[captured.packageName],
        );
        if (draft == null) {
          // 系统只给了个空壳：这一条处理完了，确认删掉，不必下次再读。
          skipped += 1;
          _markAckable(ackable, captured);
          continue;
        }

        // 1) 先按通知身份找回执（包名 + 系统 key）。
        final NotificationReceipt? existing = await _receipts.findByIdentity(
          captured.packageName,
          notificationKey: captured.key,
        );
        if (existing != null) {
          if (existing.contentFingerprint == draft.fingerprint) {
            duplicated += 1;
            _markAckable(ackable, captured);
            continue;
          }

          final Arrangement? stored = existing.messageId == null
              ? null
              : _store.byMessageId(existing.messageId!);
          if (stored != null && _canExtendInPlace(stored, draft)) {
            // 新旧内容是「包含关系」：新内容没有丢掉任何旧行。
            // 就地扩展不覆盖任何东西——旧文本仍然完整地留在新正文里。
            final bool updated = await _store.applyMessage(
              draft
                  .revised(id: stored.id, revision: stored.notificationRevision)
                  .toInboxMessage(),
            );
            if (updated) {
              extended += 1;
              _markAckable(ackable, captured);
              await _safeSaveReceipt(
                draft,
                captured,
                messageId: stored.id,
                revisions: existing.revisions + 1,
              );
              continue;
            }
            // 返回 false 说明这条消息刚刚被处理 / 转成清单了：
            // 不能覆盖它，往下走「另存」那条路。
          }

          // 内容被替换 / 重新组织 / 旧消息已经处理过：**旧记录一个字不动**，
          // 新内容另存一条，用户两边都能看到。
          final NotificationMessageDraft revised = draft.revised(
            id: revisionMessageIdOf(captured, draft.fingerprint),
            revision: existing.revisions + 1,
          );
          final bool inserted = await _insert(revised);
          if (inserted) {
            added += 1;
            superseded += 1;
          } else {
            // 同一个 id 已经在库里：说明这一段内容之前就存过（重试 / 重放）。
            duplicated += 1;
          }
          _markAckable(ackable, captured);
          await _safeSaveReceipt(
            draft,
            captured,
            messageId: revised.id,
            revisions: existing.revisions + 1,
          );
          continue;
        }

        // 2) 没有 key（或没查到）：用内容指纹 + 时间窗兜一层。
        //    只在这一档启用时间窗，避免把"隔天又说一遍"吞掉。
        if (captured.key == null || captured.key!.isEmpty) {
          final NotificationReceipt? sameContent =
              await _receipts.findRecentByFingerprint(
            draft.fingerprint,
            since: captured.postedAt.subtract(kDuplicateContentWindow),
          );
          if (sameContent != null) {
            duplicated += 1;
            _markAckable(ackable, captured);
            continue;
          }
        }

        // 3) 新建消息。
        final bool inserted = await _insert(draft);
        if (!inserted) {
          // id 已存在（理论上第 1 步会拦下，这里是最后一道闸）。
          duplicated += 1;
          _markAckable(ackable, captured);
          await _safeSaveReceipt(draft, captured);
          continue;
        }
        added += 1;
        _markAckable(ackable, captured);
        await _safeSaveReceipt(draft, captured);
      } catch (error) {
        if (error is LocalWriteException) {
          // 写库失败：**不确认暂存**，下次收取会重试。
          failed += 1;
        } else {
          unparsable += 1;
          // 内容解析不了是确定结果，再读一遍还是一样：确认删掉，别反复卡住。
          _markAckable(ackable, captured);
        }
      }
    }

    return _IngestOutcome(
      report: NotificationIngestReport(
        added: added,
        extended: extended,
        superseded: superseded,
        duplicated: duplicated,
        unparsable: unparsable,
        skipped: skipped,
        failed: failed,
      ),
      ackable: ackable,
    );
  }

  /// 只有来自暂存、且处理结果已经确定的项才需要确认。
  void _markAckable(List<String> ackable, CapturedNotification captured) {
    final String? entryId = captured.entryId;
    if (entryId != null && entryId.isNotEmpty) {
      ackable.add(entryId);
    }
  }

  /// 新内容是否**完全包含**旧内容（可以就地扩展而不丢任何一行）。
  ///
  /// 三条硬条件：
  /// 1. 旧消息仍在待处理、没有安排、不在回收站——用户已经处理过的一律不动；
  /// 2. 旧正文的每一行都能在新正文里找到（逐行比较，忽略空白与发送人前缀）；
  /// 3. 新旧都带结构化消息时，旧消息的每一条（发送人 + 正文）都还在。
  bool _canExtendInPlace(Arrangement stored, NotificationMessageDraft draft) {
    if (stored.messageState != MessageState.pending ||
        stored.arrangementState != ArrangementState.none ||
        stored.isRecycled) {
      return false;
    }
    if (stored.originalText.trim().isEmpty) {
      return false;
    }

    final Set<String> senders = <String>{
      for (final MessageLine line in draft.messageLines)
        if (line.hasSender) line.sender!,
      if (stored.origin?.sender != null) stored.origin!.sender!,
    };
    final Set<String> newLines = <String>{
      for (final String line in '${draft.body}\n${draft.extraText}'.split('\n'))
        if (line.trim().isNotEmpty) _canonicalLine(line, senders),
    };

    if (stored.messageLines.isEmpty) {
      for (final String line in stored.originalText.split('\n')) {
        if (line.trim().isEmpty) {
          continue;
        }
        if (!newLines.contains(_canonicalLine(line, senders))) {
          return false;
        }
      }
      return true;
    }

    // 旧消息有逐条记录：新内容必须逐条包含（发送人可空，正文必须一致）。
    for (final MessageLine old in stored.messageLines) {
      if (!_containsLine(draft.messageLines, old, senders)) {
        return false;
      }
    }
    return true;
  }

  bool _containsLine(
    List<MessageLine> candidates,
    MessageLine old,
    Set<String> senders,
  ) {
    final String target = _canonicalLine(old.text, senders);
    for (final MessageLine candidate in candidates) {
      if (_canonicalLine(candidate.text, senders) != target) {
        continue;
      }
      if (old.hasSender && candidate.sender != old.sender) {
        continue;
      }
      return true;
    }
    return false;
  }

  Future<bool> _insert(NotificationMessageDraft draft) async {
    if (_store.byMessageId(draft.id) != null) {
      return false;
    }
    await _store.insertMessage(
      0,
      draft.toInboxMessage(),
      captureChannel: CaptureChannel.notification,
    );
    return true;
  }

  /// 回执写失败不该让"消息已经收进来了"变成一个失败操作：
  /// 最坏结果是同一条通知下次多核对一次（消息 id 是确定性的，不会多一条）。
  Future<void> _safeSaveReceipt(
    NotificationMessageDraft draft,
    CapturedNotification captured, {
    String? messageId,
    int? revisions,
  }) async {
    try {
      final NotificationReceipt? existing = await _receipts.findByIdentity(
        captured.packageName,
        notificationKey: captured.key,
      );
      await _receipts.save(
        NotificationReceipt(
          id: draft.id,
          packageName: captured.packageName,
          notificationKey: captured.key,
          postedAt: captured.postedAt,
          contentFingerprint: draft.fingerprint,
          messageId: messageId ?? draft.id,
          revisions: revisions ?? existing?.revisions ?? 0,
          createdAt: existing?.createdAt ?? _clock(),
          updatedAt: _clock(),
        ),
      );
    } catch (_) {
      // 有意吞掉：回执是"优化"，不是"事实"。
    }
  }

  /// 批量取应用名。拿不到就返回空表，由内置清单兜底。
  Future<Map<String, String?>> _resolveLabels(
    List<CapturedNotification> items,
  ) async {
    final Set<String> packages =
        items.map((CapturedNotification c) => c.packageName).toSet();
    if (packages.isEmpty) {
      return const <String, String?>{};
    }
    try {
      final List<SourceAppInfo> infos =
          await _gateway.appLabels(packages.toList(growable: false));
      return <String, String?>{
        for (final SourceAppInfo info in infos) info.packageName: info.label,
      };
    } catch (_) {
      return const <String, String?>{};
    }
  }
}
