import 'package:taskflow/data/models/notification_receipt.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/repositories/repositories.dart';

/// 可编程的通知网关，给项目五的测试用。
///
/// 真机上极难复现的状态（未授权、已授权未连接、服务断开后重连、
/// drain 抛错）在这里都只是一次赋值。
class FakeNotificationListenerGateway implements NotificationListenerGateway {
  NotificationAuthorization auth = const NotificationAuthorization(
    supported: true,
    granted: false,
    connected: false,
  );

  /// 当前白名单（原生侧的真实值在 SharedPreferences 里）。
  List<String> sources = <String>[];

  /// 下一次 drain / syncActive 会返回的通知。
  List<CapturedNotification> queue = <CapturedNotification>[];

  /// 指定 syncActive 的结果；null 表示"把 queue 全给出去"。
  NotificationSyncResult? activeResult;

  /// 包名 → 系统应用名。
  Map<String, String?> labels = <String, String?>{};

  /// 已安装的包名。
  Set<String> installed = <String>{};

  bool settingsOpened = false;
  int drainCalls = 0;
  int syncCalls = 0;
  int ackCalls = 0;

  /// 累计确认过的 entryId。
  final List<String> ackedIds = <String>[];

  /// 暂存里读不出的条数（模拟损坏密文）。
  int corrupt = 0;

  /// 读不出又没能隔离的条数（仍留在暂存里）。
  int quarantineFailed = 0;

  /// 文件 I/O 读失败的条数（原文件还在）。
  int readFailed = 0;

  /// 处理时出现无法归类异常的条数（原文件还在）。
  int unknownFailed = 0;

  /// 旧队列迁移没走完的原因码。
  String? legacyError;

  /// 旧队列还没搬完的条数（内容仍在旧文件里）。
  int legacyPending = 0;

  /// 迁移是否已经**停住**（进度无法验证，不会自动恢复）。
  bool legacyHalted = false;

  /// 已搬进新暂存、这一轮却不会被交出来的旧队列条数。
  int legacyHeldBack = 0;

  /// 隔离目录超限、但为保住旧队列恢复证据而没有裁到上限以内。
  bool quarantinePruneDeferred = false;

  /// 隔离目录这次**没能清理**（目录读不出 / 删不掉）。
  bool quarantinePruneFailed = false;

  /// 密文里没有 entryId / 与文件名不一致的条数。
  int idMissing = 0;
  int idMismatch = 0;

  /// 结构不合格、`fromMap` 会拒收的条目（模拟坏字段）。
  ///
  /// 它们会出现在 drain 结果之外，但带 entryId：验证「坏项不静默消失、
  /// 被报成无法解析并确认删除」。
  final List<String> invalidEntryIds = <String>[];

  /// 非空时 drain 抛出它（模拟原生通道故障）。
  Object? drainError;

  /// 非空时 drain 直接报错（模拟原生 `drainAsync` 捕获异常后回错误码）。
  String? drainErrorCode;

  /// 非空时 ack 抛出它（模拟确认失败）。
  Object? ackError;

  /// ack 时**只删前 N 个**（模拟原生只删掉一部分）。
  ///
  /// 0 = 全部删掉。这是「原生返回的实际删除数少于请求数」那类情况的开关。
  int ackDeleteLimit = 0;

  /// 强制 ack 只回一个数量（不回明细），模拟老原生。
  ///
  /// 数量超出请求数就是「原生回执不可信」那一档。
  int? ackReturnOverride;

  int _entrySeq = 0;

  /// 给没有 entryId 的条目补一个，模拟原生暂存的文件名。
  List<CapturedNotification> _withEntryIds() {
    queue = queue
        .map((CapturedNotification item) => item.entryId == null
            ? item.withEntryId('e${++_entrySeq}')
            : item)
        .toList();
    return List<CapturedNotification>.of(queue);
  }

  @override
  Future<NotificationAuthorization> status() async => auth;

  @override
  Future<bool> openSystemSettings() async {
    settingsOpened = true;
    return true;
  }

  @override
  Future<List<String>> enabledSources() async => List<String>.of(sources);

  @override
  Future<List<String>> setEnabledSources(List<String> packages) async {
    sources = List<String>.of(packages)..sort();
    return sources;
  }

  @override
  Future<List<SourceAppInfo>> appLabels(List<String> packages) async {
    return packages
        .map((String pkg) => SourceAppInfo(
              packageName: pkg,
              label: labels[pkg],
              installed: installed.contains(pkg),
            ))
        .toList(growable: false);
  }

  @override
  Future<NotificationDrainResult> drain() async {
    drainCalls += 1;
    final Object? error = drainError;
    if (error != null) {
      throw error;
    }
    final String? code = drainErrorCode;
    if (code != null) {
      // 与原生 `emptyDrain` 一致：报错的同时**照样带出这一轮已经发生的事**
      // （隔离了几条、旧队列停在哪）。真实原生就是这么回来的，替身不能把它
      // 简化成"只有一行错误"——否则测不出上层有没有把这些事实丢掉。
      return NotificationDrainResult(
        errorMessage: '读取通知队列失败（$code）',
        corrupt: corrupt,
        quarantineFailed: quarantineFailed,
        readFailed: readFailed,
        unknownFailed: unknownFailed,
        legacyPending: legacyPending,
        legacyError: legacyError,
        legacyHalted: legacyHalted,
        legacyHeldBack: legacyHeldBack,
        quarantinePruneDeferred: quarantinePruneDeferred,
        quarantinePruneFailed: quarantinePruneFailed,
        idMissing: idMissing,
        idMismatch: idMismatch,
      );
    }
    // **不删除**：模拟 V2.18「读不删、ack 才删」。
    final List<CapturedNotification> items = _withEntryIds();
    return NotificationDrainResult(
      items: items,
      corrupt: corrupt,
      quarantineFailed: quarantineFailed,
      readFailed: readFailed,
      unknownFailed: unknownFailed,
      invalid: invalidEntryIds.length,
      invalidEntryIds: List<String>.of(invalidEntryIds),
      legacyPending: legacyPending,
      legacyError: legacyError,
      legacyHalted: legacyHalted,
      legacyHeldBack: legacyHeldBack,
      quarantinePruneDeferred: quarantinePruneDeferred,
      quarantinePruneFailed: quarantinePruneFailed,
      idMissing: idMissing,
      idMismatch: idMismatch,
      pending: items.length + invalidEntryIds.length,
    );
  }

  /// 逐项确认，与原生语义一致：
  /// - 非法 ID（含路径片段、空串）拒绝执行；
  /// - 已经不存在的记 missing（重复确认是正常情况）；
  /// - [ackDeleteLimit] 限制这一轮真正删掉的条数，其余记 failed；
  /// - [ackReturnOverride] 非空时只回数量，模拟老原生 / 不可信回执。
  @override
  Future<NotificationAckResult> ack(List<String> entryIds) async {
    ackCalls += 1;
    final Object? error = ackError;
    if (error != null) {
      throw error;
    }
    ackedIds.addAll(entryIds);
    final int? forced = ackReturnOverride;
    if (forced != null) {
      // 先按真实语义删一次，再只把数量报给调用方。
      _removeUpTo(entryIds);
      return NotificationAckResult(unverifiedCount: forced);
    }
    final _FakeAckOutcome outcome = _removeUpTo(entryIds);
    return NotificationAckResult(
      deleted: outcome.deleted,
      missing: outcome.missing,
      invalid: outcome.invalid,
      failed: outcome.failed,
    );
  }

  _FakeAckOutcome _removeUpTo(List<String> entryIds) {
    final List<String> deleted = <String>[];
    final List<String> missing = <String>[];
    final List<String> invalid = <String>[];
    final List<String> failed = <String>[];
    int budget = ackDeleteLimit <= 0 ? entryIds.length : ackDeleteLimit;
    for (final String id in entryIds) {
      if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(id)) {
        invalid.add(id);
        continue;
      }
      final int at = queue.indexWhere(
        (CapturedNotification item) => item.entryId == id,
      );
      if (at < 0) {
        missing.add(id);
        continue;
      }
      if (budget <= 0) {
        failed.add(id);
        continue;
      }
      queue.removeAt(at);
      deleted.add(id);
      budget -= 1;
    }
    return _FakeAckOutcome(
      deleted: deleted,
      missing: missing,
      invalid: invalid,
      failed: failed,
    );
  }

  @override
  Future<NotificationSyncResult> syncActive() async {
    syncCalls += 1;
    final NotificationSyncResult? preset = activeResult;
    if (preset != null) {
      return preset;
    }
    final List<CapturedNotification> items = _withEntryIds();
    return NotificationSyncResult(items: items, corrupt: corrupt);
  }
}

class _FakeAckOutcome {
  const _FakeAckOutcome({
    required this.deleted,
    required this.missing,
    required this.invalid,
    required this.failed,
  });

  final List<String> deleted;
  final List<String> missing;
  final List<String> invalid;
  final List<String> failed;
}

/// 内存版回执仓储。
///
/// 与 SQLite 实现保持**同一套约束**：`(package_name, notification_key)`
/// 唯一（key 非空时）。真实库里这条约束由 `ux_receipts_key` 保证，写入用
/// `ConflictAlgorithm.replace`；内存版如果放任两行同 key 的回执共存，
/// 测试就会看到生产上不可能出现的状态（同一通知两条回执），
/// 从而对「回执被替换」这件事得出错误结论。
class InMemoryNotificationReceiptRepository
    implements NotificationReceiptRepository {
  final Map<String, NotificationReceipt> rows = <String, NotificationReceipt>{};

  /// 打开后所有写入失败（模拟磁盘满）。
  bool failWrites = false;

  int saveCount = 0;

  @override
  Future<List<NotificationReceipt>> loadAll() async => rows.values.toList();

  @override
  Future<NotificationReceipt?> findByIdentity(
    String packageName, {
    String? notificationKey,
  }) async {
    final String? key = notificationKey?.trim();
    if (key == null || key.isEmpty) {
      return null;
    }
    for (final NotificationReceipt receipt in rows.values) {
      if (receipt.packageName == packageName &&
          receipt.notificationKey == key) {
        return receipt;
      }
    }
    return null;
  }

  @override
  Future<NotificationReceipt?> findRecentByFingerprint(
    String fingerprint, {
    required DateTime since,
  }) async {
    NotificationReceipt? best;
    for (final NotificationReceipt receipt in rows.values) {
      if (receipt.contentFingerprint != fingerprint) {
        continue;
      }
      if (receipt.postedAt.isBefore(since)) {
        continue;
      }
      if (best == null || receipt.postedAt.isAfter(best.postedAt)) {
        best = receipt;
      }
    }
    return best;
  }

  @override
  Future<void> save(NotificationReceipt receipt) async {
    if (failWrites) {
      throw StateError('receipt write blocked');
    }
    saveCount += 1;
    // 模拟 ux_receipts_key + ConflictAlgorithm.replace：同 key 的旧行被替换。
    final String? key = receipt.notificationKey?.trim();
    if (key != null && key.isNotEmpty) {
      rows.removeWhere(
        (String _, NotificationReceipt row) =>
            row.packageName == receipt.packageName &&
            row.notificationKey == key &&
            row.id != receipt.id,
      );
    }
    rows[receipt.id] = receipt;
  }

  @override
  Future<int> deleteAll() async {
    final int count = rows.length;
    rows.clear();
    return count;
  }
}

/// 造一条通知。默认是"微信群里李四说了一句话"。
///
/// 注意 [text] 的默认值写在参数上，而不是函数体里的 `text ?? '默认'`：
/// 后者分不清"没传"和"显式传了 null"，会让「多行通知」「MessagingStyle」
/// 这类"没有单一正文"的用例悄悄多出一句默认正文。
CapturedNotification capturedNotification({
  String packageName = 'com.tencent.mm',
  String? key = 'k-1',
  DateTime? postedAt,
  String? title = '2024级高数A班学习交流群',
  String? text = '李四：明天高数作业记得交到第三章',
  String? bigText,
  List<String> textLines = const <String>[],
  String? conversationTitle,
  List<CapturedMessageLine> messages = const <CapturedMessageLine>[],
  String? category = 'msg',
}) {
  return CapturedNotification(
    packageName: packageName,
    key: key,
    postedAt: postedAt ?? DateTime(2026, 11, 29, 12, 0),
    title: title,
    text: text,
    bigText: bigText,
    textLines: textLines,
    category: category,
    conversationTitle: conversationTitle,
    messages: messages,
    capturedAt: DateTime(2026, 11, 29, 12, 0),
  );
}
