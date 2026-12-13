/// 本地数据库的表结构定义（项目二，P1）。
///
/// ## 只有这一个地方写 DDL
///
/// 建表语句、表名、列名全部集中在这里。DAO 与 Repository 只引用常量，
/// **不自己拼表名和列名**——散落在各处的字符串迟早出现一处写错、而
/// SQLite 到运行时才报错的局面。
///
/// ## 三条状态轴原样保留
///
/// 项目一在 `Arrangement` 上定了三条互不干涉的轴：
/// `messageState` / `arrangementState` / `isAiSuggested`。
/// 数据库不做任何"合并"或"归一化"——三者各一列，语义与内存模型逐字对应。
/// 把 `recycle` 和 `deleted` 合成一个状态字段，会重新造出
/// 「删了消息，安排跟着没了」那个已经修过的 bug。
///
/// ## 时间为什么存 TEXT 而不是 INTEGER
///
/// 存 `millisecondsSinceEpoch` 会丢掉"墙上时间"：用户设了「周三 15:00 的课」，
/// 换到另一个时区再打开，会变成 14:00 或 16:00。个人日程表达的是本地钟点，
/// 不是绝对时刻。所以统一存 `DateTime.toIso8601String()`（本地时间、无时区后缀），
/// 读回来 `DateTime.parse` 得到同一钟点。
///
/// ISO-8601 定长格式也支持字典序比较，`ORDER BY due_at` 仍然正确。
library;

/// 当前 schema 版本。**每次改表必须 +1，并在 `migrations.dart` 补一个脚本。**
///
/// 版本号写进 SQLite 的 `PRAGMA user_version`，由 sqflite 在打开时比对，
/// 决定走 `onCreate` 还是 `onUpgrade`。
///
/// ## 版本历史
///
/// - v1：初始结构。
/// - v2：`attachments.orphaned_at`。见下面 [Tables.attachments] 的说明：
///   `ON DELETE SET NULL` 会把"安排被永久删除"变成"没有关联安排"，
///   与"传上来了还没挂上去"从数据上无法区分，必须再加一列留下痕迹。
/// - v3：`arrangements.recycle_source`。记下这次从哪一侧删的（清单 / 消息 /
///   历史）；旧数据标 `legacy` 且**不自动清理**。来源列决定删除时是
///   "成对进站"还是"只归档消息"。
/// - v4：`arrangements.recycle_policy`。把"保留期"从来源里拆出来：新版 7 天、
///   旧清单项沿用 30 天、旧消息项 7 天、来源不明不自动清理。见 `migrations.dart`。
/// - v5（项目五）：`arrangements.origin_app_name` + `arrangements.capture_channel`，
///   以及新表 [Tables.notificationReceipts]。前两列让「系统通知来的消息」
///   能记住映射出的应用名与接收方式；新表只存**去重指纹**，不存正文。
/// - v6（长正文与标题专项）：`arrangements.notification_title`。系统通知的
///   原始标题单独存一列——它常常是发送人或群名，不能当消息摘要，但它是
///   系统给的事实，详情页要能原样展示；只放在 `message_summary` 里会被
///   「本地生成标题」覆盖掉，重启后就再也说不清系统当时给的是什么。
/// - v7（通知可靠性专项）：`arrangements.notification_messages / notification_extra_text /
///   notification_revision / notification_key / body_merged`。前两列让「一条通知里
///   谁说了哪句」能逐条保存；`notification_revision` 记同一通知的第几次内容变化；
///   `notification_key` 把同一条通知的多次投递串起来；`body_merged` 说明正文
///   是否由多个系统字段合并。旧行 `notification_messages` 为 NULL，表示
///   「历史数据未记录逐条消息」——**不回填、不反推**。
const int kSchemaVersion = 9;

/// 表名常量。
class Tables {
  const Tables._();

  /// 安排 + 消息的统一实体表。
  ///
  /// 项目一的 `Arrangement` 同时承担"一条消息"和"一条安排"两种形态，
  /// 靠 `message_id` 是否为空区分。数据库保留这个设计：
  /// 不拆成 messages / arrangements 两张表，因为
  /// 「消息转成安排」在业务上就是**同一行改几个字段**，
  /// 拆表会引入"两行之间的关联可能断"的新故障模式。
  static const String arrangements = 'arrangements';

  /// 图片附件的元数据（P4 接入文件加密后写入；本阶段只建表）。
  static const String attachments = 'attachments';

  /// 键值型应用设置。
  static const String appSettings = 'app_settings';

  /// 操作日志。只记动作与状态迁移，**不记原文、不记密钥**。
  static const String operationLogs = 'operation_logs';

  /// 数据库自身的元信息（安装 id、种子版本、建库时间）。
  static const String schemaMetadata = 'schema_metadata';

  /// 通知去重回执（项目五，v5）。
  ///
  /// 一条系统通知被收进来时，这里留一条**只含指纹**的回执：
  /// 包名、`sbn.key`、`postTime`、内容哈希、以及它生成了哪条消息。
  ///
  /// ## 为什么单独一张表
  ///
  /// 1. 去重信息不属于「一条消息」，硬塞进 `arrangements` 会污染每条记录；
  /// 2. 回执**不含正文**：正文只在 `arrangements.original_text` 存一份，
  ///    这里只有哈希。这样"原文只有一份"这条规则不被破坏，表被翻出来
  ///    也读不到用户的通知内容；
  /// 3. 通知被系统移除、应用被卸载、消息被用户删掉之后，回执仍要留着——
  ///    否则同一条通知会在下次重连时再生成一条新消息。
  static const String notificationReceipts = 'notification_receipts';
  static const String notificationReview = 'notification_review';
}

/// 建表语句（v1）。
///
/// 顺序有意义：`attachments` 引用 `arrangements(id)`，被引用的表必须先建。
const List<String> kCreateTableStatements = <String>[
  kCreateNotificationReviewTable,
  '''
  CREATE TABLE ${Tables.arrangements} (
    id TEXT PRIMARY KEY NOT NULL,
    message_id TEXT,
    original_text TEXT NOT NULL DEFAULT '',
    message_summary TEXT NOT NULL DEFAULT '',
    -- v6：系统通知的原始标题。可能是发送人 / 群名 / 应用自拟的标题，
    -- 语义由应用决定，系统没有承诺；因此它只作为「系统给的事实」保存，
    -- 不参与列表标题的选择（列表标题在 message_summary）。
    notification_title TEXT NOT NULL DEFAULT '',
    -- v7：结构化消息（JSON 数组，每条带 text / sender / at）。
    -- NULL 有明确含义：这条通知消息是 V2.17 及以前收的，当时没有逐条记录。
    -- 本版起写入的普通通知会写 '[]'（系统确实没有结构化消息）。
    notification_messages TEXT,
    -- v7：结构化消息之外、系统另外提供的文本（不塞进任何一条消息）。
    notification_extra_text TEXT NOT NULL DEFAULT '',
    -- v7：同一通知的第几次内容变化；0 = 第一次收到。
    notification_revision INTEGER NOT NULL DEFAULT 0,
    -- v7：StatusBarNotification.key，只用于串联同一条通知的更新。
    notification_key TEXT,
    -- v8：系统通知的来源应用包名。判断「这条新通知是不是那条旧消息」时
    -- 必须带上它：不同应用可以弹出正文相同、时间相近的通知。
    -- NULL = 这条记录没有包名（v8 之前收的 / 手动录入），不能反推。
    origin_package TEXT,
    -- v7：正文是否由多个系统字段合并而成。
    body_merged INTEGER NOT NULL DEFAULT 0,
    origin_app TEXT,
    origin_type TEXT,
    origin_group_name TEXT,
    origin_sender TEXT,
    -- v5：由包名映射出的应用显示名。系统通知只给包名，枚举装不下任意应用。
    origin_app_name TEXT,
    -- v5：这条消息是怎么进来的（manual / notification）。
    -- 详情页的「接收方式」读它，说明正文来自系统通知栏而不是应用内部聊天。
    capture_channel TEXT NOT NULL DEFAULT 'manual',
    -- 四列全空时要区分两种含义：
    --   0 = 没有来源（null），不显示来源块
    --   1 = 有来源对象但字段全空（MessageOrigin.unknown），显示「来源未知」
    -- 少了这一列，"来源未知"读回来会变成"没有来源"，界面上来源块会消失。
    origin_present INTEGER NOT NULL DEFAULT 0,
    received_at TEXT,
    message_state TEXT NOT NULL,
    arrangement_type TEXT,
    arrangement_title TEXT,
    due_at TEXT,
    due_has_time INTEGER NOT NULL DEFAULT 1,
    start_at TEXT,
    duration_minutes INTEGER,
    is_completed INTEGER NOT NULL DEFAULT 0,
    arrangement_state TEXT NOT NULL,
    deleted_at TEXT,
    -- V2.11：回收来源（checklist / message / legacy）。为 NULL 表示不在回收站，
    -- 或更老的数据尚未标记；迁移脚本会把旧的回收行显式写成 legacy。
    recycle_source TEXT,
    -- v4：保留期策略（current7 / legacyChecklist30 / legacyMessage7 /
    -- unknown / active）。与 recycle_source 分开，避免升级时把旧清单项
    -- 直接按新 7 天清掉。
    recycle_policy TEXT NOT NULL DEFAULT 'unknown',
    note TEXT NOT NULL DEFAULT '',
    location TEXT NOT NULL DEFAULT '',
    is_ai_suggested INTEGER NOT NULL DEFAULT 0,
    legacy_message_status TEXT,
    legacy_converted_to_task INTEGER NOT NULL DEFAULT 0,
    legacy_priority TEXT NOT NULL DEFAULT 'medium',
    legacy_category TEXT NOT NULL DEFAULT 'personal',
    sort_index REAL NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    data_version INTEGER NOT NULL DEFAULT 1
  )
  ''',
  // 同一个 messageId 在库里最多一行。业务层 convert() 已经幂等，
  // 但幂等靠的是"先查后写"，并发或重启后仍可能漏；唯一索引是最后一道闸。
  // 手动安排 message_id 为 NULL，多个 NULL 在 SQLite 唯一索引里互不冲突。
  '''
  CREATE UNIQUE INDEX ux_arrangements_message_id
    ON ${Tables.arrangements} (message_id)
    WHERE message_id IS NOT NULL
  ''',
  '''
  CREATE INDEX ix_arrangements_bucket
    ON ${Tables.arrangements} (arrangement_state, is_ai_suggested)
  ''',
  '''
  CREATE INDEX ix_arrangements_message_state
    ON ${Tables.arrangements} (message_state)
  ''',
  '''
  CREATE INDEX ix_arrangements_due
    ON ${Tables.arrangements} (due_at)
  ''',
  '''
  CREATE INDEX ix_arrangements_recycle_policy
    ON ${Tables.arrangements} (recycle_policy)
  ''',
  // v5：通知去重回执。**只存指纹，不存正文**——正文只在 arrangements 里一份。
  //
  // notification_key：Android 的 StatusBarNotification.key。同一通知被更新时
  //   key 不变，所以 (package_name, notification_key) 是「同一条通知」的主证据。
  //   允许为空：某些路径（例如用户主动同步当前通知）拿不到稳定 key。
  // content_fingerprint：包名 + 标题 + 正文 + MessagingStyle 行 的归一化哈希。
  //   用于「key 每次都变、但内容一样」的应用——只作为**短时间窗内**的辅助判断，
  //   不当作永久身份（不同群发同一句话不该被合并）。
  '''
  CREATE TABLE ${Tables.notificationReceipts} (
    id TEXT PRIMARY KEY NOT NULL,
    package_name TEXT NOT NULL,
    notification_key TEXT,
    posted_at INTEGER NOT NULL,
    content_fingerprint TEXT NOT NULL,
    message_id TEXT,
    revisions INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE UNIQUE INDEX ux_receipts_key
    ON ${Tables.notificationReceipts} (package_name, notification_key)
    WHERE notification_key IS NOT NULL
  ''',
  '''
  CREATE INDEX ix_receipts_fingerprint
    ON ${Tables.notificationReceipts} (content_fingerprint, posted_at)
  ''',
  '''
  CREATE INDEX ix_receipts_message
    ON ${Tables.notificationReceipts} (message_id)
  ''',
  '''
  CREATE TABLE ${Tables.attachments} (
    id TEXT PRIMARY KEY NOT NULL,
    arrangement_id TEXT,
    file_name TEXT NOT NULL,
    mime_type TEXT NOT NULL,
    byte_size INTEGER NOT NULL,
    sha256 TEXT NOT NULL,
    nonce TEXT NOT NULL DEFAULT '',
    cipher_version INTEGER NOT NULL DEFAULT 1,
    storage_path TEXT NOT NULL,
    created_at TEXT NOT NULL,
    deleted_at TEXT,
    -- 这一列解决的是「两种 arrangement_id 为空分不清」的问题。
    --
    -- 外键是 ON DELETE SET NULL：安排被永久删除时，附件行不会消失，
    -- 只会把 arrangement_id 置空。而「刚导入、还没挂到哪条安排上」
    -- 也是空。两者从数据上完全一样，清理器就无从判断该不该删。
    --
    -- 约定：
    --   arrangement_id IS NULL AND orphaned_at IS NULL  → 合法的未关联附件，**保留**
    --   arrangement_id IS NULL AND orphaned_at IS NOT NULL → 原安排已被永久删除，**可清理**
    --
    -- 打标发生在「删除安排」的同一个事务里（先 UPDATE 再 DELETE），
    -- 所以外键置空之前痕迹已经写下，不依赖任何页面调用者记得删图片。
    orphaned_at TEXT,
    FOREIGN KEY (arrangement_id) REFERENCES ${Tables.arrangements} (id)
      ON DELETE SET NULL
  )
  ''',
  '''
  CREATE INDEX ix_attachments_arrangement
    ON ${Tables.attachments} (arrangement_id)
  ''',
  '''
  CREATE INDEX ix_attachments_orphaned
    ON ${Tables.attachments} (orphaned_at)
  ''',
  '''
  CREATE TABLE ${Tables.appSettings} (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE ${Tables.operationLogs} (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    entity_type TEXT NOT NULL,
    entity_id TEXT NOT NULL,
    action TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX ix_logs_entity
    ON ${Tables.operationLogs} (entity_type, entity_id)
  ''',
  '''
  CREATE INDEX ix_logs_created
    ON ${Tables.operationLogs} (created_at)
  ''',
  '''
  CREATE TABLE ${Tables.schemaMetadata} (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
];

/// `schema_metadata` 里用到的键。
class MetadataKeys {
  const MetadataKeys._();

  /// 本次安装的随机标识。卸载重装会重新生成，用于区分"同一个库"和"新装的库"。
  static const String installId = 'install_id';

  /// 建库时间。
  static const String createdAt = 'created_at';

  /// 演示种子写入版本。避免每次启动重复灌入演示数据。
  static const String seedVersion = 'seed_version';

  /// 数据库数据的格式版本，与 `PRAGMA user_version` 同步记录一份，
  /// 便于备份/排查时直接从表里读出（不必依赖 sqlite 元信息）。
  static const String schemaVersion = 'schema_version';
}

/// Encrypted database only; the raw payload is never written to application logs.
const String kCreateNotificationReviewTable =
    "CREATE TABLE IF NOT EXISTS notification_review ("
    "id TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL, "
    "disposition TEXT NOT NULL, rule_id TEXT NOT NULL, reason TEXT NOT NULL, "
    "rule_version INTEGER NOT NULL, posted_at INTEGER NOT NULL)";
