import 'package:flutter/foundation.dart';

import '../../../core/utils/app_clock.dart';
import '../../../shared/models/task_item.dart';
import '../mock/tasks_mock_data.dart';

/// 项目一的**共享演示任务数据源**。
///
/// 为什么需要它：任务页原来自己 `TasksMockData.items()` 拿一份列表，
/// 首页又另外生成一份。用户在任务页添加/勾选/删除之后，首页的「今日待办」
/// 和概览统计完全不动——同一个应用里出现两套互相矛盾的数据，
/// 这比"数据不落库"更容易让人困惑。
///
/// 现在的约定：
/// - **全应用只有这一份演示任务列表**，任务页与详情页都可以写入；
/// - 首页、任务页、详情页都订阅这个 [ChangeNotifier]，任一处改动立刻同步；
/// - 数据只在内存里，退出应用即丢失；
/// - **跨过午夜不清空**：上一版会在日期变化时重新播种整份列表，
///   用户晚上加的任务、勾选和删除状态会在应用仍开着时无故消失，
///   而且界面没有任何说明。现在种子数据整个进程只播种一次，
///   跨天只影响**派生的展示状态**（今日/已逾期分组按新的一天重新计算），
///   用户自己的操作一律保留。
///
/// 这样做的代价是：应用连续开着一整夜后，昨天的种子任务会显示成「已逾期」。
/// 这是真实待办应用应有的表现——事情确实过期了——比"悄悄抹掉"更诚实。
/// 任务页顶部对此有明确文案说明。
///
/// 项目二/三接入真实数据库时，把这个类替换为 repository 实现即可，
/// 页面只依赖 [items] / [add] / [toggle] / [removeById] / [restore]。
class DemoTaskStore extends ChangeNotifier {
  DemoTaskStore._();

  static final DemoTaskStore instance = DemoTaskStore._();

  List<TaskItem>? _items;

  /// 当前全部演示任务（只读）。首次访问时按当时的日期播种一次。
  List<TaskItem> get items {
    _ensureSeeded();
    return List<TaskItem>.unmodifiable(_items!);
  }

  int get total => items.length;

  int get pendingTotal => items.where((TaskItem t) => !t.isCompleted).length;

  /// 只播种一次。跨天不重播——见类文档。
  void _ensureSeeded() {
    _items ??= TasksMockData.items(AppClock.now());
  }

  /// 新增任务（插到最前，用户刚加的东西应该第一眼看到）。
  void add(TaskItem task) {
    _ensureSeeded();
    _items!.insert(0, task);
    notifyListeners();
  }

  /// 切换完成状态。找不到时什么也不做（不抛异常，避免时序问题炸界面）。
  void toggle(String id) {
    _ensureSeeded();
    final int index = _items!.indexWhere((TaskItem t) => t.id == id);
    if (index < 0) {
      return;
    }
    _items![index] =
        _items![index].copyWith(isCompleted: !_items![index].isCompleted);
    notifyListeners();
  }

  /// 按 id 就地更新一条任务（详情页「编辑」用）。
  ///
  /// 传进来的是**整条新任务**而不是零散字段：编辑页本来就是一个完整表单，
  /// 拿零散字段再拼一次容易漏掉某个没改的字段。找不到时返回 false。
  bool update(TaskItem task) {
    _ensureSeeded();
    final int index = _items!.indexWhere((TaskItem t) => t.id == task.id);
    if (index < 0) {
      return false;
    }
    _items![index] = task;
    notifyListeners();
    return true;
  }

  /// 按 id 删除，返回它原来的下标（撤销时按原位插回），找不到返回 -1。
  int removeById(String id) {
    _ensureSeeded();
    final int index = _items!.indexWhere((TaskItem t) => t.id == id);
    if (index < 0) {
      return -1;
    }
    _items!.removeAt(index);
    notifyListeners();
    return index;
  }

  /// 撤销删除：按原下标插回。
  void restore(int index, TaskItem task) {
    _ensureSeeded();
    _items!.insert(index.clamp(0, _items!.length), task);
    notifyListeners();
  }

  /// 把一条任务的**时间**挪到当天第 [newStartMinutes] 分钟，返回是否成功。
  ///
  /// 为什么要有这个方法：日历里长按拖动时间块，改的是「这条任务什么时候」，
  /// 如果只在日历页面里存一份覆盖值，任务页、概览、详情看到的还是旧时间——
  /// 用户会以为「日历上改的没生效」。
  ///
  /// 两条口径：
  /// - 任务有明确的**计划开始时刻**（`startAt`）：块就是 `startAt..startAt+耗时`，
  ///   改 `startAt`，截止时间不动。「提前开始」不等于「提前截止」。
  /// - 任务只有**截止时刻**：日历上的块是「截止 − 预计耗时」反推的，
  ///   所以改的是截止时刻（新的截止 = 新的开始 + 耗时），否则块的位置和
  ///   截止时间会互相矛盾。
  /// - 没有耗时（单点事件）：截止时刻就是块的位置，直接改它，不凭空加时长。
  ///
  /// 只到日（`dueHasTime == false`）的任务返回 false：它在日历上是一条
  /// 「全天」条，没有可拖的时间轴位置。
  bool reschedule(String id, int newStartMinutes) {
    _ensureSeeded();
    final int index = _items!.indexWhere((TaskItem t) => t.id == id);
    if (index < 0) {
      return false;
    }
    final TaskItem task = _items![index];
    if (task.isCompleted) {
      return false;
    }
    final DateTime? anchor = task.startAt ?? task.dueAt;
    if (anchor == null) {
      return false;
    }
    if (task.startAt == null && !task.dueHasTime) {
      return false;
    }

    // 23:59 是最后可用的时刻：24:00 在 `ClockLabel` 里会回绕成 00:00，
    // 日历会把块画到凌晨去（时间轴从 06:00 起，等于跑到屏幕外）。
    final int start = newStartMinutes.clamp(0, 1439);
    DateTime at(int minutes) => DateTime(
          anchor.year,
          anchor.month,
          anchor.day,
          minutes ~/ 60,
          minutes % 60,
        );

    final int? duration = task.durationMinutes;
    if (task.startAt != null) {
      _items![index] = task.copyWith(startAt: at(start));
    } else if (duration == null || duration <= 0) {
      _items![index] = task.copyWith(dueAt: at(start));
    } else {
      _items![index] =
          task.copyWith(dueAt: at((start + duration).clamp(0, 1439)));
    }
    notifyListeners();
    return true;
  }

  /// 按 id 查当前快照，找不到返回 null。
  ///
  /// 详情页拿到的路由参数是**打开那一刻**的对象副本，
  /// 用户在别处改动后它就不新鲜了，必须回源头取最新值。
  TaskItem? byId(String id) {
    for (final TaskItem task in items) {
      if (task.id == id) {
        return task;
      }
    }
    return null;
  }

  /// 丢弃当前状态，下次读取重新按演示数据播种。
  ///
  /// 两个调用方：
  /// - 「我的 → 数据管理 → 清理演示数据」（[resetToSeed]，会通知界面刷新）；
  /// - 单元测试（[resetForTest]，不需要通知）。
  void _discard() {
    _items = null;
  }

  /// 把演示数据恢复成初始状态，并通知所有监听者。
  ///
  /// 这是「清理演示数据」这个**真实可用**的功能，不是占位：
  /// 用户乱加了一堆任务想回到干净状态时，真的能回去。
  void resetToSeed() {
    _discard();
    notifyListeners();
  }

  /// 仅供测试：丢弃当前状态，下次读取重新按演示数据播种。
  @visibleForTesting
  void resetForTest() {
    _discard();
  }
}
