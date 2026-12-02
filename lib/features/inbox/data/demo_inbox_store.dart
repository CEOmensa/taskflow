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
  ///
  /// 回收站里的记录也在这条规则之外（V2.7 B2）：它们只属于回收站，
  /// 一旦出现在待处理或已处理列表里，「删除」就等于没删。
  /// 需要看回收站请用 [ArrangementStore.recycled]。
  List<InboxMessage> get items {
    return _store.messages
        .where((Arrangement a) => !a.isRecycled)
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
  Future<bool> setAt(int index, InboxMessage message) {
    return _store.applyMessage(message);
  }

  Future<void> removeAt(int index) {
    final List<InboxMessage> list = items;
    if (index < 0 || index >= list.length) {
      return Future<void>.value();
    }
    return _store.removeMessage(list[index].id);
  }

  /// 按原下标插回（撤销删除用）。
  Future<void> insert(int index, InboxMessage message) {
    return _store.insertMessage(index, message);
  }

  /// 新增一条消息（手动导入 / 「模拟新消息」用），插到列表最前。
  ///
  /// 三条约束：
  /// - **不覆盖**：id 已存在时返回 `false`（同一条消息不能有两行）；
  /// - 插入的是一条 `pending` 消息，不是安排——安排要等转换时才产生；
  /// - 插入不会触发 AI 识别。识别由调用方显式调用
  ///   `AiTakeoverStore.runPending()`，因为「谁在什么时机触发 AI」属于
  ///   流程决策，不该藏在数据源里。
  Future<bool> addMessage(InboxMessage message) async {
    if (message.id.trim().isEmpty) {
      return false;
    }
    if (_store.byId(message.id) != null) {
      return false;
    }
    await _store.insertMessage(0, message);
    return true;
  }

  /// 删除 → 进回收站（V2.7 B2）。
  ///
  /// 不再物理删除：删掉的消息要在回收站里留 7 天，期间能恢复到清单。
  /// 返回 `false` 表示这条不是消息（手动安排）或找不到，调用方不该动界面。
  Future<bool> moveToRecycle(String messageId) => _store.moveToRecycle(messageId);

  /// 撤销「删除」：把消息从回收站拿回删除前的状态（不建安排）。
  Future<bool> undoRecycle(String messageId) => _store.undoRecycle(messageId);

  /// 把演示消息恢复成初始状态（恢复演示种子与测试用）。
  /// 「我的 → 清理演示数据」入口已于 2026-12-02 撤下，方法本身保留。
  Future<void> resetToSeed() => _store.resetToSeed();

  @visibleForTesting
  void resetForTest() => _store.resetForTest();

  @override
  void addListener(VoidCallback listener) => _store.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _store.removeListener(listener);
}
