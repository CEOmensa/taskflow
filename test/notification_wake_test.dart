import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/notifications/notification_gateway.dart';
import 'package:taskflow/data/notifications/notification_ingest.dart';
import 'package:taskflow/data/notifications/notification_wake_coordinator.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/ai_local/data/local_model_controller.dart';
import 'package:taskflow/features/ai_local/data/local_model_runtime.dart';
import 'package:taskflow/features/ai_local/data/local_model_store.dart';
import 'package:taskflow/features/ai_local/data/platform_local_engine.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/fake_notification_gateway.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('原生暂存完成事件触发收取并接管，无需页面操作', () async {
    final engine = FakeLocalInferenceEngine(
      generateTokens: ['{"decision":"task","evidence":"提交实验报告"}'],
    );
    await engine.load(File('fake'));
    final controller = LocalModelController(
      engine: engine,
      store: LocalModelStore(
        directoryProvider: () async => Directory.systemTemp,
      ),
    );
    LocalModelRuntime.useForTest(controller);
    final now = DateTime(2026, 12, 7, 9);
    AppClock.use(() => now);
    final store = ArrangementStore.instance;
    final ai = AiTakeoverStore.instance;
    ai.resetForTest();
    store.resetForTest();
    final receipts = InMemoryNotificationReceiptRepository();
    await store.loadFromRepository(
      FailingArrangementRepository(receiptTarget: receipts),
      seedIfEmpty: const <Arrangement>[],
    );
    final gateway = FakeNotificationListenerGateway();
    final ingest = NotificationIngest(
      gateway: gateway,
      receipts: receipts,
      store: store,
    );
    await ai.enable(mode: AiTakeoverMode.automatic);
    ai.startMonitoring();
    NotificationWakeCoordinator(ingest).attach();
    gateway.queue = [
      capturedNotification(
        key: 'wake-1',
        postedAt: now,
        title: '班级群',
        text: '请于12月10日前提交实验报告',
      ),
    ];
    try {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final data = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('spoolAvailable'),
      );
      await messenger.handlePlatformMessage(
        kNotificationListenerChannel.name,
        data,
        (ByteData? _) {},
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(gateway.drainCalls, 1);
      expect(store.messages, hasLength(1));
      expect(store.messages.single.isActive, isTrue);
    } finally {
      kNotificationListenerChannel.setMethodCallHandler(null);
      ai.resetForTest();
      store.resetForTest();
      store.detachRepositoryForTest();
      AppClock.reset();
      LocalModelRuntime.resetForTest();
      controller.dispose();
    }
  });
}
