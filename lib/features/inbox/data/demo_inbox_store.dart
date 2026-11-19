import 'package:flutter/foundation.dart';

import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../../shared/models/inbox_message.dart';

/// 消息的**兼容适配器**（V2.7 起不再持有数据）。
///
/// 消息也是中央 [ArrangementStore] 里的记录：`messageId != null` 的那些。
/// 这里只做两件事：
///
/// 1. 读：把记录投影成 [InboxMessage]；
/// 2. 写：把旧 API（`setAt` / `removeAt` / `insert`）翻译成 Store 操作。
///
/// **没有第二份列表，也没有第二套通知**：`items` 每次现算，
/// [addListener] 直接转发给中央 Store。
class DemoInboxStore implements Listenable {
  DemoInboxStore._();

  static final DemoInboxStore instance = DemoInboxStore._();

  ArrangementStore get _store => ArrangementStore.instance;

  /// 全部消息（只读投影）。
  ///
  /// 过滤条件是 `messageId != null`——**不是** `messageState`：
  /// 手动创建的安排 `messageState` 也是 `processed`，
  /// 按状态过滤会让它们混进消息列表。
  List<InboxMessage> get items {
    return _store.messages
        .map((Arrangement a) => a.toInboxMessage())
        .whereType<InboxMessage>()
        .toList(growable: false);
  }

  int get total => items.length;

  /// 按筛选口径数条数。口径只有 [InboxFilter.matches] 一份。
  int countOf(InboxFilter filter) => items.where(filter.matches).length;

  /// 未处理 = 还需要用户做点什么（AI 提取中 / 失败 / 待确认 / 疑似重复）。
  int get pendingCount => items.where((InboxMessage m) => m.isPending).length;

  /// 已转化 = 真的建过安排（不含只标了已处理的）。
  int get convertedCount => items.where((InboxMessage m) => m.isConverted).length;

  /// 已处理但没建安排。
  int get archivedCount => items.where((InboxMessage m) => m.isArchived).length;

  int indexOfId(String id) => items.indexWhere((InboxMessage m) => m.id == id);

  /// 就地替换一条（转化、标记已处理、撤销都走这里）。
  ///
  /// 安排侧字段不会被抹掉：只按新消息更新原文 / 来源 / 状态。
  void setAt(int index, InboxMessage message) {
    _store.applyMessage(message);
  }

  void removeAt(int index) {
    final List<InboxMessage> list = items;
    if (index < 0 || index >= list.length) {
      return;
    }
    _store.removeMessage(list[index].id);
  }

  /// 按原下标插回（撤销删除用）。
  void insert(int index, InboxMessage message) {
    _store.insertMessage(index, message);
  }

  /// 把演示消息恢复成初始状态（「清理演示数据」用）。
  void resetToSeed() => _store.resetToSeed();

  @visibleForTesting
  void resetForTest() => _store.resetForTest();

  @override
  void addListener(VoidCallback listener) => _store.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _store.removeListener(listener);
}
