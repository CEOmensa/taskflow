import 'dart:async';

import 'package:flutter/services.dart';

import '../../features/ai_takeover/data/ai_takeover_store.dart';
import 'notification_gateway.dart';
import 'notification_ingest.dart';

/// Advisory wakeups never carry content; the encrypted spool remains authoritative.
class NotificationWakeCoordinator {
  NotificationWakeCoordinator(this.ingest);
  final NotificationIngest ingest;
  bool _running = false;
  bool _again = false;

  void attach() {
    kNotificationListenerChannel.setMethodCallHandler(_handle);
  }

  Future<void> _handle(MethodCall call) async {
    if (call.method != 'spoolAvailable') return;
    _again = true;
    if (_running) return;
    _running = true;
    try {
      while (_again) {
        _again = false;
        final report = await ingest.pull();
        if (report.ok && report.failed == 0) {
          AiTakeoverStore.instance.retryPending();
        }
      }
    } finally {
      _running = false;
    }
  }
}
