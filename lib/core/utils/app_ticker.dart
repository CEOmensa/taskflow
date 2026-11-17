import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_clock.dart';

/// 应用级「现在」时钟。
///
/// 为什么要有它：之前每个页面各自持有 `Timer.periodic`，
/// 五个常驻页面就是五个计时器，而且**切到后台也不停**——
/// 用户在通知栏下拉、接电话、切到别的应用时，这些计时器仍在被调度。
/// Android 会限制后台调度，但"被系统限制"和"我们主动停掉"是两件事：
/// 前者表现为计时器不响、回前台时间卡住，后者才是可预期的行为。
///
/// 现在的约定：
/// - **全应用只有一个计时器**，由本类持有，页面只订阅它的通知；
/// - 只有**分钟数变化**才通知（演示数据的时间粒度是分钟，
///   秒级重建只会白烧帧）；
/// - 进入 `inactive` / `hidden` / `paused` / `detached` 时**取消计时器**；
/// - 回到 `resumed` 时**立即刷新一次**（此时可能已经过去几小时），
///   然后重新开始轮询；
/// - 没有订阅者时也会停掉计时器，不在空页面上空转。
///
/// 注意：本类只负责"现在几点"，不负责页面重建——
/// 订阅它的 [TodayAwareMixin] 收到通知后再各自 `setState`。
class AppTicker extends ChangeNotifier with WidgetsBindingObserver {
  AppTicker._();

  static final AppTicker instance = AppTicker._();

  /// 前台轮询间隔。取 20s：最多滞后 20s 就能跨过分钟边界，
  /// 又不至于频繁唤醒。
  static const Duration tickInterval = Duration(seconds: 20);

  DateTime _now = AppClock.now();

  /// 当前时间。页面通过 [TodayAwareMixin.now] 间接读取。
  DateTime get now => _now;

  Timer? _timer;
  int _subscribers = 0;
  bool _observing = false;
  bool _foreground = true;

  /// 是否正在前台轮询（测试用）。
  @visibleForTesting
  bool get isTicking => _timer != null;

  /// 当前订阅者数量（测试用）。
  @visibleForTesting
  int get subscriberCount => _subscribers;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _subscribers++;
    _observeLifecycle();
    // 新订阅者挂载时先把时间对齐到此刻，避免首帧显示的是旧值。
    _now = AppClock.now();
    _start();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_subscribers > 0) {
      _subscribers--;
    }
    if (_subscribers == 0) {
      _stop();
    }
  }

  void _observeLifecycle() {
    if (_observing) {
      return;
    }
    _observing = true;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      // 回前台可能已经过去几小时，这里必须无条件刷新，不能等分钟边界。
      _refresh(force: true);
      _start();
      return;
    }
    // inactive（来电、下拉通知栏）、hidden、paused、detached：一律停表。
    _foreground = false;
    _stop();
  }

  /// 主动刷新一次（回到前台、「点今天」、切换底部导航时调用）。
  void refresh({bool force = true}) => _refresh(force: force);

  void _refresh({bool force = false}) {
    final DateTime current = AppClock.now();
    if (!force && _isSameMinute(current, _now)) {
      return;
    }
    _now = current;
    notifyListeners();
  }

  void _start() {
    if (!_foreground || _subscribers == 0 || _timer != null) {
      return;
    }
    _timer = Timer.periodic(tickInterval, (_) => _refresh());
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// 仅供测试：停表、恢复前台假设、把计数和时间对齐到干净状态。
  ///
  /// 计数归零是安全的（`removeListener` 有下界保护）；上个用例遗留的监听者
  /// 仍挂在 [ChangeNotifier] 的监听列表里，但对应的 State 已卸载，
  /// 通知到它们时会被 `mounted` 判断挡住，不会引发 setState 异常。
  @visibleForTesting
  void resetForTest() {
    _stop();
    _foreground = true;
    _subscribers = 0;
    _now = AppClock.now();
  }

  static bool _isSameMinute(DateTime a, DateTime b) =>
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.hour == b.hour &&
      a.minute == b.minute;
}
