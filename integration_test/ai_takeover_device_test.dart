import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taskflow/app/app_bootstrap.dart';
import 'package:taskflow/data/notifications/captured_notification.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('真机：设置恢复、通知录入、自动识别与错误内容拦截', (tester) async {
    final dir = await getApplicationSupportDirectory();
    final resultFile = File('${dir.path}/takeover_device_result.txt');
    Future<void> record(String text) =>
        resultFile.writeAsString('$text\n', mode: FileMode.append, flush: true);
    final hasPreviousPass =
        await resultFile.exists() &&
        (await resultFile.readAsString()).contains('PASS');
    await record('start');
    try {
      final startup = await AppBootstrap.start();
      await record('bootstrap');
      expect(startup, isA<AppReady>());
      final services = (startup as AppReady).services;
      final ai = AiTakeoverStore.instance;
      final store = ArrangementStore.instance;
      if (hasPreviousPass) {
        expect(ai.enabled, isTrue);
        expect(ai.mode, AiTakeoverMode.automatic);
        expect(
          store.messages.any(
            (a) => a.notificationKey.startsWith('device-task-') && a.isActive,
          ),
          isTrue,
        );
        await record('process_restart_PASS');
      }
      final now = DateTime.now();
      final stamp = now.millisecondsSinceEpoch.toString();
      // Use distinct notification identities, not the user's existing content.
      final taskKey = 'device-task-$stamp';
      final noiseKey = 'device-noise-$stamp';
      await ai.enable(mode: AiTakeoverMode.automatic);
      await record('enabled');
      final report = await services.notificationIngest.ingestItems(
        <CapturedNotification>[
          CapturedNotification(
            packageName: 'cn.edu.cumt.takeover.probe',
            key: taskKey,
            postedAt: now,
            title: '真机测试群',
            text: '请明天提交实验报告',
          ),
          CapturedNotification(
            packageName: 'cn.edu.cumt.takeover.probe',
            key: noiseKey,
            postedAt: now,
            title: '真机测试群',
            text: '实验报告已经提交',
          ),
        ],
      );
      await record(
        'ingest ${report.added} held ${report.held} failed ${report.failed}',
      );
      expect(report.added, 1);
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (store.messages.any(
          (a) => a.notificationKey == taskKey && a.isActive,
        ))
          break;
      }
      final matches = store.messages
          .where((a) => a.notificationKey == taskKey)
          .toList();
      expect(matches, hasLength(1));
      expect(matches.single.isActive, isTrue);
      expect(matches.single.arrangementType, ArrangementType.task);
      expect(
        store.messages.where((a) => a.notificationKey == noiseKey),
        isEmpty,
      );
      final review = await services.notificationIngest.reviewRepository!.load();
      expect(review.where((e) => e.captured.key == noiseKey), hasLength(1));
      ai.resetForTest();
      await ai.attachSettings(services.settings);
      expect(ai.enabled, isTrue);
      expect(ai.mode, AiTakeoverMode.automatic);
      expect(
        store.messages.where((a) => a.notificationKey == taskKey),
        hasLength(1),
      );
      await record('PASS');
    } catch (error, stack) {
      await record('FAIL $error $stack');
      rethrow;
    }
    debugPrint(
      'TAKEOVER_DEVICE_PASS settings=restored ingest=1 auto=1 noise=held duplicate=0',
    );
  });
}
