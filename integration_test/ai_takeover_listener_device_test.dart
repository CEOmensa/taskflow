import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('真机系统通知进入暂存并触发接管', (tester) async {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/takeover_listener_result.txt');
    Future<void> record(String value) =>
        file.writeAsString('$value\n', mode: FileMode.append, flush: true);
    try {
      final startup = await AppBootstrap.start();
      expect(startup, isA<AppReady>());
      final gateway = PlatformNotificationListenerGateway();
      await gateway.setEnabledSources(<String>['com.android.shell']);
      var status = await gateway.status();
      for (var i = 0; i < 100 && !status.connected; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        status = await gateway.status();
      }
      await record(
        'status granted=${status.granted} connected=${status.connected}',
      );
      expect(status.granted, isTrue);
      // Some devices report a stale connection flag; delivery is the decisive check.
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);
      await record('READY');
      var found = false;
      for (var i = 0; i < 400; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        found = ArrangementStore.instance.messages.any(
          (a) => a.originalText.contains('真机验收请明天提交实验报告') && a.isActive,
        );
        if (found) break;
      }
      expect(found, isTrue, reason: '系统通知没有在应用运行中自动转为清单');
      await record('LISTENER_PASS');
    } catch (error, stack) {
      await record('FAIL $error $stack');
      rethrow;
    }
  });
}
