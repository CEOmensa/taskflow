# 项目二实施记录（P0–P3）

> 版本：V2.8.0 内部验收版 ｜ 范围：数据模型、Repository 接口、SQLite、SQLCipher、Android Keystore
> 完成日期：2026-11-22 ｜ 对应需求：本地数据库与隐私安全系统（第一至四、六至九章）
> **未包含**：图片附件加密与清理（P4）、完整异常恢复（P6）、真机性能与升级验收（P7）。见文末「未完成部分」。
>
> **验收状态：条件通过**（2026-11-22）。P0–P3 在代码结构与模拟器运行时成立；
> **不等于项目二完成，不可作为正式发布版**。三项未完成：write-behind 丢写风险（R1）、
> 物理真机验证、P4/P6/P7。正式口径与风险登记见
> [`docs/v2.8_acceptance_record.md`](v2.8_acceptance_record.md)。

---

## 一、这一轮到底改了什么

一句话：**把 `ArrangementStore` 的内存清单换成了加密数据库，页面一行没改。**

| 层 | 之前（V2.7） | 现在（V2.8-dev） |
|---|---|---|
| 页面 | 读 `ArrangementStore` | **不变** |
| 数据源 | 单例 + `List<Arrangement>` | 单例 + 同款 `List`（内存镜像）+ 加密库 |
| 持久化 | 无，退出即重置 | SQLCipher 加密库 + 版本化迁移 |
| 密钥 | 无 | Android Keystore 包裹的随机密钥 |
| 图片附件 | 无 | 表已建，**加密未接**（P4） |

页面不改是这一轮最重要的成果：`confirmedArrangements`、`pendingMessages`、`recycled`
这些查询口径一行没动，588 条既有测试全绿，说明"换底座没换行为"。

---

## 二、分层

```
UI（清单 / 概览 / 日历 / 消息 / 回收站，未改动）
        ↓
ArrangementStore（唯一可写数据源，公开 API 不变）
        ↓ 内存镜像 + 顺序写队列（write-behind）
Repository 接口（Arrangement / Message / Attachment / Settings / OperationLog）
        ↓
SQLite 实现（DAO + 事务作用域）
        ↓
AppDatabase（打开 / 备份 / 迁移 / 错误分类）
        ↓
SQLCipher 加密文件 + Android Keystore 密钥
```

### 新增文件

| 文件 | 职责 |
|---|---|
| `lib/data/local/database_schema.dart` | 全部 DDL、表名、版本号 |
| `lib/data/local/migrations.dart` | 版本化迁移框架 |
| `lib/data/local/app_database.dart` | 开库、备份、错误分类、事务 |
| `lib/data/local/arrangement_mapper.dart` | `Arrangement` ↔ 行，核心字段严格解析 |
| `lib/data/local/arrangement_dao.dart` | 读写 SQL、排序、批量重排 |
| `lib/data/models/persistence_models.dart` | 附件元数据、日志、变更、设置行 |
| `lib/data/repositories/repositories.dart` | 5 个仓储接口 + `DataTransaction` |
| `lib/data/repositories/sqlite_repositories.dart` | SQLite 实现 |
| `lib/data/security/database_key_manager.dart` | 密钥生成、包裹、解包 |
| `lib/app/app_bootstrap.dart` | 启动编排（顺序有硬约束） |
| `lib/app/database_error_app.dart` | 打不开时的错误页（不删库） |
| `android/.../KeystoreBridge.kt` | Keystore 原生侧 |
| `test/db_schema_test.dart` | 结构、往返、唯一索引、事务 |
| `test/db_migration_test.dart` | 迁移机制 |
| `test/arrangement_store_persistence_test.dart` | 「操作 → 关库 → 重开」真持久化 |

---

## 三、表结构

### arrangements（安排 + 消息，同一张表）

一条消息和它生成的安排是**同一行**，靠 `message_id` 是否为空区分。
这是刻意保留项目一的核心不变量：「消息-安排关联丢失」在结构上不可能发生。

关键列：

| 列 | 说明 |
|---|---|
| `message_state` | `pending / processed / recycle`，**独立轴** |
| `arrangement_state` | `none / active / deleted`，**独立轴** |
| `is_ai_suggested` | 未确认的 AI 建议，**独立的第三个标记** |
| `message_id` | 唯一索引（部分索引，允许多个 NULL） |
| `origin_*` 四列 + `origin_present` | 来源应用/类型/群名/发送人 |
| `sort_index` | 显示顺序（REAL） |
| `created_at` / `updated_at` / `data_version` | 创建、修改、写入次数 |

### 其余表

- `attachments`：附件元数据（路径、大小、MIME、SHA-256、nonce、密文版本）
- `app_settings`：键值设置
- `operation_logs`：`entity_type / entity_id / action / detail / created_at`
- `schema_metadata`：`install_id / created_at / schema_version / seed_version`

### 与需求建议的两处偏差（有理由，不是遗漏）

**1. 没有独立的 `message_sources` 表。**
来源四件套内联在 `arrangements` 里。理由是消息与来源是 1:1，独立表只会多一次 join，
并引入"消息改了来源没改"的一致性风险——项目一修过的正是这类双份数据问题。
如果将来要"按群名查所有消息"，加一个 `origin_group_name` 索引即可，不必拆表。

**2. 没有单独的 `ai_suggestions` 表。**
项目一的 AI 结果就是"建议的安排字段 + `is_ai_suggested`"，没有独立正文。
持久化后这个语义完整保留。若项目七需要保存原始识别快照（置信度、候选列表），
再加 `ai_payload_json` 列并出一个 v2 迁移，不影响现有数据。

---

## 四、密钥与加密

```
首次安装
  随机 32 字节 ──► hex(64) ──► 作为 SQLCipher 口令
       │
       └─ Keystore AES-256-GCM 包裹 ──► taskflow.dbkey（私有目录，只有密文）

每次启动
  taskflow.dbkey ──► Keystore 解包 ──► 口令（只在内存） ──► 打开 SQLCipher 库
```

### 硬约束（代码里守着）

| 约束 | 落点 |
|---|---|
| 明文密钥不落盘 | 只写包裹后的密文；不写 SharedPreferences、不写日志 |
| Keystore 密钥不可导出 | `AndroidKeyStore` + `getEncoded() = null` |
| `unwrap` 绝不自动建新密钥 | `KeystoreBridge.getExistingKey()` 缺失即抛错 |
| 打不开不删库 | `AppDatabase` 失败分支只返回错误，不调用 `deleteDatabase` |
| 密钥文件原子写入 | 先写 `.tmp` 再 `rename` |
| 升级前自动备份 | 打开前复制原文件，保留最近 3 份 |

### 为什么关掉系统备份

`AndroidManifest.xml` 里 `allowBackup="false"`。
Keystore 条目不参与 Auto Backup / 换机迁移，备份出去的加密库到新设备上永远解不开。
恢复回来只会得到一个"打不开的数据库"，比没有备份更糟。

---

## 五、关键决策与代价（必须知道）

### 1. write-behind：内存立刻生效，落库排队

页面 API 是同步的（`toggle()` 返回 `bool`），改成异步要重写 20 个页面和 335 条测试。
所以写操作**先改内存并通知界面**，再排进串行队列落库。

- 好处：页面零改动，操作零延迟；
- 代价：**进程被系统杀掉的一瞬间，队列里最后几条写可能没落盘**。
- 缓解：每次写都是独立事务（不攒批），正常操作下队列基本为空；
  应用进后台/退出时 `flush()` 排空。

这是本轮最大的技术债，已在代码注释里写明。若将来要求"点完必须已落盘"，
需要把 UI 侧改成 `await`，那是一次页面级重构。

> **验收判定（2026-11-22）：风险待处理，不是已完成项。**
> 风险登记为 **R1（高）**。生命周期回调里的 `flush()` 是 `unawaited` 的，
> 系统在它完成前杀进程即丢写；「强行停止」也不能保证走完回调。
> 后续顺序：先真机复现、量化窗口，再决定是页面级改 `await`（彻底）
> 还是只对破坏性操作改 `await`（折中）。详见验收记录第五节。

### 2. `sort_index` 结构性变更后全量重排

新建、删除、撤销删除之后重写整表顺序（几百行，异步队列里约几毫秒）。
选它而不是"差值插空"，是因为插空逻辑分散在每次插入里，一旦算错就是
"顺序慢慢变得莫名其妙"，排查成本远高于重排。

### 3. 时间存 ISO-8601 文本，不存时间戳

个人日程表达的是**本地钟点**（"周三 15:00 的课"），不是绝对时刻。
存 epoch 毫秒会在换时区后变成 14:00 或 16:00。ISO 文本同时支持字典序排序。

### 4. 核心字段解析失败就报错，不猜默认值

`message_state` / `arrangement_state` / `arrangement_type` 读到不认识的值，
抛 `DataCorruptionFailure` 并进入错误页。猜一个默认值等于把"在回收站"读成"已处理"，
用户会发现删掉的消息自己回来了。兼容字段（`legacy_*`）相反：解析不了落默认值。

### 5. 打开失败不区分"密钥错"和"文件坏"

SQLCipher 对这两种情况都报 `file is not a database`。硬要区分只能反复试错，
而试错意味着用错误密钥反复打开用户的库。统一提示"密钥不匹配或文件已损坏"，
并保证原文件保留、自动备份路径可见。

---

## 六、测试

| 项目 | 结果 |
|---|---|
| 全量 `flutter test` | **612 条通过**（588 条原有 + 24 条新增） |
| 静态分析 `flutter analyze` | 0 issue |
| 既有行为回归 | 清单 / 概览 / 日历 / 消息 / 回收站 / AI 接管全绿 |

新增测试覆盖：

- 空库建表、元信息、外键开启；
- 演示种子写入后**逐字段**读回一致（ID / 三轴 / 类型 / 时间 / 顺序 / 来源）；
- 同一 `messageId` 无法插入第二行（唯一索引兜底）；
- 更新不覆盖 `created_at`，`data_version` 递增；
- 事务中途失败时两条写入都不生效；
- 迁移：逐版执行 / 缺脚本报错 / 重复执行不重复改表 / 降级拒绝；
- **关库重开**后：完成状态、新建顺序、消息-安排关联、回收站、永久删除保留安排、清空演示数据、AI 建议确认。

### 测试环境的两个坑（下次直接照着做）

1. 系统代理会拦住 `flutter_tester` 的本地 WebSocket，报
   `Invalid WebSocket upgrade request`。跑测试前 `unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY`。
2. 全量测试默认并发会让 Dart VM 在 16G 机器上崩溃（`Dart_DetectNullSafety` dump）。
   用 `flutter test --concurrency=2`。

---

## 七、设备验证记录

模拟器（Android 14 / API 34，AVD `tf_test`）实测 16 项，全部通过。明细见
[`docs/project2_device_check.md`](project2_device_check.md)，这里只列结论：

| 项 | 结果 |
|---|---|
| 数据库文件头是随机字节（非 `SQLite format 3`） | ✅ |
| 宿主 `python sqlite3` 打开 → `file is not a database` | ✅ |
| 全文扫不到表名与中文原文（82275 字节） | ✅ |
| `taskflow.dbkey` 只有 IV+密文+Tag，无明文口令 | ✅ |
| 勾选任务后库指纹 `9f33d6…` → `d1e146…`（写入真落盘） | ✅ |
| `force-stop` 重开：已逾期 2 → 1，状态保留 | ✅ |
| 替换密钥密文 → 错误页「系统安全密钥已失效」，库指纹不变 | ✅ |
| 覆写前 40 KB → 错误页「密钥不匹配或文件已损坏」，文件未重建 | ✅ |
| 推回原密文 → 主界面正常，数据一致 | ✅ |
| 卸载重装 → 新密钥 `ccc3b1…` + 新库 `f0c9e7…`，演示数据重灌 | ✅ |
| `logcat` 无密钥、无原文、无群名 | ✅ |

模拟器给不了结论的部分（真机 TEE、指纹变更、系统备份通道、低内存杀进程、
低端机首启耗时）已在设备验证文档里列成自查清单。

---

## 八、未完成部分（下一轮）

| 项 | 状态 | 说明 |
|---|---|---|
| **write-behind 即时落盘** | **未做（R1，高）** | 关键写操作仍是"先内存后排队"；丢写窗口未消除 |
| **物理真机验证** | **未做（R2）** | TEE/StrongBox、指纹变更、低内存杀进程、真实备份通道、低端机首启 |
| P4 图片附件加密 | 未做 | 表已建；AES-GCM、nonce、孤儿文件清理待接 |
| P5 Store 全量切换 | 已完成 | 本轮已把 Store 接到仓储，含种子与清理 |
| P6 异常恢复 | 部分 | 已有错误页与备份；"恢复备份"入口待做 |
| P7 性能 / 升级实测 | 未做 | 需要真实 v2 迁移才有意义；当前只有 v1 |
| P8 文档 / APK | 本文 + APK | |
| 数据库密钥轮换 | 未做 | 需求未要求；做的话需要 `PRAGMA rekey` 全库重写 |
| 用户自定义应用密码 | 未做 | 需求提到"未来支持"，接入时必须 PBKDF2/Argon2 派生，不能直接用密码当口令 |
