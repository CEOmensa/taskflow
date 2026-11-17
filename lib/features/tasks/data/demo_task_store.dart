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
