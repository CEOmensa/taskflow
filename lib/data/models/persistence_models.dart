/// 持久化层自己的小模型（项目二，P0）。
///
/// 这些不是 UI 模型，也不该被页面直接引用：
/// - [AttachmentRecord] 是图片附件的**元数据**，图片本体在文件系统里；
/// - [OperationLogEntry] 只记"谁在什么时候做了什么"，**不记原文**；
/// - [RepositoryChange] 是数据变更通知的内容（谁变了、怎么变的）；
/// - [AppSettingRow] 是键值设置的一行。
library;

/// 图片附件的元数据。
///
/// ## 为什么图片不塞进数据库
///
/// 一张手机照片 2–5 MB，存成 BLOB 会让数据库文件迅速膨胀到几百 MB，
/// 而且每次 `SELECT *` 都可能把图片读进内存。附件走文件系统、数据库只存
/// "它是谁、在哪、多大、哈希是多少"，是更稳的分工。
///
/// [nonce] 与 [cipherVersion] 为 P4 的 AES-GCM 文件加密预留：
/// 每张图片一个独立随机 nonce，存这里；密文文件本体不含 nonce。
class AttachmentRecord {
  const AttachmentRecord({
    required this.id,
    this.arrangementId,
    required this.fileName,
    required this.mimeType,
    required this.byteSize,
    required this.sha256,
    this.nonce = '',
    this.cipherVersion = 1,
    required this.storagePath,
    required this.createdAt,
    this.deletedAt,
    this.orphanedAt,
  });

  final String id;

  /// 关联的安排；为空表示"传上来了但还没挂到哪条安排上"。
  final String? arrangementId;

  final String fileName;
  final String mimeType;
  final int byteSize;

  /// 明文的 SHA-256（十六进制）。用于校验解密结果、查重。
  final String sha256;

  /// AES-GCM 的 12 字节 nonce（base64）。明文未加密时为空。
  final String nonce;

  /// 加密格式版本，便于以后换算法而不破坏老文件。
  final int cipherVersion;

  /// 相对应用私有目录的路径（不存绝对路径：应用重装后沙箱路径会变）。
  final String storagePath;

  final DateTime createdAt;
  final DateTime? deletedAt;

  /// 失去归属的时刻。
  ///
  /// 这条记录**曾经挂过某条安排，而那条安排已经被永久删除**。
  /// 由删除安排的事务写入（先打标、再删行），外键随后把
  /// [arrangementId] 置空，这个痕迹用来把两种"没有关联安排"分开：
  ///
  /// | arrangementId | orphanedAt | 含义 | 清理器 |
  /// |---|---|---|---|
  /// | 非空 | 任意 | 正常挂在安排上 | 保留 |
  /// | 空 | 空 | 导入后还没挂上去 | **保留** |
  /// | 空 | 非空 | 原安排已被永久删除 | **可回收** |
  ///
  /// 注意它**不是**软删除标记：进回收站的安排行还在，附件不会被摘下来，
  /// 所以回收站里的图片恢复时一定还在。
  final DateTime? orphanedAt;

  bool get isDeleted => deletedAt != null;

  /// 这条记录是否因为关联安排被永久删除而成为待清理的孤儿。
  bool get isOrphaned => arrangementId == null && orphanedAt != null;

  AttachmentRecord copyWith({
    String? arrangementId,
    String? nonce,
    int? cipherVersion,
    String? storagePath,
    DateTime? deletedAt,
    DateTime? orphanedAt,
    bool clearDeletedAt = false,
  }) {
    return AttachmentRecord(
      id: id,
      arrangementId: arrangementId ?? this.arrangementId,
      fileName: fileName,
      mimeType: mimeType,
      byteSize: byteSize,
      sha256: sha256,
      nonce: nonce ?? this.nonce,
      cipherVersion: cipherVersion ?? this.cipherVersion,
      storagePath: storagePath ?? this.storagePath,
      createdAt: createdAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      orphanedAt: orphanedAt ?? this.orphanedAt,
    );
  }
}

/// 操作日志的一条。
///
/// [detail] 只允许写结构化的状态迁移，例如
/// `messageState: pending->processed`、`attachment: added`。
/// **不允许写原文、来源群名、文件路径**——日志可能被导出、被截图。
class OperationLogEntry {
  const OperationLogEntry({
    this.id,
    required this.entityType,
    required this.entityId,
    required this.action,
    this.detail = '',
    required this.createdAt,
  });

  final int? id;

  /// `arrangement` / `attachment` / `database`。
  final String entityType;

  final String entityId;

  /// 动词：`created` / `converted` / `completed` / `recycled` / `purged` …
  final String action;

  final String detail;
  final DateTime createdAt;
}

/// 一次数据变更。
class RepositoryChange {
  const RepositoryChange({
    required this.entityType,
    required this.entityId,
    required this.kind,
  });

  final String entityType;
  final String entityId;
  final RepositoryChangeKind kind;

  @override
  String toString() => 'RepositoryChange($entityType/$entityId/${kind.name})';
}

enum RepositoryChangeKind { inserted, updated, deleted, replaced }

/// `app_settings` 的一行。
class AppSettingRow {
  const AppSettingRow({
    required this.key,
    required this.value,
    required this.updatedAt,
  });

  final String key;
  final String value;
  final DateTime updatedAt;
}
