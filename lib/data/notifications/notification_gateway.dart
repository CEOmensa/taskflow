/// 通知监听与 Flutter 之间的网关（项目五）。
///
/// ## 为什么要抽一层接口
///
/// 「有没有通知使用权」只有 Android 原生侧知道，而所有业务判断（去重、
/// 解析、入库、界面状态）都在 Dart 侧。中间抽一层 [NotificationListenerGateway]，
/// 换来两件事：
///
/// 1. 测试里可以塞一个 [FakeNotificationListenerGateway]，把「未授权 /
///    已授权未连接 / 服务断开后重连」这些真机上极难复现的状态跑一遍；
/// 2. 非 Android 环境（`flutter test` 的 VM）拿不到原生通道，网关自己
///    降级成「不支持」，而不是让每个调用方各写一遍 try/catch。
///
/// ## 一条边界
///
/// 这个网关**只搬字段**，不做任何解析或判断。它拿回来的
/// [CapturedNotification] 就是原生抄过来的原样内容。
library;

import 'package:flutter/services.dart';

import 'captured_notification.dart';

/// 原生通道名。改动要同步改 `NotificationBridge.kt`。
const MethodChannel kNotificationListenerChannel =
    MethodChannel('cn.edu.cumt.taskflow/notification-listener');

/// 通知使用权的四档真实状态。
///
/// 「已授权但未连接」是**正常**状态，不是错误：用户在系统设置里刚勾上、
/// 手机刚重启完、系统还没来得及绑定，都会停在这一档。界面要说清楚，
/// 不能让用户以为授权失败了。
enum NotificationAuthState {
  /// 有权限，服务也连上了：现在应该在收通知。
  connected('已授权 · 服务已连接'),

  /// 有权限，服务没连上：常见于刚授权或刚重启。
  grantedNotConnected('已授权 · 等待系统连接'),

  /// 没有权限（用户没勾，或者后来撤销了）。
  revoked('未授权'),

  /// 这台设备/这个构建拿不到原生通道（例如在桌面或测试环境里跑）。
  unsupported('当前环境不支持通知监听');

  const NotificationAuthState(this.label);

  final String label;

  /// 现在能不能真的收到通知。
  bool get canReceive => this == NotificationAuthState.connected;
}

/// 授权与运行状态快照。
class NotificationAuthorization {
  const NotificationAuthorization({
    required this.supported,
    required this.granted,
    required this.connected,
    this.lastConnectedAt,
    this.lastDisconnectedAt,
    this.lastError,
    this.legacyHeldBack = 0,
    this.legacyHalted = false,
    this.acceptedTotal = 0,
    this.droppedTotal = 0,
    this.droppedInSession = 0,
    this.corruptTotal = 0,
  });

  /// 拿不到原生通道时的降级值。**不假装已授权**。
  const NotificationAuthorization.unsupported()
      : supported = false,
        granted = false,
        connected = false,
        lastConnectedAt = null,
        lastDisconnectedAt = null,
        lastError = null,
        legacyHeldBack = 0,
        legacyHalted = false,
        acceptedTotal = 0,
        droppedTotal = 0,
        droppedInSession = 0,
        corruptTotal = 0;

  final bool supported;
  final bool granted;
  final bool connected;
  final DateTime? lastConnectedAt;
  final DateTime? lastDisconnectedAt;

  /// 最近一次**安全的**错误类型名（原生侧只写异常类名或固定短语）。
  ///
  /// 不含正文、群名、发送人——这一条在原生侧就守住了，Dart 侧拿不到。
  final String? lastError;

  /// 上一轮被挡下的旧迁移条目数：已搬进新暂存，但证明不了记过进度，
  /// 所以这一轮不交给上层（交出去会被确认删除，下一轮又搬一遍）。
  ///
  /// 只报"挡住了几条"，不含任何内容。
  final int legacyHeldBack;

  /// 旧队列的**后续**迁移已暂停，且不会自己恢复
  /// （进度不可信 / 丢失 / 旧文件状态说不清 / 至少一条旧内容格式处理不了）。
  ///
  /// 界面按它分档：停住时不能说"补记进度后就会收取"，那是保证不了的承诺。
  /// 但它**不表示本轮一条都没搬**——暂停前搬好的行照常收取，也不是所有
  /// 暂停原因都是"进度坏了"。
  final bool legacyHalted;

  /// 累计接收条数（跨进程重启）。
  final int acceptedTotal;

  /// 累计丢弃条数（队列满、单条过大、密文损坏都会计）。
  final int droppedTotal;

  /// 本次进程内丢弃条数。
  final int droppedInSession;

  /// 累计读不出（密钥不可用 / 密文损坏 / JSON 坏了）的暂存条数。
  ///
  /// 这些内容**无法恢复**；计数存在是为了让界面能如实说出来，
  /// 而不是让用户以为「每条通知都收进来了」。
  final int corruptTotal;

  NotificationAuthState get state {
    if (!supported) {
      return NotificationAuthState.unsupported;
    }
    if (!granted) {
      return NotificationAuthState.revoked;
    }
    return connected
        ? NotificationAuthState.connected
        : NotificationAuthState.grantedNotConnected;
  }

  static NotificationAuthorization fromMap(Object? raw) {
    if (raw is! Map) {
      return const NotificationAuthorization.unsupported();
    }
    return NotificationAuthorization(
      supported: true,
      granted: raw['granted'] == true,
      connected: raw['connected'] == true,
      lastConnectedAt: _epoch(raw['lastConnectedAt']),
      lastDisconnectedAt: _epoch(raw['lastDisconnectedAt']),
      lastError: _textOrNull(raw['lastError']),
      legacyHeldBack: _intOf(raw['legacyHeldBack']),
      legacyHalted: raw['legacyHalted'] == true,
      acceptedTotal: _intOf(raw['acceptedTotal']),
      droppedTotal: _intOf(raw['droppedTotal']),
      droppedInSession: _intOf(raw['droppedInSession']),
      corruptTotal: _intOf(raw['corruptTotal']),
    );
  }
}

/// 一个候选来源在系统里的情况。
class SourceAppInfo {
  const SourceAppInfo({
    required this.packageName,
    this.label,
    required this.installed,
  });

  final String packageName;

  /// 系统给出的应用名（`PackageManager.getApplicationLabel`）。
  ///
  /// 可能为空：Android 11 起包可见性受限，`<queries>` 里没声明的查不到。
  final String? label;

  final bool installed;
}

/// 一次 `drain` 的结果。
///
/// **取走 ≠ 删除**（V2.18）：这里返回的每一条都还留在加密暂存里，等调用方
/// 写库成功、按 [CapturedNotification.entryId] 逐条确认后才删。中途崩了，
/// 下次还能读到同一批——消息 id 是确定性的，不会因此多出一条。
class NotificationDrainResult {
  const NotificationDrainResult({
    this.items = const <CapturedNotification>[],
    this.corrupt = 0,
    this.invalid = 0,
    this.invalidEntryIds = const <String>[],
    this.quarantineFailed = 0,
    this.readFailed = 0,
    this.unknownFailed = 0,
    this.legacyPending = 0,
    this.legacyError,
    this.legacyHalted = false,
    this.legacyHeldBack = 0,
    this.quarantinePruneDeferred = false,
    this.quarantinePruneFailed = false,
    this.idMissing = 0,
    this.idMismatch = 0,
    this.pending = 0,
    this.errorMessage,
  });

  final List<CapturedNotification> items;

  /// 确认读不出、已经移入隔离目录的条数。
  ///
  /// 只有**能确认错误性质**的才计这里：Base64 / 密文认证失败 / JSON 明确无效。
  /// 密钥不可用、文件 I/O 失败、说不清的异常都**不算**——那三类在
  /// [readFailed] / [unknownFailed] 里，原文件还在。
  final int corrupt;

  /// 读不出**又没能隔离**的条数：它们还留在暂存里，下一轮会再试。
  ///
  /// 与 [corrupt] 分开：那不是"已放弃"，而是"这轮没处理成"。
  final int quarantineFailed;

  /// 文件读不出来（I/O / 权限）的条数。**原文件保留**，恢复后还能收。
  final int readFailed;

  /// 处理时出现无法归类的异常的条数。**不当作损坏**，原文件保留。
  final int unknownFailed;

  /// 结构上不合格、`fromMap` 拒收的条数（缺包名 / 缺发布时间）。
  ///
  /// 这些内容再读一遍也是同一个结果，所以会被确认删除并计入报告，
  /// 而不是像以前那样在 [items] 之外**静默消失**、永远留在暂存里。
  final int invalid;

  /// 上面那些不合格条目的 entryId，用于逐条确认。
  final List<String> invalidEntryIds;

  /// 旧版本单文件队列里**还没搬完**的条数。
  ///
  /// 迁移中途遇到密钥不可用 / 写盘失败 / 暂存已满时会停在原地并保留旧文件，
  /// 这些内容还在，只是这一轮没搬进来。不能让用户以为它们丢了。
  final int legacyPending;

  /// 迁移没走完/没开始的原因（`legacy_delete_failed` / `write_failed` / …）。
  ///
  /// 非空不等于内容丢了：旧文件留着，内容都在里面。
  /// 但它**不保证下次一定能继续**——[legacyHalted] 为 true 时就不会。
  final String? legacyError;

  /// 迁移**停住了**：进度无法证明完整（被截断 / 无校验的旧格式 / 读不出）、
  /// 进度文件丢失、或旧文件是否还在判断不了。这一轮一行都没搬，
  /// 而且**不会自动恢复**。
  ///
  /// 与「这一轮没搬完」必须分开：那种情况下次会接着搬，这种不会。
  /// 界面不能对用户承诺"下次会再试"。
  final bool legacyHalted;

  /// 已搬进新暂存、但这一轮**不会被交出来**的旧队列条数。
  ///
  /// 迁移证明不了「进度记过这一条」时留在暂存里挡住：交上去会被确认删除，
  /// 而同一行还在旧文件里，下一轮就会被再搬一遍。
  final int legacyHeldBack;

  /// 隔离目录超过保留上限，但为了保住旧队列的恢复证据（`bad/<id>.legacy`）
  /// 而没有裁到上限以内。
  ///
  /// 这是**取舍**，不是"清理完成"：界面不能把它说成一切正常。
  final bool quarantinePruneDeferred;

  /// 隔离目录这次**没能清理**（目录列不出来 / 该删的删不掉）。
  ///
  /// 与 [quarantinePruneDeferred] 分开：那个是主动取舍（为了保证据），
  /// 这个是执行失败。混成一个布尔，界面就会把"删不掉"说成"为了保证据暂不清理"。
  final bool quarantinePruneFailed;

  /// 密文里没有 `entryId` 的条数：按文件名补上即可，属于可修复的历史形态。
  final int idMissing;

  /// 密文里的 `entryId` 与文件名不符的条数：**文件可能被换过**。
  ///
  /// 这些条目仍按文件名交出（内容是真的，丢掉才是损失），但必须让用户知道
  /// 有这回事——旧实现会拿内容 ID 去确认删除，删掉另一条从没读过的文件。
  final int idMismatch;

  /// 原生暂存里还剩下的条目数（含本批与坏项之外的）。
  final int pending;

  final String? errorMessage;

  bool get ok => errorMessage == null;
}

/// 一次逐条确认的结果。
///
/// ## 为什么不能只回一个数字
///
/// 「删掉了 2 条」这一句话里藏着四种完全不同的情况：真的删了、本来就不在、
/// ID 非法被拒、文件删不掉。只回数量时调用方没法区分，只能把差额一律当成
/// 「还在暂存里」——那会把"本来就不存在"也报成待处理，也会把"删失败"
/// 当成已清干净（原生回一个比请求数大的值时尤其危险）。
class NotificationAckResult {
  const NotificationAckResult({
    this.deleted = const <String>[],
    this.missing = const <String>[],
    this.invalid = const <String>[],
    this.failed = const <String>[],
    this.unverifiedCount,
    this.error,
  });

  /// 真正删掉的条目。
  final List<String> deleted;

  /// 请求里已经不在暂存里的条目（重复确认 / 上一轮已删）。这算处理完成。
  final List<String> missing;

  /// 非法 ID（路径片段、空串等），原生拒绝执行。
  final List<String> invalid;

  /// 文件存在但删除失败（被占用、权限）。
  final List<String> failed;

  /// 老原生只回了一个数量时的兜底值。
  ///
  /// 这个数字**不能**用来判断具体是哪几条，只能用来算"还差几条"；
  /// 一旦超出合法范围就整体视为不可信。
  final int? unverifiedCount;

  /// 整体失败（通道异常）。非空时上面几项不含信息。
  final String? error;

  bool get ok => error == null;

  /// 与请求名单对账。
  ///
  /// 返回值里 [AckReconciliation.unconfirmed] 是**只能留待下一轮**的条数：
  /// 既没删除成功、也没确认"本来就不在"。只有它为 0 才能说暂存清干净了。
  AckReconciliation reconcile(List<String> requested) {
    final Set<String> asked = requested.toSet();
    if (error != null) {
      return AckReconciliation(unconfirmed: asked.length, consistent: false);
    }
    if (unverifiedCount != null) {
      final int count = unverifiedCount!;
      // 数量必须落在 [0, 请求数] 内，否则这条回执本身不可信。
      if (count < 0 || count > asked.length) {
        return AckReconciliation(unconfirmed: asked.length, consistent: false);
      }
      return AckReconciliation(
        unconfirmed: asked.length - count,
        consistent: true,
        confirmed: <String>{},
      );
    }
    final Set<String> confirmed = <String>{};
    bool consistent = true;
    for (final String id in <String>[...deleted, ...missing]) {
      if (!asked.contains(id)) {
        // 回了一个我们没请求的 ID：说明回执与请求对不上，整体不可信。
        consistent = false;
        continue;
      }
      confirmed.add(id);
    }
    // 同一个 ID 既算删除又算缺失，同样是对不上的信号。
    if (deleted.toSet().intersection(missing.toSet()).isNotEmpty) {
      consistent = false;
    }
    return AckReconciliation(
      confirmed: confirmed,
      unconfirmed: asked.length - confirmed.length,
      consistent: consistent,
    );
  }
}

/// 请求名单与逐项结果的对账。
class AckReconciliation {
  const AckReconciliation({
    required this.unconfirmed,
    required this.consistent,
    this.confirmed = const <String>{},
  });

  /// 既没删除成功、也没确认本来就不在的条数。
  final int unconfirmed;

  /// 回执本身是否自洽（没有多余 ID、没有自相矛盾）。
  final bool consistent;

  /// 确认已处理完的条目。
  final Set<String> confirmed;
}

/// 「同步当前通知」的结果。
///
/// 失败时 [errorMessage] 非空、[items] 为空——不能一边报错一边悄悄返回
/// 一批数据，那样界面无法判断到底同步成功没有。
class NotificationSyncResult {
  const NotificationSyncResult({
    this.items = const <CapturedNotification>[],
    this.corrupt = 0,
    this.errorMessage,
  });

  final List<CapturedNotification> items;
  final int corrupt;
  final String? errorMessage;

  bool get ok => errorMessage == null;
}

/// 原生侧报错。只带错误码与确定性文案，不带任何通知内容。
class NotificationBridgeException implements Exception {
  const NotificationBridgeException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'NotificationBridgeException($code): $message';
}

/// 网关接口。
abstract class NotificationListenerGateway {
  /// 授权 / 连接 / 丢弃计数。
  Future<NotificationAuthorization> status();

  /// 打开系统的「通知使用权」设置页。
  Future<bool> openSystemSettings();

  /// 当前允许收集的包名。
  Future<List<String>> enabledSources();

  /// 覆盖白名单，返回写入后的值。
  Future<List<String>> setEnabledSources(List<String> packages);

  /// 查一批包名在系统里是否安装、叫什么名字。
  Future<List<SourceAppInfo>> appLabels(List<String> packages);

  /// 读出原生暂存队列里的全部通知（**不删除**）。
  Future<NotificationDrainResult> drain();

  /// 确认这些暂存项已经处理完，可以删除。
  ///
  /// 传的是 [CapturedNotification.entryId]。只删列出的这些——处理旧批次时
  /// 新到达的通知不在名单里，不会被误删。
  ///
  /// 返回**逐项结果**：只有 [NotificationAckResult.deleted] 与
  /// [NotificationAckResult.missing] 覆盖到的条目才算处理完。
  Future<NotificationAckResult> ack(List<String> entryIds);

  /// 用户主动点「同步当前通知」：把通知栏里现存的收一遍。
  Future<NotificationSyncResult> syncActive();
}

/// 走 MethodChannel 的真实实现。
class PlatformNotificationListenerGateway
    implements NotificationListenerGateway {
  PlatformNotificationListenerGateway({MethodChannel? channel})
      : _channel = channel ?? kNotificationListenerChannel;

  final MethodChannel _channel;

  @override
  Future<NotificationAuthorization> status() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('getStatus');
      return NotificationAuthorization.fromMap(raw);
    } on MissingPluginException {
      // 非 Android 环境（桌面 / 测试 VM）：如实回报"不支持"。
      return const NotificationAuthorization.unsupported();
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    try {
      final bool? opened =
          await _channel.invokeMethod<bool>('openSettings');
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<List<String>> enabledSources() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('getSources');
      if (raw is Map && raw['enabled'] is List) {
        return _stringsOf(raw['enabled']);
      }
      return const <String>[];
    } on MissingPluginException {
      return const <String>[];
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<List<String>> setEnabledSources(List<String> packages) async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'setSources',
        <String, Object?>{'packages': packages},
      );
      if (raw is Map && raw['enabled'] is List) {
        return _stringsOf(raw['enabled']);
      }
      return packages;
    } on MissingPluginException {
      // 非 Android 环境：把调用方给的清单原样回显，好让界面行为一致。
      return packages;
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<List<SourceAppInfo>> appLabels(List<String> packages) async {
    if (packages.isEmpty) {
      return const <SourceAppInfo>[];
    }
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'appLabels',
        <String, Object?>{'packages': packages},
      );
      if (raw is! Map) {
        return packages
            .map((String pkg) =>
                SourceAppInfo(packageName: pkg, installed: false))
            .toList(growable: false);
      }
      final Map<Object?, Object?> labels =
          raw['labels'] is Map ? raw['labels'] as Map<Object?, Object?> : const <Object?, Object?>{};
      final Map<Object?, Object?> installed = raw['installed'] is Map
          ? raw['installed'] as Map<Object?, Object?>
          : const <Object?, Object?>{};
      return packages.map((String pkg) {
        return SourceAppInfo(
          packageName: pkg,
          label: _textOrNull(labels[pkg]),
          installed: installed[pkg] == true,
        );
      }).toList(growable: false);
    } on MissingPluginException {
      return packages
          .map((String pkg) => SourceAppInfo(packageName: pkg, installed: false))
          .toList(growable: false);
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<NotificationDrainResult> drain() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('drain');
      if (raw is Map) {
        final String? failure = _textOrNull(raw['error']);
        final _CapturedBatch batch = _capturedOf(raw['items']);
        // **失败也要把已经发生的事实读出来**（V2.18.7）。
        //
        // 原生在提前返回时仍然会带上：隔离了几条、迁移是否停住、挡住了几条。
        // 旧实现在 `error != null` 时只回一个 errorMessage，其余全部按 0 处理，
        // 于是「迁移已暂停 + 挡住 4 条」在界面上变成「读取失败」——事实被抹掉。
        // 上层 [NotificationIngestReport] 的注释明确要求这些字段照常读，
        // 这里补齐这一层。
        return NotificationDrainResult(
          items: batch.items,
          corrupt: _intOf(raw['corrupt']),
          quarantineFailed: _intOf(raw['quarantineFailed']),
          readFailed: _intOf(raw['readFailed']),
          unknownFailed: _intOf(raw['unknownFailed']),
          invalid: batch.invalid,
          invalidEntryIds: batch.invalidEntryIds,
          legacyPending: _intOf(raw['legacyPending']),
          legacyError: _textOrNull(raw['legacyError']),
          legacyHalted: raw['legacyHalted'] == true,
          legacyHeldBack: _intOf(raw['legacyHeldBack']),
          quarantinePruneDeferred: raw['quarantinePruneDeferred'] == true,
          quarantinePruneFailed: raw['quarantinePruneFailed'] == true,
          idMissing: _intOf(raw['idMissing']),
          idMismatch: _intOf(raw['idMismatch']),
          pending: _intOf(raw['pending']),
          errorMessage: failure == null ? null : '读取通知队列失败（$failure）',
        );
      }
      // 老原生实现直接返回数组：当成「没有坏项」处理，不要让整批失败。
      return NotificationDrainResult(items: _capturedOf(raw).items);
    } on MissingPluginException {
      return const NotificationDrainResult();
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<NotificationAckResult> ack(List<String> entryIds) async {
    if (entryIds.isEmpty) {
      return const NotificationAckResult();
    }
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'ack',
        <String, Object?>{'entryIds': entryIds},
      );
      if (raw is Map) {
        final String? failure = _textOrNull(raw['error']);
        if (failure != null) {
          return NotificationAckResult(error: failure);
        }
        return NotificationAckResult(
          deleted: _stringsOf(raw['deleted']),
          missing: _stringsOf(raw['missing']),
          invalid: _stringsOf(raw['invalid']),
          failed: _stringsOf(raw['failed']),
        );
      }
      // 只有数量、没有明细（老原生）：如实标成"未核实"，不假装知道是哪几条。
      if (raw is int || raw is num) {
        return NotificationAckResult(unverifiedCount: _intOf(raw));
      }
      return const NotificationAckResult(error: 'ack_unexpected');
    } on MissingPluginException {
      return const NotificationAckResult(error: 'ack_unsupported');
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<NotificationSyncResult> syncActive() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('syncActive');
      if (raw is Map) {
        final String? failure = _textOrNull(raw['error']);
        if (failure != null) {
          return NotificationSyncResult(errorMessage: '同步当前通知失败（$failure）');
        }
        final _CapturedBatch batch = _capturedOf(raw['items']);
        return NotificationSyncResult(
          items: batch.items,
          corrupt: _intOf(raw['corrupt']),
        );
      }
      return NotificationSyncResult(items: _capturedOf(raw).items);
    } on MissingPluginException {
      return const NotificationSyncResult(
        errorMessage: '当前环境不支持通知监听。',
      );
    } on PlatformException catch (error) {
      return NotificationSyncResult(
        errorMessage: error.message ?? '同步当前通知失败。',
      );
    }
  }
}

/// 一批从通道里解出来的通知，附带被拒收的条目。
class _CapturedBatch {
  const _CapturedBatch({
    required this.items,
    required this.invalid,
    required this.invalidEntryIds,
  });

  final List<CapturedNotification> items;
  final int invalid;
  final List<String> invalidEntryIds;
}

_CapturedBatch _capturedOf(Object? raw) {
  if (raw is! List) {
    return const _CapturedBatch(
      items: <CapturedNotification>[],
      invalid: 0,
      invalidEntryIds: <String>[],
    );
  }
  final List<CapturedNotification> out = <CapturedNotification>[];
  final List<String> invalidIds = <String>[];
  for (final Object? item in raw) {
    final CapturedNotification? parsed = CapturedNotification.fromMap(item);
    if (parsed != null) {
      out.add(parsed);
      continue;
    }
    // 解不出来的条目**不能默默消失**：它在暂存里占着一个文件，
    // 不确认就永远读不完、永远占容量。把 entryId 留下来，交给上面
    // 报成「无法解析」并确认删除。
    if (item is Map) {
      final String? id = _textOrNull(item['entryId']);
      if (id != null) {
        invalidIds.add(id);
      }
    }
  }
  return _CapturedBatch(
    items: out,
    invalid: invalidIds.length,
    invalidEntryIds: invalidIds,
  );
}

List<String> _stringsOf(Object? raw) {
  if (raw is! List) {
    return const <String>[];
  }
  final List<String> out = <String>[];
  for (final Object? item in raw) {
    final String? text = _textOrNull(item);
    if (text != null) {
      out.add(text);
    }
  }
  return out;
}

DateTime? _epoch(Object? raw) {
  if (raw is int) {
    return raw <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(raw);
  }
  if (raw is num) {
    final int value = raw.toInt();
    return value <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(value);
  }
  return null;
}

int _intOf(Object? raw) {
  if (raw is int) {
    return raw;
  }
  if (raw is num) {
    return raw.toInt();
  }
  return 0;
}

String? _textOrNull(Object? raw) {
  if (raw == null) {
    return null;
  }
  final String text = raw.toString().trim();
  return text.isEmpty ? null : text;
}
