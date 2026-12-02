# 一个月内部测试版：现状盘点与四周排期

> **⚠️ 2026-12-02 补充标注（负责人本轮决定）**
>
> - **基础提醒（项目八）本期取消**：本文件里与基础提醒相关的计划、剩余工作、
>   依赖与工作量估算（§0.2 及相关排期）**一律作废，本期不再启动**，
>   也不作为本期交付或验收的前提。是否日后重启由负责人另行决定——
>   这条标注**不代表**该功能永远不做。
> - 下文正文是 **2026-11-24 的历史盘点与排期**（基线 `v2.9.6+30`），**原样保留**，
>   不因本次取消而改写；正文里的状态描述只对当天的基线成立（此后通知监听已实现、
>   界面文案已调整）。**当前状态以代码与最新交付记录为准**（见 `docs/v2.18.9_delivery.md`）。
> - 界面侧已于同日撤下"我的"页的「本地提醒（后续版本）」占位入口，
>   并移除"定时提醒、考试提醒与开机恢复将在后续项目交付"一类承诺；
>   通知收集（项目五）不在取消范围内。

> **日期**：2026-11-24 ｜ **盘点基线**：`v2.9.6+30`（P4b 条件通过）｜ **工作区**：干净
> **测试**：Dart 718 条全绿（68 个顶层测试文件）+ JVM 单测 7 条全绿
> **交付包**：`dist/TaskFlow-v2.9.6-internal.apk`，71,295,925 字节，debug 证书
> SHA-256 `F74AC492E014E03F6B31BD84FAE19B165D24410E5B691A1F050E5407B1CFF7FC`

## 盘点口径

- 只认**代码与测试能证明的事实**。文档声称但代码没有的，记为占位；代码有但真机没跑的，记为"实现完成 / 设备未验证"。
- P4b 按**内部测试范围条件通过**；**真机、低内存、断电、真实设备异常路径未验证的记录全部保留**；**项目二暂不标记全部完成**。
- 项目六、七的完整开发**暂缓**；现有规则识别与人工确认**继续保留**（不推倒重做）。
- 本轮不启动新模块开发，只做盘点与排期。

---

## 零、两个重点确认（先回答最关键的问题）

### 0.1 「通知监听」= **未开始，纯占位（零实现）**

| 证据类型 | 事实 |
|---|---|
| 代码搜索 | 全库 `.dart/.kt/.java/.xml` 搜 `NotificationListenerService` / `BIND_NOTIFICATION_LISTENER_SERVICE` / `android.service.notification` / `onNotificationPosted` / `StatusBarNotification`，**仅 1 处命中**：`lib/features/profile/presentation/profile_page.dart:391`，且是**说明文案**，不是实现 |
| Kotlin 源文件 | 全部 5 个：`MainActivity.kt`、`AttachmentCipherBridge.kt`、`ImagePickerBridge.kt`、`KeystoreBridge.kt`、`PickCopy.kt` —— **无一涉及通知** |
| Manifest | `AndroidManifest.xml` **无任何 `<service>` / `<receiver>` / 通知权限声明**；`INTERNET` 也不在正式包 |
| 消息来源 | 手动录入 `ImportMessagePage` + 演示种子 `inbox_mock_data.dart`（`msg-00x`）；真实录入 ID 前缀 `import-` |
| 界面口径 | `profile_page.dart:386` 写「未申请 · 项目一不读取通知」；:393 写「安装包里也没有对应的服务声明——消息全靠『手动录入』演示」；`ai_takeover_sheet.dart:154` 写「不是系统通知监听，不读取微信 / QQ 等应用的真实消息」 |

**结论**：界面文案是**诚实的占位说明**，不是虚假宣称；但功能本身**完全没有实现**。所有"微信 · 高数群 · 李静"来源标签都是用户手动选的或种子数据，**不代表真实抓取**。

### 0.2 「基础提醒」= **未开始，纯占位（零实现）**

| 证据类型 | 事实 |
|---|---|
| 代码搜索 | 全库搜 `AlarmManager` / `NotificationManager` / `NotificationChannel` / `NotificationCompat` / `PendingIntent` / `WorkManager` / `setExact` / `SCHEDULE_EXACT_ALARM` / `POST_NOTIFICATIONS` / `reminder` —— **零匹配** |
| Manifest | 无通知权限、无 `receiver`，不存在开机自启或定时调度组件 |
| 界面口径 | `profile_page.dart:423` 写「本地提醒（后续版本）」；:427–428 写「项目一未接入本地调度与通知权限，**所有提醒都不会真正触发**。定时提醒、考试提醒与开机恢复会在项目八交付」 |

**结论**：**到点不会响，这是确定的**。必须区分两件事：`Arrangement` 的时间字段、修改、完成、删除与持久化是**真实的**（write-through 落 SQLCipher，重启保留）；但**没有任何调度器**在这些时间点触发系统通知。所以"提醒的增删改 + 重启后如何处理"在当前版本**无对应实体可谈**——时间变更会落库，仅此而已。

---

## 一、逐项盘点

### 1. 清单与安排 —— **部分完成**（功能真实且测试充分；真机与异常路径未验）

**代码/测试证据**

- 唯一可写源 `lib/shared/data/arrangement_store.dart:67-70`，三类平权。核心方法：
  创建 `createArrangement` :616-643（底层 `add` :483-503）；编辑 `updateArrangement` :653-693（可改类型）；完成/取消 `toggle` :530-558；删除 `removeArrangementSnapshot` :703-722 → `removeArrangement` :913-952；撤销 `restoreRemoved` :728-758；消息回收站 `moveToRecycle` :1241-1282 / `undoRecycle` :1293-1328 / `restoreFromRecycle` :1335-1412；永久删除 `purgeMessage` :1417-1458。
- 落库真实：`_run` :176-206 → `_commitSave` :251-272 / `_commitDelete` :275-292 → repository 事务 → `ArrangementDao.upsert`。write-through，`await` 成功后才报成功，失败抛 `LocalWriteException`（:35-66, :219-230）。
- 图片附件（P4b）：三类共用详情页 `arrangement_detail_page.dart:278` 挂 `AttachmentSection`，按 `arrangement.id` 关联；走窄接口 `AttachmentGateway`（`attachment_service.dart:80-97`）；密文落私有目录、元数据落 `attachments` 表。
- 测试：`arrangement_store_test.dart`(29)、`arrangement_three_types_test.dart`(10)、`arrangement_store_persistence_test.dart`(8)、`task_add_flow_test.dart`(8)、`task_edit_test.dart`(6)、`task_swipe_confirm_test.dart`(7)、`recycle_bin_test.dart`(25)、`attachment_ui_test.dart`(14)、`attachment_flow_test.dart`(5)、`attachment_three_types_test.dart`(2)、`write_through_contract_test.dart`(7)。

**剩余工作**

- 真机走查三类 CRUD / 撤销 / 左滑 / 附件在厂商 ROM 上的手感与返回栈。
- 修复两处**旧入口**：`TaskDetailPage` 仍注册在 `/tasks/detail`（`app_navigation.dart:39`），`ai_assistant_page.dart:298` 仍跳转它，但**没有附件区**——与"三类共用同一详情页"口径不一致。
- `quick_add_fab.dart:130-138` 的"撤销"调用 `removeById` / `removeOwnById` **未 `await`**（fire-and-forget），强杀时可能丢；需改成走 write-through 的 `removeArrangementSnapshot`。
- P4b 保留未验证：删除时"文件删不掉→待清理"真实场景、`busy`/`unsupported` 错误码真机路径、复制中途真实读写失败、`sweepCache` 删失败兜底、多入口并发打开同一条。

**依赖**：一台物理 Android 真机；P4b 的 debug 包可覆盖安装。

**预计工作量**：真机走查 + 上述两处修复 **2–3 人日**；异常路径补验 **2–3 人日**。

**风险**：中。旧入口与未 await 的撤销是真实一致性缺口，但都有明确修法，不需要重做数据层。

---

### 2. 日历 —— **部分完成**（功能真实；真机手势与无障碍未验）

**代码/测试证据**

- 三视图真实：`view_switcher.dart:8-16`（枚举）、`month_grid.dart:20-175`（月）、`timeline_board.dart:24-60`（周 7 天 / 日 1 天共用）；分派 `calendar_page.dart:886-917`，切换 :278-287，翻页 :205-217/:260-272，滑动判定 :227-250（56dp / 300px/s）。
- 时间调整真实：`time_grid.dart` `TimeBlock` :179-672，长按 `_arm` :342-358、拖 `_drag` :360-365、落 `_drop` :370-382、中断 `_abort` :385-390；15 分钟吸附 `TimelineMetrics.snapMinutes = 15` :36。
- 冲突"先问再写"真实：`calendar_page.dart` `_moveEvent` :372-424 → `_conflictOf` :476-498 → 有冲突 `ConfirmDialog.show` :405-412，取消则"一个字都不写"（:413-416）。
- 三端同步真实：`DemoCalendarStore` 自述"只读投影适配器"（:8-16），无自有事件表；读同一 `confirmedArrangements`（清单 `tasks_page.dart:133`、概览 `dashboard_page.dart:103`、日历 `calendar_page.dart:153/169/304`）。"未安排时间"区 `calendar_page.dart:168-175 / :746-772`，刻意不编造 00:00。
- 测试：`calendar_block_drag_test.dart`(22)、`calendar_category_test.dart`(20)、`calendar_swipe_week_day_test.dart`(19)、`calendar_view_switch_test.dart`(10)、`calendar_swipe_month_test.dart`(7)、`three_end_sync_test.dart`(16)。

**剩余工作**

- 真机验证长按/拖动与 `PageView` 的手势竞技场（尤其滚动时误拖）。
- 已知缺口（**不是遗忘，是明确未做**，可延期）：拖动不跨日期；长按无无障碍入口（TalkBack 用户只能用详情页时间控件）；FAB 遮住周/日视图右下角约 56dp。
- "启动专注"仍是 `AppFeedback.comingSoon`（`arrangement_detail_page.dart:349-358`）——需明确它不在本月范围或删除入口。

**依赖**：真机；无需改数据层。

**预计工作量**：真机走查 **1–2 人日**；无障碍入口补做（若决定做）**1–2 人日**。

**风险**：低-中。核心逻辑有 100+ 条测试钉住；风险集中在真机手感与厂商 ROM 手势差异。

---

### 3. 消息 —— **部分完成**（手动录入/原文来源/转换真实；通知监听未开始；防重复仅 ID 幂等）

**代码/测试证据**

- **手动录入真实**：`import_message_page.dart` `ImportMessagePage`（:33）/`_submit()`（:66）；字段有原文（必填）、来源应用、群名、发送人；时间与类型不可录入（时间取 `AppClock.now()`，类型由群名/发送人推断 :80-82）。落库链：→ `DemoInboxStore.addMessage`（:86-95）→ `ArrangementStore.insertMessage()` → `arrangements` 表。测试 `ai_message_source_test.dart`「手动导入：真的写进待处理，并带上来源」(:124)。
- **原文与来源真实落库**：`inbox_message.dart:31` `rawText => detail.trim()`；`message_origin.dart:68` 四字段 app/type/groupName/sender；`database_schema.dart:69-85` 的 `arrangements` 表含 `original_text` / `message_summary` / 四来源列 / `origin_present` / `received_at`；`arrangement_mapper.dart:130-167` 写入、:239-264 读回；详情页 `message_detail_sheet.dart:99-117` 显示原文（`SelectableText`）与来源块，空原文写"暂无原文"不拿摘要冒充。测试 `message_detail_raw_test.dart`、`message_origin_test.dart`、`db_schema_test.dart:93`。
- **转清单真实**：UI 先确认 `convert_to_arrangement_sheet.dart` `_submit()` :290-308 → `inbox_message_actions.dart` `_store.convert()` :162-170；AI 全自动 `ai_takeover_store.dart` `runPending()` :283-344；核心 `arrangement_store.dart` `convert()` :1092-1173。
- **防重复的真实机制**：**只基于 message_id 幂等，没有标题相似度**。① `convert()` 五道门禁（:1102-1140，active 原样返回不覆盖）；② `addMessage` 按 id 判重（`demo_inbox_store.dart:90-92`）；③ 库层唯一索引 `ux_arrangements_message_id`（`database_schema.dart:109-116`）；④ AI 草稿按 `messageId` 索引的 Map（`ai_takeover_store.dart:170`）。全库搜 similarity/Levenshtein/相似度**无实现**；`MessageStatus.duplicate`（"疑似重复"）只是 `inbox_mock_data.dart` msg-006 的硬编码种子标签，界面已下线该状态（`inbox_page_structure_test.dart:215-221`）。
- **通知监听**：见 §0.1，**未开始**。

**剩余工作**

- 通知监听（项目五核心）需从零开发：原生 `NotificationListenerService` + 授权引导 + 原文/来源落库 + 真机 ROM 适配。
- 防重复若产品要求"内容相似也算重复"，需新增算法；当前只保证"同一条消息不建两次"。
- 保留未验证：真实通知下的 AI 接管表现（`v2.9.1_delivery.md:488` 明确"未测，全部走演示种子与『模拟新消息』"）；全自动一次转 6 条**只核对数量、未逐条核对置信度与字段**（`v2.9.1_delivery.md:63-69`）。

**依赖**：物理真机 + Android 通知使用权授权流程；厂商 ROM 白名单/保活差异。

**预计工作量**：通知监听真实实现与真机联调 **5–8 人日**（含授权引导、原文/来源解析、保活与 ROM 差异）；相似度去重（若做）**2–3 人日**。

**风险**：**高**。这是本月最大的技术不确定性——通知监听属敏感权限，国产 ROM 常需手动加入白名单，且不同 ROM 的 `StatusBarNotification` 字段可用性差异大。

---

### 4. 提醒 —— **未开始**（零实现；见 §0.2）

**代码/测试证据**：`AlarmManager` 等系统 API 零匹配；Manifest 无组件；`profile_page.dart:423-430` 明确"所有提醒都不会真正触发，随项目八交付"。无相关测试（无可测实现）。

**剩余工作**：从零建调度层——精确闹钟权限（Android 12+ `SCHEDULE_EXACT_ALARM`）、通知渠道、多提醒、开机恢复（`RECEIVE_BOOT_COMPLETED`）、通知栏快捷操作；并与 `ArrangementStore` 的时间变更/完成/删除/撤销做一致性联动。

**依赖**：物理真机；项目八；与 calendar/tasks 的写事件对接。

**预计工作量**：基础提醒端到端 **6–9 人日**，真机验证（前台/后台/开机/低内存/厂商 ROM）**3–4 人日**。

**风险**：**最高**。既是新模块又强依赖真机；国产 ROM 的后台限制与开机广播差异是主要坑。若工期不足，这是最早该拆出来延期的候选。

---

### 5. 规则识别 —— **已完成**（在"本地关键词规则"范围内）；文案有误导风险

**代码/测试证据**

- `arrangement_classifier.dart` 纯规则：三类关键词表 + 强度打分（决定性 3 / 可决定 2 / 解释 1 / 名词 0）；`highConfidence = 0.8`；判不了就 `type = null`（**不兜底成任务**）；来源字段只写 `contextNote` 不参与判定；时间全交给 `due_parser.dart`（本地正则）；耗时靠 `parseDuration` 正则，认不出留空不补默认。
- AI 助手回复来自 `ai_mock_data.dart:43`「本地模型尚未加载，下面的回复由预设规则生成」；`ai_model_status_card.dart:56-67` 状态固定「未接入」/「未加载本地模型」/「预设规则 · 演示」。
- 测试：`ai_takeover_classifier_test.dart`、`quick_add_type_recognition_test.dart`、`ai_takeover_auto_test.dart`(181)、`ai_takeover_confirm_test.dart`(314)、`ai_takeover_gate_test.dart`。

**局限（必须保留）**

- 同义说法覆盖不全：`README.md:774-775` 的例子「周四一起去看看」既不命中"约饭"也不命中"活动"→ 判不了。
- 时间与耗时只覆盖常见中文说法，认不出留空需手选。
- 一条消息最多生成一条安排，无"一拆多"（`README.md:777-778`）。
- AI 接管设置只在本会话有效，重启回「关闭 · 先确认」（`README.md:776`）。
- 全自动一次转 6 条的"一对一"**未逐条验证**（见 §3）。

**哪些界面文案可能让用户误以为已接入真正 AI（重点）**

| 位置 | 文案/形态 | 误导机制 | 建议 |
|---|---|---|---|
| `ai_takeover_sheet.dart` / 详情页 | 「置信度 92%」等**精确到个位的百分比** | `confidence` 其实是 4 个硬编码常量（0.85/0.92/0.45/0.2），精确数字 strongly 暗示模型输出 | 显示「高置信度 / 无法判断」档位，或加注"规则匹配度（非模型概率）" |
| 全局命名 | 「AI 助手」「AI 接管」「AI 判断」 | 名称 + 图标 + 结构化卡片回复，整体形态像智能对话 | 至少在**首次进入**的显著位置统一写"本地演示规则，不是模型推理" |
| `ai_response_card.dart:257/326` | 「冲突检测与自动排期属于后续项目，这里只做提示」 | 卡片形态像已具备智能排期能力，靠小字否认 | 把"未实现"提到卡片标题层，不放在底部说明 |
| `profile_page.dart:485-487` | 帮助里把「AI 助手建议转安排」列进"真的能用" | 与"演示规则"并列时未逐项标注，容易被读成模型能力 | 该项后补「（本地规则）」 |

> 说明： codebase 里**没有发现明确谎称"已接入 AI 模型"的文案**——AI 模型状态卡、AI 接管说明面板、设置页边界卡都写得很清楚。误导主要来自**命名 + 精确置信度数字 + 结构化回复形态**，属于"观感误导"而非"虚假声明"。

**剩余工作**：统一"规则识别"措辞、把置信度改档位、帮助页逐项标注。**依赖**：无。**工作量**：**0.5 人日**。**风险**：低（但会影响用户对产品能力的判断，建议本月就改）。

---

### 6. 本地数据 —— **部分完成**（实现真实；真机/断电/TEE 未验）

**代码/测试证据**

- 保存：SQLCipher 整体加密（`app_database.dart:25,105-169` `SqlCipherOpenDatabaseOptions`），口令来自 Keystore（`database_key_manager.dart:49`，`app_bootstrap.dart:92-97`）；打不开只报错不删库（:321-362）。
- 写入语义：write-through（R1 修复，提交 `cd0804e`）——事务提交后才返回成功、才更新内存；失败抛 `LocalWriteException` 并恢复原状态。原 write-behind 在 69 次强杀中 ≤0.25 s 丢 20/20，已修。
- 加密：附件 AES-GCM 流式（256KB 分块，`AttachmentCipherBridge.kt`），密文格式跨版本兼容；v2.9.3 写的 19 MB 密文在 v2.9.4 覆盖安装后仍可读。
- 重启读取：模拟器上 `am force-stop` 后附件张数/清单状态保留；v2.9.1→v2.9.2 覆盖安装 sidecar 1→2、库 81920→90112 字节、自动备份原库、清单仍 17 项。
- 测试：`write_through_contract_test.dart`(7)、`write_failure_ui_test.dart`(2)、`db_schema_test.dart`(10)、`db_migration_test.dart`(7)、`attachment_storage_test.dart`(33)、`attachment_orphan_db_test.dart`(14)、`attachment_cipher_device_test.dart`（设备 8 条）。
- 完全离线：正式包无 `INTERNET` 权限；`allowBackup="false"`。

**仍未完成的真机验证（全部保留）**

| 项 | 状态 |
|---|---|
| 物理真机（任何机型） | **未测**，所有数据来自 emulator-5554 |
| TEE / StrongBox 是否真启用 | **未验证**，模拟器 Keystore 通常软件实现 |
| 指纹/生物锁变更后的密钥行为 | **未验证** |
| 低内存杀进程 | **未验证**；P4b 的"低内存下复制 20 MiB"也未测 |
| 断电 / 拔电 | **未验证**；`am force-stop` ≠ 断电，DELETE journal + `synchronous=FULL` 只能推出"commit 前调用 fsync"，推不出介质持久 |
| 真实备份通道 / 换机迁移 | **未验证**；设计上已关闭系统备份 |
| 低端机首启耗时 / release 真机性能 | **未验证**；P4b 所有耗时只代表这台模拟器，波动达 4–5 倍，无受控对照，不下性能结论 |
| 250 ms 强杀节拍 | **未执行** |
| 勾选复验 | 只做 33 次，任务要求 100 次（缺口保留） |
| 全自动"一对一"逐条核对 | **未验证**（见 §3） |

**剩余工作**：拿到真机后按上表逐项跑，形成 R1 收尾记录；R1 **不宣布全面关闭**，项目二**不标记全部完成**。

**依赖**：物理真机（含至少一台低端机更好）、root 或 run-as 以读私有目录。

**预计工作量**：真机验证与记录 **3–4 人日**；低内存/断电场景构造 **2–3 人日**。

**风险**：**高**。这是"条件通过"未关闭的核心原因；真机若暴露 Keystore/低端机问题，可能反向要求改数据层。

---

### 7. 需要修复的具体问题（小结，按优先级）

| # | 问题 | 类型 | 证据 | 是否本月做 |
|---|---|---|---|---|
| 1 | `settings_pages.dart:158-159` 仍写「未实现：…图片附件加密」 | **过时文案**（P4a/P4b 已做完） | 与 `attachment_section.dart:18` / 交付文档冲突 | 做（0.1 人日） |
| 2 | `profile_page.dart:489` 帮助里仍把「图片附件加密与清理」列进"还没有的" | **过时文案** | 同上 | 做（0.1 人日） |
| 3 | 旧 `TaskDetailPage` 可达但无附件区 | 一致性缺口 | `app_navigation.dart:39`、`ai_assistant_page.dart:298` | 做（0.5 人日） |
| 4 | `quick_add_fab.dart:130-138` 撤销未 `await` | 潜在丢写 | 与 write-through 契约不一致 | 做（0.5 人日） |
| 5 | 置信度精确百分比 + "AI"命名形态 | 观感误导 | `arrangement_classifier.dart:124-136` | 做（0.5 人日） |
| 6 | 跨日期拖动无支持 | 已知限制 | `timeline_board.dart:180-193` | 延期 |
| 7 | 长按拖动无无障碍入口 | 已知限制 | `README.md:797-799` | 延期（除非有真机+时间） |
| 8 | "启动专注" comingSoon | 占位 | `arrangement_detail_page.dart:349-358` | 延期或删入口 |

---

## 二、四周排期（一个月内部测试版）

> **前提**：第 1 周内拿到至少一台物理 Android 真机。若真机不到位，第 2–3 周的真机项目整体顺延，不得用模拟器数据冒充验收。

### 第 1 周：文案收口 + 真机基线 + R1 收尾验证

**交付**
1. 修复 §7 的 #1–#5（两处过时文案、旧详情页入口、撤销未 await、置信度措辞）——一个小版本，附 analyze/test 全绿。
2. 真机装 `v2.9.6` 内部包，建立**真机基线**：首启、三类安排 CRUD + 附件、三视图、消息手动录入、原文来源展示、三端一致性。
3. 真机逐项记录：TEE/StrongBox、指纹变更、低内存杀进程、备份通道、低端机首启耗时；断电场景单独标注（若无法安全实施则记"未验证"）。
4. 补 R1 剩余写路径的界面确认强杀：改日期/时间、回收站撤销、消息转清单、AI 接管确认；勾选补到 100 次。

**验收**：真机基线清单逐条打勾或标"未验证"；R1 收尾记录；新旧文案截图对比（确认帮助页不再说"图片附件未实现"）。

**必须用真机**：✅ 全部（本周就是真机基线周）。模拟器数据不得充当验收。

---

### 第 2 周：通知监听（项目五核心）— 真实实现

**交付**
1. 原生 `NotificationListenerService` + Manifest 声明 + 权限引导页（含国产 ROM 白名单提示）。
2. 原文/来源解析：从 `StatusBarNotification` 提取 `extras` 的标题/正文/包名/时间，写入 `arrangements` 表现有 `original_text` + 四来源字段（**扩 `MessageSource` / `MessageSourceType` 时用穷尽 switch，编译器会拦漏改**）。
3. 转清单链路复用现有 `convert()`，防重复复用 message_id 幂等 + 唯一索引（**不重做**）。
4. 真机验证：授权→收到真实通知→进收集箱→原文/来源正确→转清单→去重→重启保留。至少覆盖微信 + 一条系统通知；记录 ROM 差异。

**验收**：真机上"真实通知→收集箱→转清单"端到端截图与 tsv；明确记录哪些机型/ROM 通过、哪些需手动白名单。

**必须用真机**：✅ 是。通知监听在模拟器上没有真实第三方通知可验，必须真机。

**风险**：高。若 ROM 适配成本超预期，本周只交付"能授权 + 能收一条通知"，相似度去重等延后。

---

### 第 3 周：基础提醒（项目八核心）— 真实实现

**交付**
1. 调度层：精确闹钟权限申请 + `AlarmManager` + 通知渠道 + 多提醒 + 开机恢复 receiver。
2. 与 `ArrangementStore` 联动：时间变更 → 重排；完成/删除 → 取消；撤销 → 恢复；重启 → 按库状态重建闹钟。
3. 真机验证：前台触发、后台触发、锁屏触发、开机后恢复、改时间后按新时间触发、完成后不再触发、删除后不再触发、低内存被杀后闹钟是否保留。

**验收**：真机截图/录屏 + 触发时间记录；明确记录 ROM 后台限制导致的失败机型。

**必须用真机**：✅ 是。提醒必须在物理真机上验证前台/后台/开机/低内存四种状态；模拟器不能证明"手机上真的会响"。

**风险**：最高。若第 3 周前半进度受阻，立即启用 §2.3 的延期预案，保证第 4 周还有联调时间。

---

### 第 4 周：端到端联调 + 回归 + 内部测试版收口

**交付**
1. 端到端场景（真机）：通知→收集箱→规则识别→人工确认→清单→日历三视图→到点提醒→完成。保留人工确认环节（项目六、七完整开发暂缓）。
2. 全量回归：`analyze` + 全量测试 + 真机冒烟；重建内部 APK，记录版本/哈希/签名。
3. 更新验收记录：把本周新验证项标记为完成；**继续保留真机未覆盖项、低内存、断电、真实设备异常路径的未验证记录**；项目二仍不标记全部完成。

**验收**：端到端脚本/截图；全绿测试报告；新 APK 哈希；一页纸"已验证 / 未验证"清单。

**必须用真机**：✅ 端到端全链路必须在真机跑。

---

### 2.1 工期不足时优先延期的非主干功能（按此顺序）

1. **相似度去重**（标题相似也算重复）——当前 ID 幂等已够内部测试用。
2. **跨日期拖动**（日历）——用详情页改日期替代。
3. **长按拖动的无障碍入口**——TalkBack 用户暂用详情页时间控件。
4. **"启动专注"入口**——comingSoon，建议直接删除入口而非补实现。
5. **附件缩略图原生化优化**（13 秒通道拷贝）、**多选图片**——性能与便利，非主干。
6. **AI 助手四条预设指令的"智能化"升级**、自动排期——项目六、七完整开发暂缓，不碰。
7. **偏好记忆 / 语音输入 / 数据导出**——保持"暂不可用"，不新增。

> **不能延期的**：通知监听与提醒的**最小可用版**（这是本月目标的主干）、§7 #1–#5 的文案修复（成本极低且影响信任）、真机验证本身。

### 2.2 需要修复 vs 无需重做

**需要修复**：§7 #1–#5（两处过时文案、旧 `TaskDetailPage` 入口、撤销未 await、置信度措辞）；P4b 异常路径在真机上的补验；通知监听与提醒从零实现。

**无需重做**（现有实现可直接复用）：
- `ArrangementStore` 单一数据源 + write-through 落库 —— **不重构**。
- 三类清单 CRUD / 撤销 / 回收站 —— **不重做**，只补真机验证。
- 日历三视图 / 长按拖动 / 冲突先问后写 / 三端同步 —— **不重做**。
- 消息手动录入 / 原文与来源落库 / 详情页展示 / `convert()` 转换与 ID 幂等 —— **不重做**，通知监听只加"入口"，复用同一条链路。
- P4a/P4b 附件加密与界面 —— **不重做**，只补真机与异常路径。
- 规则识别 + 人工确认（项目七暂缓）—— **保留**，只改措辞与置信度展示，不接模型。

---

## 三、停止点

盘点与排期到此提交。**未开始任何新模块开发**，等待确认后再按第 1 周启动。

> 保留的未验证记录（不得在后续汇报中抹去）：物理真机、低内存、断电、真实设备异常路径；TEE/StrongBox、指纹变更、备份通道、低端机首启耗时；全自动"一对一"逐条核对；勾选 33/100；250 ms 节拍；P4b 的五类真机异常路径。**R1 不宣布全面关闭，项目二不标记全部完成。**
