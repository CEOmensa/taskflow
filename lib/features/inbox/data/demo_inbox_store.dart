import 'package:flutter/foundation.dart';

import '../../../core/utils/app_clock.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../../shared/models/inbox_message.dart';
import '../mock/inbox_mock_data.dart';

/// 项目一的**共享演示消息源**。
///
/// 为什么要有它：概览页要显示「待处理消息 / 已转化 / 已归档」的条数，
/// 而消息页原来把列表放在自己的 State 里。用户在消息页转了一条任务、
/// 回到概览，统计却还是旧数字——这就是典型的「两份数据互相矛盾」。
///
/// 约定与 [DemoTaskStore] 一致：
/// - 全应用只有这一份消息列表，消息页读写、概览只读；
/// - 只在内存里，退出应用即丢失；
/// - 首次访问时按当时的时间播种一次，跨天不重播（用户的操作要留住）。
///
/// 后续接入真实数据库时，把这个类换成 repository 即可，
/// 页面只依赖 `items` / `setAt` / `removeAt` / `insert` 与四个计数。
class DemoInboxStore extends ChangeNotifier {
  DemoInboxStore._();

  static final DemoInboxStore instance = DemoInboxStore._();

  List<InboxMessage>? _items;

  List<InboxMessage> get items {
    _items ??= InboxMockData.items(AppClock.now());
    return List<InboxMessage>.unmodifiable(_items!);
  }

  int get total => items.length;

  /// 按筛选口径数条数（概览的四格统计、消息页胶囊上的数字都走这里）。
  ///
  /// 不在这里另写一套 if：口径只有 [InboxFilter.matches] 一份，
  /// 这样「概览显示 3、点进去 2 条」这种自相矛盾在结构上就不可能出现。
  int countOf(InboxFilter filter) => items.where(filter.matches).length;

  /// 未处理 = 待处理 + 已识别（还没转任务、也没归档）。
  int get pendingCount => items.where((InboxMessage m) => m.isPending).length;

  /// 已转化 = 真的建过任务（不含已归档）。
  int get convertedCount => items.where((InboxMessage m) => m.isConverted).length;

  /// 已归档 = 处理完毕但没有建任务。
  int get archivedCount => items.where((InboxMessage m) => m.isArchived).length;

  int indexOfId(String id) => items.indexWhere((InboxMessage m) => m.id == id);

  /// 就地替换一条（转化、归档、撤销都走这里）。
  void setAt(int index, InboxMessage message) {
    _ensureSeeded();
    if (index < 0 || index >= _items!.length) {
      return;
    }
    _items![index] = message;
    notifyListeners();
  }

  void removeAt(int index) {
    _ensureSeeded();
    if (index < 0 || index >= _items!.length) {
      return;
    }
    _items!.removeAt(index);
    notifyListeners();
  }

  /// 按原下标插回（撤销删除用）。
  void insert(int index, InboxMessage message) {
    _ensureSeeded();
    _items!.insert(index.clamp(0, _items!.length), message);
    notifyListeners();
  }

  void _ensureSeeded() {
    _items ??= InboxMockData.items(AppClock.now());
  }

  /// 把演示消息恢复成初始状态，并通知界面刷新（「清理演示数据」用）。
  void resetToSeed() {
    _items = null;
    notifyListeners();
  }

  /// 仅供测试：丢弃当前状态，下次读取重新播种。
  @visibleForTesting
  void resetForTest() {
    _items = null;
  }
}
