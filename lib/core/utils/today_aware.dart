import 'package:flutter/material.dart';

import 'app_clock.dart';
import 'app_ticker.dart';

/// 混入「现在」时间的自动刷新能力。
///
/// 页面里长期缓存 `DateTime.now()` 会导致两类问题：
/// 1. **跨天**：日历的「今天」标记、已逾期分组、考试倒计时全部错位；
/// 2. **跨分钟**：首页时间轴的「进行中 / 已结束」、任务「已逾期」判断停在旧值
///    —— 用户把应用开着不动，界面就会一直显示半小时前的状态。
///
/// 刷新由应用级时钟 [AppTicker] 统一驱动，本 mixin 只做两件事：
/// 订阅 / 退订，以及收到通知后 `setState` 换成本地缓存。
///
/// 这样带来的行为（与上一版的关键差别）：
/// - 五个常驻页面共享**一个**计时器，而不是各开一个；
/// - 应用切到后台时计时器被取消，回前台立即刷新一次——
///   不再出现"后台偷偷跑了一晚上"的情况。
mixin TodayAwareMixin<T extends StatefulWidget> on State<T> {
  /// 前台轮询间隔。转发 [AppTicker.tickInterval]，保留旧引用点不失效。
  static const Duration tickInterval = AppTicker.tickInterval;

  /// 本页缓存的当前时间。**不要**在页面里再单独缓存 `DateTime.now()`。
  DateTime _now = AppClock.now();

  DateTime get now => _now;

  @override
  void initState() {
    super.initState();
    AppTicker.instance.addListener(_onTick);
  }

  @override
  void dispose() {
    AppTicker.instance.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (!mounted) {
      return;
    }
    setState(() => _now = AppTicker.instance.now);
  }

  /// 立即刷新一次（点「今天」、或测试里主动调用）。
  ///
  /// 同时通知全局时钟，让其他页面也一起对齐——
  /// 用户点「今天」的语义是"把时间拉回现在"，没必要只生效于一页。
  void refreshNow() {
    if (!mounted) {
      return;
    }
    AppTicker.instance.refresh();
    setState(() => _now = AppClock.now());
  }
}
