import 'package:flutter/foundation.dart';

import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/task_item.dart';

/// 清单的**兼容适配器**（V2.7 起不再持有数据）。
///
/// ## 它现在是什么
///
/// 只是个投影：每次读 [items] 都去中央 [ArrangementStore] 过滤
/// 「类型 = 任务且有效」的记录，再投影成 [TaskItem]。
/// **这里没有 `List<TaskItem>`，也没有第二套通知**——
/// [addListener] 直接转发给中央 Store，订阅者收到的仍是同一次通知。
///
/// ## 为什么保留这一层
///
/// 20 个页面 + 335 条测试都在调 `DemoTaskStore.instance.xxx`。
/// B1 的目标是换底座而不是重写界面，所以先把旧 API 保留成薄壳，
/// 等 B4 重做清单页时页面直接读 `ArrangementStore`，这一层再退役。
///
/// ## 投影范围（B1 的兼容限制）
///
/// [items] 只投影 `arrangementType == task` 的安排。考试与个人安排在
/// 日历里有、在清单里没有——这与 V2.6 一致。B4 起清单直接读中央 Store，
/// 三类都会出现。
class DemoTaskStore implements Listenable {
  DemoTaskStore._();

  static final DemoTaskStore instance = DemoTaskStore._();

  ArrangementStore get _store => ArrangementStore.instance;

  /// 投影口径与 [ArrangementStore.confirmedArrangements] 完全一致：
  /// `isActive && !isAiSuggested`。
  ///
  /// B6 之前这里少了一半条件。当时种子里没有「类型 = 任务」的 AI 建议，
  /// 少写一句看不出来；现在「学习计划」按内容迁成任务，其中两条仍是
  /// 待确认的建议（`task-010` / `task-012`），漏掉这个条件的话它们会
  /// 悄悄混进清单、混进个人页的统计数字——而它们连一次「确认加入」都还没被点过。
  List<Arrangement> get _taskArrangements {
    return _store.all
        .where((Arrangement a) =>
            a.isActive &&
            !a.isAiSuggested &&
            a.arrangementType == ArrangementType.task)
        .toList(growable: false);
  }

  /// 当前全部清单安排（只读投影）。
  List<TaskItem> get items {
    return _taskArrangements
        .map((Arrangement a) => a.toTask())
        .whereType<TaskItem>()
        .toList(growable: false);
  }

  int get total => items.length;

  int get pendingTotal => items.where((TaskItem t) => !t.isCompleted).length;

  /// 新增一条安排。
  ///
  /// [messageId] 非空表示来自某条消息：此时复用消息记录的 id，
  /// 保证「消息和安排同一个主键」。返回值是**最终落库**的那条，
  /// 调用方应该用它（传入的 id 可能被替换成消息 id）。
  ///
  /// 返回 `null` 表示被门禁拒绝（消息已在回收站、安排已删除、
  /// 或已经「转化为已处理」）。此时**没有任何数据被写入**，
  /// 调用方必须提示失败，不能自己再补一条。
  ///
  /// **写入失败会抛 [LocalWriteException]**，而不是返回 null——
  /// 「规则不允许」和「磁盘写不进去」必须分开。
  Future<TaskItem?> add(TaskItem task, {String? messageId}) {
    return _store.addTask(task, messageId: messageId);
  }

  /// 勾选 / 取消勾选。**落库之后才返回**。
  Future<bool> toggle(String id) => _store.toggle(id);

  /// 按 id 就地更新一条安排，找不到返回 false。
  Future<bool> update(TaskItem task) => _store.updateTask(task);

  /// 按 id 删除，返回它在清单里的下标（撤销时用），找不到返回 -1。
  ///
  /// 有消息来源的安排会被标记成「安排已删除」而不是物理删除——
  /// 原消息要留在已处理列表里并显示「关联安排已删除」。
  Future<int> removeById(String id) async {
    final int index = items.indexWhere((TaskItem t) => t.id == id);
    if (index < 0) {
      return -1;
    }
    final bool removed = await _store.removeArrangement(id);
    return removed ? index : -1;
  }

  /// 撤销删除：按原下标插回。
  Future<void> restore(int index, TaskItem task) {
    return _store.restoreArrangement(task, index);
  }

  /// 把一条安排的时间挪到当天第 [newStartMinutes] 分钟。
  ///
  /// **已完成的安排也允许挪，且不会因此变回未完成**（V2.7 用户定）：
  /// 「改时间」与「完成没完成」是两条独立的轴。
  Future<bool> reschedule(String id, int newStartMinutes) {
    return _store.move(id, newStartMinutes);
  }

  TaskItem? byId(String id) {
    final Arrangement? a = _store.byId(id);
    if (a == null || !a.isActive || a.arrangementType != ArrangementType.task) {
      return null;
    }
    return a.toTask();
  }

  /// 按消息 id 查它转化出来的安排（没有则 null）。
  TaskItem? byMessageId(String messageId) {
    final Arrangement? a = _store.activeOfMessage(messageId);
    if (a == null || a.arrangementType != ArrangementType.task) {
      return null;
    }
    return a.toTask();
  }

  Future<void> resetToSeed() => _store.resetToSeed();

  @visibleForTesting
  void resetForTest() => _store.resetForTest();

  // 通知全部转发给中央 Store：只有一条通知链路。
  @override
  void addListener(VoidCallback listener) => _store.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _store.removeListener(listener);
}
