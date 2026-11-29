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
    this.pending = 0,
    this.errorMessage,
  });

  final List<CapturedNotification> items;

  /// 暂存里读不出（密钥不可用 / 密文损坏 / JSON 坏了）的条数。
  /// 这些项已被移到隔离目录，不再阻塞后续收取，内容无法恢复。
  final int corrupt;

  /// 原生暂存里还剩下的条目数（含本批与坏项之外的）。
  final int pending;

  final String? errorMessage;

  bool get ok => errorMessage == null;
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
  Future<int> ack(List<String> entryIds);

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
        return NotificationDrainResult(
          items: _capturedOf(raw['items']),
          corrupt: _intOf(raw['corrupt']),
          pending: _intOf(raw['pending']),
        );
      }
      // 老原生实现直接返回数组：当成「没有坏项」处理，不要让整批失败。
      return NotificationDrainResult(items: _capturedOf(raw));
    } on MissingPluginException {
      return const NotificationDrainResult();
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<int> ack(List<String> entryIds) async {
    if (entryIds.isEmpty) {
      return 0;
    }
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'ack',
        <String, Object?>{'entryIds': entryIds},
      );
      return _intOf(raw);
    } on MissingPluginException {
      return 0;
    } on PlatformException catch (error) {
      throw NotificationBridgeException(error.code, error.message ?? '');
    }
  }

  @override
  Future<NotificationSyncResult> syncActive() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('syncActive');
      if (raw is Map) {
        return NotificationSyncResult(
          items: _capturedOf(raw['items']),
          corrupt: _intOf(raw['corrupt']),
        );
      }
      return NotificationSyncResult(items: _capturedOf(raw));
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

List<CapturedNotification> _capturedOf(Object? raw) {
  if (raw is! List) {
    return const <CapturedNotification>[];
  }
  final List<CapturedNotification> out = <CapturedNotification>[];
  for (final Object? item in raw) {
    final CapturedNotification? parsed = CapturedNotification.fromMap(item);
    if (parsed != null) {
      out.add(parsed);
    }
  }
  return out;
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
