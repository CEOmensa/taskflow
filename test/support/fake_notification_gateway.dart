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

  /// 非空时 drain 抛出它（模拟原生通道故障）。
  Object? drainError;

  /// 非空时 ack 抛出它（模拟确认失败）。
  Object? ackError;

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
    // **不删除**：模拟 V2.18「读不删、ack 才删」。
    final List<CapturedNotification> items = _withEntryIds();
    return NotificationDrainResult(
      items: items,
      corrupt: corrupt,
      pending: items.length,
    );
  }

  @override
  Future<int> ack(List<String> entryIds) async {
    ackCalls += 1;
    final Object? error = ackError;
    if (error != null) {
      throw error;
    }
    final int before = queue.length;
    queue.removeWhere(
      (CapturedNotification item) =>
          item.entryId != null && entryIds.contains(item.entryId),
    );
    ackedIds.addAll(entryIds);
    return before - queue.length;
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

/// 内存版回执仓储。
///
/// 与 SQLite 实现的关键差别：这里**故意不做唯一约束**，
/// 好让测试暴露"业务层没查重就写"的问题。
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
