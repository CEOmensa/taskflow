/// 系统通知 → 待处理消息（项目五）。
///
/// ## 这一层为什么在 Dart
///
/// 「这条通知是不是重复」「正文取哪一段」「谁算群名」「哪部分是发送人」
/// 全是判断，判断就一定会出错，出错就必须能写测试。把它们放在 Kotlin 里，
/// 只能靠真机手点验证；放在 Dart 里，[CapturedNotification] 是普通对象，
/// 任何组合都能在测试里造出来。
///
/// ## 三条不许越界
///
/// 1. **不猜**：群名只认 `MessagingStyle.conversationTitle`，发送人只认
///    `MessagingStyle` 的 sender。正文里那句「张三：你好」是文本，不是字段。
/// 2. **不改写**：正文原样保存（含换行），不做任何规则替换、不提摘要、
///    不去表情。规则识别只影响"要不要建安排"，不影响存下来的原文。
/// 3. **不静默丢**：解析不出正文的算 `skipped`，写库失败的算 `failed`，
///    重复的算 `duplicated`——三种都进 [NotificationIngestReport]，界面
///    能说出到底发生了什么。
library;

import 'dart:convert';

import '../../shared/data/arrangement_store.dart';
import '../../shared/models/arrangement.dart';
import '../../shared/models/inbox_message.dart';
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
/// **只在 key 缺失时启用**：key 存在时那个才是权威身份。
const Duration kDuplicateContentWindow = Duration(minutes: 10);

/// 一次收取的结果。
///
/// 每一档都要能单独回答「为什么我的消息没多」：
/// 是重复了、没内容、还是写不进去。
class NotificationIngestReport {
  const NotificationIngestReport({
    this.added = 0,
    this.revisions = 0,
    this.duplicated = 0,
    this.unparsable = 0,
    this.skipped = 0,
    this.failed = 0,
    this.error,
  });

  /// 新进入待处理的消息条数。
  final int added;

  /// 已收过、但正文变了的通知条数（原文保持不变，只记一次变更）。
  final int revisions;

  /// 完全重复、跳过的条数。
  final int duplicated;

  /// 字段残缺到无法解析的条数。
  final int unparsable;

  /// 解析出来但没有可保存文本的条数。
  final int skipped;

  /// 写库失败条数。**这些通知不会被丢弃**：回执没写，下次收取会重试。
  final int failed;

  /// 整体失败原因（网关不可用、drain 抛错等）。非空时上面各档都为 0。
  final String? error;

  bool get ok => error == null;

  /// 有实际变化：新建或变更。界面只在这是 true 时提示。
  bool get changed => added > 0 || revisions > 0;

  int get total => added + revisions + duplicated + unparsable + skipped + failed;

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
    if (revisions > 0) {
      parts.add('$revisions 条通知有更新');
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
    if (failed > 0) {
      parts.add('$failed 条保存失败，下次收取会重试');
    }
    if (parts.isEmpty) {
      return '没有新的系统通知';
    }
    return parts.join(' · ');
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
    this.summarySource = BrowsingTitleSource.none,
    this.notificationKey,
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

  final MessageOrigin origin;
  final DateTime receivedAt;
  final String fingerprint;
  final String packageName;
  final String? notificationKey;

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
    );
  }
}

/// 把一条系统通知解析成消息草稿。
///
/// [systemAppLabel] 是系统给的应用名（可能为空）。返回 null 表示这条通知
/// 没有任何可以保存的文本——不是错误，是系统本来就只发了一个空壳。
NotificationMessageDraft? draftOf(
  CapturedNotification captured, {
  String? systemAppLabel,
}) {
  final String body = bodyOf(captured);
  if (body.trim().isEmpty) {
    return null;
  }

  final String? sender = _senderOf(captured);
  final String? group = _groupOf(captured);
  final String appName = appDisplayNameOf(captured.packageName, systemAppLabel);
  final BrowsingTitle title = browsingTitleOf(
    captured,
    body: body,
    sender: sender,
    groupName: group,
    appLabel: appName,
  );

  return NotificationMessageDraft(
    id: messageIdOf(captured),
    body: body,
    summary: title.text,
    summarySource: title.source,
    notificationTitle: (captured.title ?? '').trim(),
    origin: MessageOrigin(
      app: messageSourceOf(captured.packageName),
      appName: appName,
      type: _typeOf(group, sender),
      groupName: group,
      sender: sender,
    ),
    receivedAt: captured.postedAt,
    fingerprint: fingerprintOf(captured),
    packageName: captured.packageName,
    notificationKey: captured.key,
  );
}

/// 正文取哪一段。
///
/// 规则只有一条：**在系统给的这几段里，取字符最多的那一段**。
///
/// 为什么不是固定优先级：同一条通知里 `text` 与 `bigText` 谁更全由应用决定，
/// 而 `MessagingStyle` 的 `text` **只有最后一条消息**，全部消息在
/// `EXTRA_MESSAGES` 里（2026-11-29 在 Android 14 模拟器上实测：
/// 两条消息的群通知 `android.text` = 「第二条消息内容」，
/// `android.messages` = 2 条）。固定按 `text` 优先就会把前几条丢掉。
///
/// 并列时按这个顺序保留先出现的（`bigText` > `text` > `textLines` >
/// `MessagingStyle` 行）：内容一样长的时候，选应用自己排版好的那份。
///
/// **不做任何改写**：换行、标点、表情原样保留。
String bodyOf(CapturedNotification captured) {
  final List<String> candidates = <String>[
    captured.bigText ?? '',
    captured.text ?? '',
    _joinLines(captured.textLines),
    _joinLines(
      captured.messages
          .map((CapturedMessageLine m) => m.text ?? '')
          .where((String t) => t.trim().isNotEmpty),
    ),
  ];

  String best = '';
  int bestLength = 0;
  for (final String candidate in candidates) {
    final int length = candidate.trim().length;
    if (length == 0) {
      continue;
    }
    if (length > bestLength) {
      best = candidate;
      bestLength = length;
    }
  }
  return best;
}

/// 逐行拼回正文：**保留中间的空行**，只去掉首尾的空行。
///
/// 中间的空行是系统给的排版（「今天」/ 空行 /「三条新消息」），去掉就把
/// 分段抹平了；首尾的空行只是数组两端的填充，留着会让正文以一个空行开头。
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

/// 发送人：只认 `MessagingStyle` 明确给出的那个，取最后一条消息的发送人。
///
/// 为什么是"最后一条"：通知栏展示的是最新那条，用户点进来的上下文也以
/// 最新为准。取全部发送人拼起来只会变成一串人名。
String? _senderOf(CapturedNotification captured) {
  for (int i = captured.messages.length - 1; i >= 0; i--) {
    final String? sender = captured.messages[i].sender;
    if (sender != null && sender.trim().isNotEmpty) {
      return sender.trim();
    }
  }
  return null;
}

/// 群名：只认 `MessagingStyle.conversationTitle`。
///
/// 普通通知的 `title` 可能写的是群名，也可能是"微信"或联系人名，
/// 系统没有承诺——拿它当群名就是猜，所以不拿。
String? _groupOf(CapturedNotification captured) {
  final String? conversation = captured.conversationTitle;
  if (conversation != null && conversation.trim().isNotEmpty) {
    return conversation.trim();
  }
  return null;
}

/// 群聊 / 私聊 / 未知。
///
/// 只在**系统同时给了会话名和发送人**时才敢下判断：
/// 两者不同 → 群聊；相同 → 私聊（私聊的会话名就是对方名字）。
/// 缺任何一个都返回 null，界面走「有什么显示什么」那条路。
MessageSourceType? _typeOf(String? group, String? sender) {
  if (group == null) {
    return null;
  }
  if (sender == null) {
    // 有会话名但没有发送人：多半是群（群消息的通知摘要里不一定带发送人）。
    // 这是基于"系统给了会话名"的形态判断，不是从文本里猜人名。
    return MessageSourceType.group;
  }
  return group == sender ? MessageSourceType.direct : MessageSourceType.group;
}

// ---------------------------------------------------------------------------
// 指纹与身份
// ---------------------------------------------------------------------------

/// 内容指纹。
///
/// 参与计算的字段：包名、会话名、发送人、标题、正文、结构化消息行。
/// **会话名与发送人必须在里面**：否则不同群发同一句话会被当成同一条，
/// 而需求明确要求"不同群、不同发送人不能仅因标题相同而合并"。
String fingerprintOf(CapturedNotification captured) {
  final StringBuffer buffer = StringBuffer()
    ..write(captured.packageName)
    ..write('\u0001')
    ..write(captured.conversationTitle ?? '')
    ..write('\u0001')
    ..write(_senderOf(captured) ?? '')
    ..write('\u0001')
    ..write(captured.title ?? '')
    ..write('\u0001')
    ..write(captured.text ?? '')
    ..write('\u0001')
    ..write(captured.bigText ?? '')
    ..write('\u0001')
    ..write(captured.textLines.join('\u0002'))
    ..write('\u0001')
    ..write(captured.messages.map((CapturedMessageLine m) => m.fingerprintPart).join('\u0002'));
  return _hash64(buffer.toString());
}

/// 消息 id。
///
/// **基于通知身份，不基于内容**：同一条通知被更新（正文变了）时，
/// id 必须保持一致，否则每次更新都会长出一条新消息。
///
/// - 有 `key`：身份 = 包名 + key。同一通知的更新都落在这一条上。
/// - 没有 `key`：身份 = 包名 + 内容指纹 + **发布时间**。这里必须带时间：
///   内容指纹不含时间，若不区分，同一句话隔天又说一遍就会被 id 唯一性
///   挡下来（而它明明是两条不同的消息）。带上 postTime 之后，
///   「同一次投递被重复读两次」仍然是同一个 id，这正是我们要的。
String messageIdOf(CapturedNotification captured) {
  final String? key = captured.key;
  final String identity = (key != null && key.isNotEmpty)
      ? '${captured.packageName}\u0001key\u0001$key'
      : '${captured.packageName}\u0001fp\u0001${fingerprintOf(captured)}'
          '\u0001${captured.postedAt.millisecondsSinceEpoch}';
  return 'notif-${_hash64(identity)}';
}

/// 64 位稳定哈希（两路 FNV-1a 32 拼接）。
///
/// 为什么不用 SHA-256：项目零第三方依赖，`dart:convert` 里没有摘要算法。
/// 这里不需要密码学强度，只需要"同一输入必然同一输出、不同输入几乎不撞"。
/// 两路 32 位（第二路加盐）合起来是 64 位，对"几百条通知"这个量级足够。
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

/// 把暂存队列里的通知收进消息列表。
///
/// 依赖三样东西，都可替换（测试里塞 fake）：
/// - [NotificationListenerGateway]：拿原生暂存队列；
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

  /// 取走原生暂存队列并入库。
  Future<NotificationIngestReport> pull() async {
    final List<CapturedNotification> items;
    try {
      items = await _gateway.drain();
    } catch (error) {
      return NotificationIngestReport(
        error: '读取通知队列失败：${error.runtimeType}',
      );
    }
    if (items.isEmpty) {
      return const NotificationIngestReport();
    }
    return ingestItems(items);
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
      return const NotificationIngestReport();
    }
    return ingestItems(result.items);
  }

  /// 把一批已拿到的通知入库。测试直接调它。
  Future<NotificationIngestReport> ingestItems(
    List<CapturedNotification> items,
  ) async {
    // 应用名一次批量查：逐条查会把包管理器打成筛子。
    final Map<String, String?> labels = await _resolveLabels(items);

    int added = 0;
    int revisions = 0;
    int duplicated = 0;
    int unparsable = 0;
    int skipped = 0;
    int failed = 0;

    for (final CapturedNotification captured in items) {
      try {
        final NotificationMessageDraft? draft = draftOf(
          captured,
          systemAppLabel: labels[captured.packageName],
        );
        if (draft == null) {
          skipped += 1;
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
            continue;
          }
          // 正文变了：**不覆盖已保存的原文**，只记一次变更。
          await _receipts.save(
            existing.copyWith(
              revisions: existing.revisions + 1,
              updatedAt: _clock(),
            ),
          );
          revisions += 1;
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
            continue;
          }
        }

        // 3) 新建消息。
        final bool inserted = await _insert(draft);
        if (!inserted) {
          // id 已存在（理论上第 1 步会拦下，这里是最后一道闸）：
          // 补一条回执，把身份登记上，以后就走"重复"分支。
          duplicated += 1;
          await _safeSaveReceipt(draft, captured);
          continue;
        }
        added += 1;
        await _safeSaveReceipt(draft, captured);
      } catch (error) {
        if (error is LocalWriteException) {
          // 写库失败：**不写回执**，下次收取会重试。
          failed += 1;
        } else {
          unparsable += 1;
        }
      }
    }

    return NotificationIngestReport(
      added: added,
      revisions: revisions,
      duplicated: duplicated,
      unparsable: unparsable,
      skipped: skipped,
      failed: failed,
    );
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
  /// 最坏结果是同一条通知下次多收一次（还有 id 唯一性兜着）。
  Future<void> _safeSaveReceipt(
    NotificationMessageDraft draft,
    CapturedNotification captured,
  ) async {
    try {
      await _receipts.save(
        NotificationReceipt(
          id: draft.id,
          packageName: captured.packageName,
          notificationKey: captured.key,
          postedAt: captured.postedAt,
          contentFingerprint: draft.fingerprint,
          messageId: draft.id,
          createdAt: _clock(),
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
