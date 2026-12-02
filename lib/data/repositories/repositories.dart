/// 数据访问接口（项目二，P0）。
///
/// ## 先定接口，再换实现
///
/// 页面与 `ArrangementStore` 只认这些抽象类。今天是 SQLite 实现，
/// 明天换 SQLCipher、后天加导出/备份，调用方一行不用改。
///
/// ## 为什么接口里没有 SQL 类型
///
/// 没有 `Map<String, Object?>`、没有 `Database`、没有 `Transaction`。
/// 一旦 `Database` 出现在接口签名里，业务层就会开始 `rawQuery`，
/// 表结构从此变成公开 API——改一列就要改页面。
///
/// ## 事务怎么暴露
///
/// 用 [DataTransaction] 作用域而不是把底层的 `Transaction` 抛给调用方：
/// 作用域里只有有限的几个动词，写不出"删除整张表"这种意外。
library;

import '../../shared/models/arrangement.dart';
import '../models/notification_receipt.dart';
import '../models/persistence_models.dart';

/// 事务作用域。
///
/// 需求里"不能只完成一半"的操作，都在一次 [ArrangementRepository.runInTransaction]
/// 里通过它完成：消息转安排、安排删除、回收站恢复、永久删除、完成、改时间、附件增删。
abstract class DataTransaction {
  Future<void> saveArrangement(Arrangement arrangement, {double? sortIndex});

  Future<void> deleteArrangement(String id);

  /// 按给定顺序重写 `sort_index`（结构性变更：插入到最前、删除、撤销删除）。
  ///
  /// **必须能在事务里调用**：一次「新建 + 打日志 + 重排」要一起成功或一起失败。
  /// 早先重排走的是仓储的 [ArrangementRepository.reorder]（自己开事务），
  /// 于是「记录写进去了、顺序没写进去」这种半截状态在结构上是可能的。
  Future<void> reorder(List<String> idsInOrder);

  Future<void> saveAttachment(AttachmentRecord record);

  Future<void> deleteAttachment(String id);

  /// 追加一条操作日志。[detail] 只写状态迁移，不写原文。
  Future<void> appendLog(OperationLogEntry entry);

  Future<void> putSetting(String key, String value);

  /// 在同一个事务里写一条通知去重回执。
  ///
  /// ## 为什么它必须和消息写在一起
  ///
  /// 回执是「这条系统通知我收过了、对应哪条消息」的**唯一索引**。
  /// 如果它和消息分两次提交，就会出现「消息写进去了、回执没写进去」
  /// 的半截状态——下一次同一个 key 的通知来了，因为查不到回执，
  /// 会被当成新内容再存一次，用户看到两条几乎一样的消息；
  /// 更糟的是同标识的**新内容**也可能因此被误判成重复而吞掉。
  ///
  /// 所以：**消息行与回执要么都成功，要么都不成功。**
  /// 实现方必须把它写进调用方正在用的那个事务，不允许另开事务。
  Future<void> saveNotificationReceipt(NotificationReceipt receipt);
}

/// 安排域。
abstract class ArrangementRepository {
  /// 全量读取，按显示顺序返回。
  Future<List<Arrangement>> loadAll();

  Future<Arrangement?> findById(String id);

  Future<Arrangement?> findByMessageId(String messageId);

  /// 保存一条（存在则更新，不存在则插入）。
  Future<void> save(Arrangement arrangement, {double? sortIndex});

  /// 批量写入，整批一个事务。
  Future<void> saveAll(List<Arrangement> items);

  /// 清空并重写（恢复种子 / 清空演示数据）。
  Future<void> replaceAll(List<Arrangement> items);

  Future<void> delete(String id);

  /// 按给定顺序重写排序值。
  Future<void> reorder(List<String> idsInOrder);

  /// 在一个事务里执行多步操作。
  Future<T> runInTransaction<T>(Future<T> Function(DataTransaction txn) action);

  /// 数据变更广播。Store 之外想监听（例如"数据体检"页）时可以订阅。
  Stream<RepositoryChange> get changes;

  Future<void> dispose();
}

/// 消息域。
///
/// 消息不是另一张表，而是 `arrangements` 里 `message_id` 非空的行。
/// 单独开接口是因为**消息域的查询口径与安排域不同**：
/// 安排看 `arrangement_state`，消息看 `message_state`，混用就会重演
/// "手动安排混进已处理列表"那个 bug。
abstract class MessageRepository {
  /// 全部消息（含回收站），不含手动安排。
  Future<List<Arrangement>> loadMessages();

  /// 按消息状态筛选（待处理 / 已处理 / 回收站）。
  Future<List<Arrangement>> messagesInState(MessageState state);

  Future<Arrangement?> findMessage(String messageId);

  Future<void> save(Arrangement arrangement);
}

/// 附件域（P4 起真正使用）。
abstract class AttachmentRepository {
  Future<List<AttachmentRecord>> loadAll();

  Future<List<AttachmentRecord>> forArrangement(String arrangementId);

  Future<AttachmentRecord?> findById(String id);

  Future<void> save(AttachmentRecord record);

  /// 删除元数据（文件由附件存储层删除）。
  Future<void> delete(String id);

  Future<void> deleteForArrangement(String arrangementId);
}

/// 设置域。
abstract class SettingsRepository {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> remove(String key);

  Future<Map<String, String>> readAll();
}

/// 操作日志域。
abstract class OperationLogRepository {
  Future<void> append(OperationLogEntry entry);

  Future<List<OperationLogEntry>> recent({int limit = 100});

  Future<List<OperationLogEntry>> forEntity(String entityType, String entityId);

  /// 清理早于 [cutoff] 的日志，返回删除条数。
  Future<int> purgeOlderThan(DateTime cutoff);
}

/// 通知去重回执域（项目五）。
///
/// 只做一件事：回答「这条系统通知我是不是已经收过了」。
/// **不存正文**，所以这个接口不可能被误用成"第二个消息表"。
abstract class NotificationReceiptRepository {
  Future<List<NotificationReceipt>> loadAll();

  /// 按「包名 + 系统 key」找。key 为空时返回 null——
  /// 没有稳定身份时不能凭包名认定是同一条。
  Future<NotificationReceipt?> findByIdentity(
    String packageName, {
    String? notificationKey,
  });

  /// 找同内容、且发布时间不早于 [since] 的回执。
  ///
  /// 用于「key 每次都变、但内容一样」的应用。**只在短时间窗内**查：
  /// 不同群发同一句话是常态，时间窗拉长会把它们合并掉。
  Future<NotificationReceipt?> findRecentByFingerprint(
    String fingerprint, {
    required DateTime since,
  });

  Future<void> save(NotificationReceipt receipt);

  /// 清空。用于恢复演示种子（播种与测试）。返回删除条数。
  /// 「我的」页面上的「清理演示数据」入口已于 2026-12-02 撤下，方法本身保留。
  Future<int> deleteAll();
}
