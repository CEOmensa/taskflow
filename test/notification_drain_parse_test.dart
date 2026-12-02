import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';

/// 原生 `drain` 返回值的**解析**测试。
///
/// ## 为什么这一层要单独测
///
/// 原生在提前返回时（密钥不可用、drain 抛异常）仍然会带上这一轮已经发生的
/// 事实：隔离了几条、旧队列停在哪、挡住了几条副本、裁剪有没有为证据让步。
///
/// V2.18.6 及以前，`PlatformNotificationListenerGateway.drain` 在
/// `error != null` 时只回一个 `errorMessage`，其余字段全部按 0 处理。于是
/// 「迁移已暂停 + 挡住 4 条」在界面上变成一句「读取失败」——事实被抹掉了。
/// 上层的 [NotificationIngestReport] 明确写着"非空不代表其它各档都是 0"，
/// 这一层却没有做到。
///
/// 这些字段靠替身网关测不出来（替身直接构造 `NotificationDrainResult`，
/// 绕过了解析），所以在这里直接喂一份原生格式的 map。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = kNotificationListenerChannel;
  final TestDefaultBinaryMessengerBinding binding =
      TestDefaultBinaryMessengerBinding.instance;

  void mockDrain(Map<String, Object?> payload) {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async => call.method == 'drain' ? payload : null,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  test('原生报错时，这一轮发生的事实照样要读进来', () async {
    mockDrain(<String, Object?>{
      'error': 'keystore_unavailable',
      'items': <Object?>[],
      'corrupt': 2,
      'quarantineFailed': 1,
      'readFailed': 3,
      'unknownFailed': 1,
      'legacyPending': 4,
      'legacyError': 'legacy_progress_truncated',
      'legacyHalted': true,
      'legacyHeldBack': 3,
      'quarantinePruneDeferred': true,
      'pending': 5,
    });

    final NotificationDrainResult result =
        await PlatformNotificationListenerGateway().drain();

    expect(result.ok, isFalse);
    expect(result.errorMessage, contains('keystore_unavailable'));
    expect(result.corrupt, 2, reason: '已经隔离的条目不能因为报错就消失');
    expect(result.quarantineFailed, 1);
    expect(result.readFailed, 3);
    expect(result.unknownFailed, 1);
    expect(result.legacyPending, 4);
    expect(result.legacyError, 'legacy_progress_truncated');
    expect(result.legacyHalted, isTrue, reason: '固定 false 会把"已暂停"说成"下次会再试"');
    expect(result.legacyHeldBack, 3);
    expect(result.quarantinePruneDeferred, isTrue);
    expect(result.pending, 5);
  });

  test('正常返回时同样读全，缺字段按 0 / false 处理', () async {
    mockDrain(<String, Object?>{
      'items': <Object?>[],
      'legacyPending': 1,
      'legacyError': 'write_failed',
      'quarantinePruneDeferred': false,
    });

    final NotificationDrainResult result =
        await PlatformNotificationListenerGateway().drain();

    expect(result.ok, isTrue);
    expect(result.legacyPending, 1);
    expect(result.legacyError, 'write_failed');
    expect(result.legacyHalted, isFalse);
    expect(result.legacyHeldBack, 0);
    expect(result.quarantinePruneDeferred, isFalse);
    expect(result.corrupt, 0);
  });
}
