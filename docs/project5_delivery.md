# 项目五交付说明：Android 系统通知监听与消息收集

- 版本：`2.16.0+40`
- 阶段：项目五（只做这一项，完成后停止）
- 主题：把 Android 系统**实际展示出来**的通知收进「待处理」，由用户确认后转成考试 / 任务 / 个人安排

一句话边界：

> **TaskFlow 只能读取 Android 系统提供的通知内容，不能读取微信、QQ 等应用内部的完整聊天记录。**

这句话同时出现在应用内三个位置（通知设置页页首、消息详情页「接收方式」下方、帮助与已知限制），
不是只写在文档里。

---

## 一、项目五差异清单

### 1.1 新增文件

| 文件 | 职责 | 为什么必须单独存在 |
| --- | --- | --- |
| `android/app/src/main/kotlin/cn/edu/cumt/taskflow/TaskFlowNotificationListenerService.kt` | `NotificationListenerService` 子类，四个回调的薄壳 | 系统只认这个类名 + `<intent-filter>`，它必须存在且**不能胖**——回调在主线程 |
| `android/app/src/main/kotlin/cn/edu/cumt/taskflow/NotificationSpool.kt` | 白名单过滤、字段提取、MessagingStyle 解析、AES-GCM 加密落盘、有界队列、连接状态与计数 | 通知到达时 Flutter 引擎可能不在，必须有一块不依赖 Dart 的落地代码 |
| `android/app/src/main/kotlin/cn/edu/cumt/taskflow/NotificationBridge.kt` | MethodChannel `cn.edu.cumt.taskflow/notification-listener` 的 7 个方法 | 授权状态、来源白名单、drain、主动同步都从这里过 |
| `lib/data/notifications/captured_notification.dart` | 原生 JSON → `CapturedNotification` / `CapturedMessageLine` | 解析层的第一道门：字段类型不对就当没有，不抛异常 |
| `lib/data/notifications/notification_gateway.dart` | `NotificationListenerGateway` 抽象 + 平台实现，四档授权状态 | 抽象出来才能在没有 Android 的测试环境里跑界面与流程测试 |
| `lib/data/notifications/notification_source_catalog.dart` | 来源候选目录、包名 → 应用名映射 | 「应用名」不能靠猜，只能靠内置名或系统 label |
| `lib/data/notifications/notification_ingest.dart` | 指纹、消息 id、去重、入库、报告分档 | 全部判断逻辑集中在这里，**可测** |
| `lib/data/models/notification_receipt.dart` | 去重回执模型 | 与 `Arrangement` 分开：回执只存指纹，不存正文 |
| `lib/features/notifications/presentation/notification_settings_page.dart` | 通知设置页（边界说明 / 状态 / 来源开关 / 手动加包名 / 同步当前通知） | 授权与来源选择必须有明确入口，不能藏在系统设置里 |
| `test/support/fake_notification_gateway.dart` | 假网关 + 内存回执仓库 + 通知工厂 | 测试替身 |
| `test/notification_project5_test.dart` | 35 项：授权、解析、去重、入库、同步 | 需求第十节 22 项的主体 |
| `test/notification_native_config_test.dart` | 13 项：Manifest / 服务 / 通道 / 日志脱敏 | 原生配置错了，Dart 测试全绿也没意义 |
| `test/notification_ui_test.dart` | 25 项：四档状态、来源开关、提示条、详情、深色小屏放大字体 | 界面必须显示**真实**状态 |
| `docs/notification_full_history_report.md` | 完整聊天读取可行性报告 | 需求第十一节 |
| `docs/project5_delivery.md` | 本文档 | 需求第十二节 |

### 1.2 修改文件

| 文件 | 改了什么 | 影响 |
| --- | --- | --- |
| `android/app/src/main/AndroidManifest.xml` | 注册服务 + `<queries>` 7 个包 | 不注册则永远收不到回调 |
| `android/.../MainActivity.kt` | 注册 / 解绑 `NotificationBridge` | 通道挂到当前引擎 |
| `lib/shared/models/message_origin.dart` | `MessageSource` +5 值；`MessageOrigin.appName` | 钉钉 / 飞书 / 学习通等不再都算「其他应用」 |
| `lib/shared/models/arrangement.dart` | 新增 `CaptureChannel`（手动 / 系统通知） | 详情页能说清这条消息怎么来的 |
| `lib/data/local/database_schema.dart` | schema v5：`origin_app_name`、`capture_channel`、新表 `notification_receipts` | 应用名与接收方式要持久化；去重需要回执表 |
| `lib/data/local/migrations.dart` | `_migrateToV5`（`PRAGMA table_info` + `ALTER TABLE`，可重复执行） | v4 用户升级不丢数据 |
| `lib/data/local/arrangement_mapper.dart` | 两列往返 | — |
| `lib/data/repositories/repositories.dart` / `sqlite_repositories.dart` | `NotificationReceiptRepository` + SQLite 实现 | 回执读写 |
| `lib/shared/data/arrangement_store.dart` | `insertMessage(..., captureChannel)` | 入库时带上接收方式 |
| `lib/app/app_bootstrap.dart` | 组装 `notificationIngest`，启动 / 回前台时 `pull()` | 打开应用就把队列取走 |
| `lib/navigation/*` | `AppRoutes.notificationSettings` | 路由 |
| `lib/features/profile/presentation/profile_page.dart` | 「通知监听」由占位改为真实入口；帮助文案改写 | 不再自称「未实现」 |
| `lib/features/inbox/presentation/inbox_page.dart` | 按需出现的一条通知提示 | 权限没开时告诉用户，但不反复弹窗 |
| `lib/features/inbox/presentation/widgets/inbox_message_card.dart` | 新来源图标 | — |
| `lib/features/inbox/presentation/widgets/message_detail_sheet.dart` | 「接收方式 / 通知标题 / 免责说明」 | 用户要能看见边界 |
| `lib/features/inbox/presentation/import_message_page.dart` | 手动录入不提供「其他应用」 | 那个值只由包名映射产生 |
| `lib/design_system/components/message_origin_view.dart` | 来源未知文案 | 不再说「未接入通知监听」 |
| `lib/features/ai_takeover/data/ai_takeover_store.dart` | 边界文案：会处理**已进入消息列表**的内容 | 避免与「不读通知」自相矛盾 |
| `lib/features/profile/presentation/settings_pages.dart` | 关于页 / 帮助页改写 | — |
| `PRD.md`、`README.md`、`pubspec.yaml`、`app_config.dart` | 范围、版本 | — |
| `test/db_schema_test.dart` | 五张表 → 六张表 | — |

---

### 1.3 走查中修掉的缺陷（4 个）

模拟器走查不是「点一遍截图交差」——前两轮各发现了真问题：

| # | 现象 | 根因 | 修法 |
| --- | --- | --- | --- |
| 1 | 编译直接失败：`Unresolved reference: KeyProperties` / `KeyGenParameterSpec` | `NotificationSpool.kt` 少了两个 `android.security.keystore.*` import。**原生代码此前从未被编译过**，只读源码的测试发现不了 | 补 import，`flutter build apk` 通过 |
| 2 | 卡片上写「Shell」，详情里「来源应用」写「其他应用」 | 详情块用了 `origin.app?.label`（枚举标签），不是 `origin.appLabel`（优先包名映射出的应用名） | 改用 `appLabel` + 回归测试 `详情里的「来源应用」显示包名映射出的应用名` |
| 3 | MessagingStyle 通知的群名与发送人全是「未知」 | 去 extras 找 `android.messagingStyle` 这个 Parcelable，而系统跨进程时不传它 | 改读 `EXTRA_TEMPLATE` / `EXTRA_CONVERSATION_TITLE` / `EXTRA_MESSAGES`（见 5.2） |
| 4 | 手动加的来源一关就从列表消失，想再打开只能重新背包名 | 来源列表 = 内置清单 + 已勾选包名，关掉就不在「已勾选」里 | 页面记住本次加过的包名（只在本次停留有效；重启后不留「用过的应用」清单）+ 测试 |

第 1 条值得单独说：Dart 侧当时 920 项测试全绿、`flutter analyze` 无问题，
但 APK 根本编译不出来。**测试能证明逻辑对，证明不了工程能构建。**

## 二、NotificationListenerService 实现说明

### 2.1 四个回调

```kotlin
class TaskFlowNotificationListenerService : NotificationListenerService() {
    override fun onListenerConnected()    { NotificationSpool.markConnected(this) }
    override fun onListenerDisconnected() { NotificationSpool.markDisconnected(this) }
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        NotificationSpool.enqueue(sbn)
    }
    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        super.onNotificationRemoved(sbn)   // 刻意空实现
    }
}
```

`onNotificationRemoved` **不删消息**：用户把通知划掉，不等于这条消息没发生过。
需求第九节明确写了「不得因服务断开删除已保存消息」，划掉通知同理。

### 2.2 为什么服务里没有 SQLite

数据库是 SQLCipher 加密的，口令由 Keystore 包裹后由 **Dart 侧**取出再打开。
通知到达时 Flutter 引擎完全可能不存在（用户退出应用后系统照样投递通知）。
所以「通知服务不得直接操作 SQLite」这条规则不是靠自觉，而是**物理上做不到**：

```
通知到达（主线程，几十微秒）
  → 读包名 / key / 时间 / 是否常驻 / 是否分组摘要
  → 白名单不在？直接丢
  → 入单线程队列（其余全部后台）
      → 提取系统给的字段（title / text / bigText / textLines / MessagingStyle）
      → AES-256-GCM 加密，Base64 后按行追加到 filesDir/notification_spool/spool.bin

Dart 侧起来（启动 / 回前台 / 打开消息页 / 点「同步当前通知」）
  → MethodChannel drain 取走全部条目
  → 解析、去重、经 ArrangementStore 落库
  → 原生侧删掉 spool 文件
```

### 2.3 spool 加密

- 算法：`AES/GCM/NoPadding`，128 位 tag，12 字节随机 IV，逐条独立加密。
- 密钥：Android Keystore 里的 `taskflow.notification.spool.v1`，**与数据库包裹密钥 `taskflow.db.key.v1` 分开**。
  两者生命周期不同，混用会让「库打不开」和「队列读不出」互相牵连。
- Keystore 不可用时：**丢弃并计数（`keystore_unavailable`）**，绝不降级成明文。
  宁可少一条通知，也不留一份明文正文在磁盘上。
- 解不开的行：丢弃并计 `corrupt_entry`，不当成空正文写进消息列表。
- 只有完整读完才删文件；中途读失败保留文件，下次继续读（Dart 侧有去重表，不会产生重复）。

### 2.4 三道有界闸

| 闸 | 常量 | 值 | 拦下后 |
| --- | --- | --- | --- |
| 并发排队 | `MAX_IN_FLIGHT` | 64 | `queue_full` |
| 单条大小 | `MAX_LINE_BYTES` | 24 KiB | `line_too_large`（**不截断**——截断的正文比没有更糟） |
| 文件总量 | `MAX_SPOOL_BYTES` | 1 MiB | `spool_full` |

拦下只累加丢弃计数，不改界面、不弹窗。界面上「已丢弃 N 条」是唯一出口。

### 2.5 线程与主线程

- `enqueue` 在通知回调（主线程）里只做几次字段读 + 一次入队，立即返回；
- 提取、加密、写盘全在单线程 `ExecutorService` 上，顺序与到达顺序一致；
- `drain` 的 IO 也在该执行器上，结果 post 回主线程。

解析（`notification_ingest.dart`）在 Dart 的异步链路里，`pull()` 不阻塞首帧：
`AppBootstrap` 里用 `try/catch` 包住，失败只 `debugPrint` 错误类型，不阻断启动。

### 2.6 常驻通知与分组摘要

- `sbn.isOngoing` 为真（正在播放、下载中、前台服务）→ 不算消息，直接丢；
- `FLAG_GROUP_SUMMARY` → 只是「你有 3 条新消息」的汇总，丢。
  真正的每条消息会各自再来一次，汇总收下来只会得到重复的标题。

---

## 三、Manifest 与权限说明

```xml
<service
    android:name=".TaskFlowNotificationListenerService"
    android:label="消息收集"
    android:exported="false"
    android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE">
    <intent-filter>
        <action android:name="android.service.notification.NotificationListenerService" />
    </intent-filter>
</service>
```

要点：

1. `android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE"` 必须写。
   少了它，任何应用都能 bind 这个服务，系统也会认为声明不合法。
2. `android:exported="false"`：服务只允许系统绑定。
3. `intent-filter` 的 action 必须**逐字**是 `android.service.notification.NotificationListenerService`。
4. **没有** `android.permission.INTERNET`。整个应用离线，通知内容不出设备。
5. **没有** `android.permission.POST_NOTIFICATIONS`。那是「允不允许我自己弹通知」，
   与「能不能读别人的通知」毫无关系。申请它只会让用户误以为给了读取权限。
   本应用不弹通知，申请它没有任何理由。
6. `<queries>` 显式列出 7 个候选包名（微信 / QQ / TIM / 企业微信 / 钉钉 / 飞书 / 学习通），
   **不申请 `QUERY_ALL_PACKAGES`**——一个记事应用没有理由知道用户装了什么。
7. `minSdk = 24`：`NotificationListenerService` 从 API 18 起可用，
   MessagingStyle 的 `Person` 取值在 API 28+ 走新接口、以下走旧接口（代码里两路都写了）。

`BIND_NOTIFICATION_LISTENER_SERVICE` 是**签名级系统权限**，普通应用无法自行持有；
用户是在系统设置里把本应用加入「通知使用权」白名单，由系统代为绑定。

---

## 四、来源筛选与授权流程说明

### 4.1 授权判定（四档真实状态）

授权**不是**运行时权限，没有 `checkSelfPermission` 可查。判定方式是读系统设置：

```kotlin
Settings.Secure.getString(cr, "enabled_notification_listeners")  // 冒号分隔的扁平化组件名
  → SimpleStringSplitter(':') → ComponentName.unflattenFromString
  → component.packageName == context.packageName ?
```

只比包名，不比完整类名：用户重装或改类名后组件名会变，但包名不变。

四档状态与界面文案：

| 状态 | 含义 | 界面 |
| --- | --- | --- |
| `connected` | 已授权且服务已连上 | 「收集中」 |
| `grantedNotConnected` | 已授权但服务还没连上（刚授权 / 刚重启常见） | 「已授权，等待系统连接」，**这是正常态，不是错误** |
| `revoked` | 没授权 | 「未授权」+「去系统设置开启」按钮 |
| `unsupported` | 非 Android 或通道缺失（`MissingPluginException` 降级） | 「当前环境不支持」+ 不给来源开关 |

### 4.2 来源筛选

- **默认一个都不收集**。白名单是 `SharedPreferences` 里的 `StringSet`，出厂为空集。
- 用户勾选后写入白名单；原生 `isAllowed()` 每次投递都查，未勾选直接返回（不提取、不落盘）。
- 关闭某来源后：
  - 不再收新通知（原生侧立刻生效，无需重启服务）；
  - **已保存的消息不删**；
  - 页面状态立即更新（开关置灰 + 页尾说明「已接收的消息不会被删除」）。
- 页尾明确写：关闭来源 ≠ 删除数据，要删去消息页处理（删除进回收站）。

### 4.3 授权文案（首次进入）

通知设置页页首 `_boundaryCard` 六条，逐条对应需求第四节：

1. 只读**通知栏实际展示**的内容；
2. 字段清单（应用、标题、正文、时间、群名、发送人，能拿到多少存多少）；
3. 拿不到的显示「未提供」，**不猜**；
4. 只存本机加密数据库，不联网（应用没有联网权限）；
5. **不能读微信 / QQ 等应用内部的完整聊天记录**；
6. 可随时在系统设置里关掉，关掉后不再收新通知。

### 4.4 提示节奏（不反复弹窗）

- 授权被撤销时**不弹对话框**。
- 只在两个地方出现提示：通知设置页（状态卡）、消息页（页首一条可关闭的提示条）。
- 消息页提示条只在三种情况出现：`revoked` / `grantedNotConnected` / `connected 但一个来源都没选`。
  `unsupported` 与「一切正常」时**不出现**——不打扰。
- 提示条文案都带「不开启也能手动导入」这半句，避免用户以为应用坏了。

### 4.5 不影响其他功能

通知监听是**旁路**：清单、日历、附件、AI 接管的代码一行没动其数据来源。
即使把通知使用权关掉、服务被杀、Keystore 异常，其他功能照常可用。

---

## 五、通知解析与去重策略

### 5.1 字段读取

| 目标 | 来源 | 取不到时 |
| --- | --- | --- |
| 来源包名 | `sbn.packageName` | 空包名直接丢（不可能是有效通知） |
| 接收时间 | `sbn.postTime` | **缺失则整条丢弃**，不用「现在」顶替 |
| 通知身份 | `sbn.key` | 允许为空，走内容指纹通道 |
| 标题 | `EXTRA_TITLE` | 摘要退回正文首行（>30 字截断加 `…`） |
| 正文 | `EXTRA_BIG_TEXT` → `EXTRA_TEXT` → `EXTRA_TEXT_LINES.join('\n')` → MessagingStyle 消息正文 | 全无 → 解析为空，不算错误 |
| 多行 | `EXTRA_TEXT_LINES` | 逐行保留，用 `\n` 连接，**不 trim** |
| 群名 | `MessagingStyle.conversationTitle` | 空；**不把普通标题当群名** |
| 发送人 | MessagingStyle 最后一条带 sender 的消息 | 空 |
| 类别 | `notification.category` | 空 |
| 应用名 | 包名 → 内置目录 → 系统 `ApplicationInfo.loadLabel` → 包名本身 | **绝不回退「其他应用」** |

`textOf()` 用 `value?.toString() ?: ""`，**不 trim、不折叠空白**——原文就是原文。

### 5.2 MessagingStyle

**不能**去 extras 里找 `Notification.MessagingStyle` 这个 Parcelable——它通常不存在。
系统在跨进程传递通知时会「去样式化」，落到 extras 的是平铺字段：

| extras 键 | 常量 | 内容 |
| --- | --- | --- |
| `android.template` | `EXTRA_TEMPLATE` | `"android.app.Notification$MessagingStyle"`，用来确认是这种样式 |
| `android.conversationTitle` | `EXTRA_CONVERSATION_TITLE` | 群名 / 会话名 |
| `android.messages` | `EXTRA_MESSAGES` | `Parcelable[]`，每项 Bundle：`text` / `time` / `sender` / `sender_person` |
| `android.subText` | `EXTRA_SUB_TEXT` | 少数应用把会话名放这里（**只在确认是 MessagingStyle 时**才当群名） |

发送人优先取 `sender_person`（`Person.name`，API 28+），没有就取 `sender` 字符序列。
两者都空的条目只保留正文，不编「某人」。

消息类型判定（Dart 侧）：

- `conversationTitle` 为空 → 不知道是群还是私聊 → `type = null`（**不猜**）；
- `conversationTitle == sender` → 私聊；
- 其他 → 群聊。

> 这一版之前用的是「取 `android.messagingStyle` 这个 Parcelable」，
> 在模拟器上投递真实 MessagingStyle 通知时，群名与发送人全是「未知」。
> 走查发现后改成读平铺字段，同一台机器上再测，群名与发送人都能读到（第九节第 5 项）。

### 5.3 去重：两条通道

| 情况 | 身份 | 说明 |
| --- | --- | --- |
| 有 `sbn.key` | `packageName + key` | 唯一索引 `ux_receipts_key`（`notification_key IS NOT NULL` 部分索引） |
| 无 `key` | 内容指纹 + 10 分钟时间窗 | `findRecentByFingerprint` |

指纹构成（顺序固定）：

```
packageName ␁ 会话名 ␁ 发送人 ␁ 标题 ␁ text ␁ bigText ␁ textLines ␁ messages
```

**必须含会话名与发送人**：否则「不同群发同一句话」会被合并，直接违反需求第七节第 4 条。

指纹哈希用两路 FNV-1a 32 位拼成 64 位（`_hash64`），零第三方依赖。
不是密码学哈希——这里只需要稳定的短 id，不需要抗碰撞攻击。

### 5.4 消息 id 稳定性

```dart
notif-<hash64>(packageName ␁ key ␁ key)                       // 有 key
notif-<hash64>(packageName ␁ fp ␁ 指纹 ␁ postTime 毫秒)         // 无 key
```

- 「同一次投递被读两次」→ 同 id（`postTime` 不变）；
- 「同一句话隔天又说」→ 不同 id（`postTime` 变了）；
- 正文更新但 `key` 不变 → **id 不变**，走「变更」而不是「新消息」。

### 5.5 同一通知更新怎么处理

```
按身份查回执
  ├─ 指纹相同      → duplicated（什么都不做，不写第二条消息）
  ├─ 指纹不同      → revisions + 1（保留**原始**正文，只记「变更过 N 次」）
  └─ 查不到        → 无 key 时再按指纹 + 时间窗查一次
                      ├─ 命中 → duplicated
                      └─ 未命中 → 新建消息 + 写回执
```

- **已保存的原文永不覆盖**（需求第七节第 3 条）。
- 变更次数存在 `notification_receipts.revisions`，详情页可据此提示「这条通知更新过」。
- 消息去重（同一通知不生成两条消息）与安排去重（同一消息不生成第二条安排）是**两层**：
  - 前者靠回执表 + `message_id`；
  - 后者靠 `ArrangementStore.convert` 的既有幂等语义（已有安排时返回原记录，不新建）。
- 无法确定是否重复时：**保留给用户**。宁可多一条待处理，也不替用户合并两条可能不同的消息。

### 5.6 明确没做的

- **相似文本去重**（例如同一句话换个标点再说一遍）没有做。没有可靠算法前不硬做——
  误合并的代价（丢消息）远高于多留一条的代价。列为后续功能。

---

## 六、完整聊天读取可行性报告

完整报告见 [`docs/notification_full_history_report.md`](./notification_full_history_report.md)。

调查了微信、QQ / TIM、钉钉、学习通四家，逐项核对：官方开放接口、官方聊天导出、
用户主动分享、能否取到历史消息、是否只能取新通知、能取哪些字段、需要什么授权、平台限制与隐私风险。

四家的结论一致：

> **无法通过 NotificationListenerService 读取该应用内部完整聊天记录。**

理由（共性）：

1. `NotificationListenerService` 的输入是**系统通知栏**。应用不把消息发成通知，系统就没有这条数据；
2. 通知只带「这条通知要显示什么」，与「会话历史」是两套数据，前者通常只有最后一两条；
3. 官方开放接口（微信开放平台 / QQ 互联 / 钉钉开放平台 / 学习通接口）都**不提供个人聊天记录读取**，
   企业侧的会话存档需要企业管理员开通、员工知情同意、且通常只对企业自建应用开放；
4. 想拿到完整历史只能靠 root 后读应用私有数据库、无障碍模拟点击、抓屏 OCR ——
   这三条本项目**明确不实现**（需求第一节）。

微信额外一条：2021 年后微信官方提供的是「聊天记录迁移」（设备到设备，本地直连），
不是「导出成可解析文件」，且迁移目标必须是微信自己。

---

## 七、支持与不支持列表

### 7.1 支持

- 读取 Android 系统通知栏**实际展示**的通知（`onNotificationPosted`）；
- 按应用筛选来源，默认全不收集；
- 保存：来源包名与应用名、通知标题、正文（含换行）、接收时间（`postTime`）、
  类别、群名（仅 MessagingStyle 明确给出时）、发送人（同上）；
- 多行通知（`EXTRA_TEXT_LINES`）、`MessagingStyle`（含 `Person`）；
- 通知更新识别（不新建、不覆盖原文，记录变更次数）；
- 同一条通知重复投递、断开重连、进程重启、手机重启后**不重复写**；
- 已保存消息进入「待处理」，可转清单 / 转为已处理 / 删除到回收站；
- 用户主动点「同步当前通知」读取 `getActiveNotifications()`（**仅此一处**）；
- 权限撤销、服务断开、系统拒绝绑定时界面显示真实状态；
- 关闭来源不删已存消息；
- 深色 / 小屏（360dp）/ 1.35 倍字体下正常显示。

### 7.2 不支持（做了会被判为越界）

- 读取微信 / QQ / 钉钉 / 学习通**内部完整聊天记录**；
- 读取**没有**弹成系统通知的消息；
- 读取第三方应用私有数据库；
- 抓屏、OCR、无障碍模拟点击；
- 注入、破解、root 提取、绕过权限；
- 任何未经用户授权的后台收集；
- 后台循环扫描 `getActiveNotifications()`（需求明令禁止，代码里 `activeNotifications` 只出现一次）；
- 通知内容上传（应用没有 `INTERNET` 权限，物理上做不到）；
- 用规则识别结果**覆盖**原文（规则结果与原文分开存）。

---

## 八、自动化测试结果

### 8.1 本轮新增（75 项，全通过）

| 文件 | 项数 | 覆盖 |
| --- | --- | --- |
| `test/notification_project5_test.dart` | 35 | 授权状态 5、通知解析 14、去重与更新 9、入库 7、同步 2 |
| `test/notification_native_config_test.dart` | 13 | Manifest 服务声明与权限边界、Kotlin 生命周期、通道方法名、logcat 敏感词 |
| `test/notification_ui_test.dart` | 27 | 四档状态、按钮真的调原生、边界说明、来源开关、手动加包名（含关掉后仍在列表）、同步按钮、深色小屏放大字体、消息页提示条、详情「接收方式」与「来源应用」 |

需求第十节点名的 22 项对应关系：

| # | 要求 | 落在哪 |
| --- | --- | --- |
| 1 | 服务注册配置 | `notification_native_config_test`（服务声明 / 权限 / intent-filter / exported） |
| 2 | 授权状态查询 | `notification_project5_test` 授权状态组 + `notification_ui_test` 四档状态 |
| 3 | 用户未授权 | 同上（`revoked` 文案与按钮） |
| 4 | 用户撤销授权 | 「撤销授权：状态回到未授权，但已保存的消息一条不少」 |
| 5 | 来源筛选 | 「取消勾选的来源不会被收取（网关白名单是唯一真源）」+ 界面来源开关组 |
| 6 | 普通文本 | 「普通文本通知：标题进摘要，正文一字不改」 |
| 7 | 多行 | 「多行通知：textLines 逐行保留，用换行连接」 |
| 8 | MessagingStyle | 「会话名当群名，最后一条发送人，类型判为群聊 / 私聊」 |
| 9 | 标题或正文缺失 | 「标题与正文都缺：摘要退到正文首行并截断，不编造」 |
| 10 | 群名缺失 | 「群名缺失：不把普通标题当群名」 |
| 11 | 发送人缺失 | 「发送人缺失：保留应用与群名，发送人就是空」 |
| 12 | 通知更新 | 「同一通知正文变了：原文保持不变，只记一次变更」 |
| 13 | 通知移除 | 解析组 + 服务 `onNotificationRemoved` 空实现断言（消息不删） |
| 14 | 断开后重连 | 「服务断开后重连：同一批通知不会再写一遍」 |
| 15 | 重启不重复 | 「重启（重新装配）后再收同一批通知：一条不重复」+ 去重表断言 |
| 16 | 同一通知不生成多条消息 | 「同一通知（同 key）再次到达：不生成第二条消息」 |
| 17 | 同一消息不生成第二条安排 | 「同一消息不能生成第二条安排」 |
| 18 | 原文来源发送人时间不变 | 「来源、发送人、时间在收取过程中不被改写」+ 详情页断言 |
| 19 | 写库失败 | 「写库失败：计入 failed，不写回执，下次能补」「回执写失败：消息已经进库，不因此报失败」 |
| 20 | 无网络仍可运行 | 全量测试在**无网络权限**的应用上跑；通知链路无任何网络调用 |
| 21 | 深色 / 小屏 / 放大字体 | 「360×640、1.35 倍字体、深色：不溢出」 |
| 22 | logcat 敏感信息扫描 | `notification_native_config_test` 扫 Kotlin 源码：`Log.*` 里不出现正文 / 群名 / 发送人 / 路径 / 密钥 |

### 8.2 既有回归

其他测试文件（含 `db_migration_test`、`db_schema_test`、`recycle_policy_migration_test`、
`inbox_page_structure_test`、`inbox_pending_paths_test`、`message_detail_raw_test`、
`message_origin_test`、`profile_data_manage_test`、`ai_takeover_settings_test`、
`version_consistency_test` 等）一并跑通，结果见第十二节。

---

## 九、走查记录（模拟器实测 / 真机未验证）

> **重要：本轮没有物理 Android 手机可用。**
> 下表「模拟器」列是在 Android 模拟器（AVD `tf_test`，Android 14 / API 34，
> 1080×2400，420dpi ≈ 411dp 宽）上**逐步点过并截图**的结果，截图在
> `docs/screenshots/p5_step*.png`。
> 「真机」列全部为 **未验证**——不是通过，也不是失败，是没做。
> 需求明确要求「不能在模拟器验证的第三方真实通知必须用物理真机」，
> 因此凡涉及微信 / QQ 真实通知的项一律标「未验证」，**不用演示消息代替**。

| # | 走查项 | 模拟器实测 | 截图 | 真机 |
| --- | --- | --- | --- | --- |
| 1 | 在系统设置里开启「通知使用权」 | **通过**。`cmd notification allow_listener` 后页面由「未授权 / 未收集」变「已授权 · 服务已连接 / 收集中」，按钮由「去系统设置开启」变「查看系统设置」，并显示「上次连接 05:17」 | `p5_step5_granted.png` | 未验证 |
| 2 | 选微信或 QQ 为来源 | **部分**。模拟器没有装微信/QQ，用「其他应用」手动加 `com.android.shell` 代替；写入白名单后列表出现 `Shell / com.android.shell`，开关为开。**微信 / QQ 本身未验证** | `p5_step6_sources.png` | 未验证 |
| 3 | 发一条真实测试通知 | **通过**。`cmd notification post`，系统通知栏真实投递（`dumpsys` 可见 `NotificationRecord`） | — | 未验证（真人发微信 / QQ 消息） |
| 4 | TaskFlow 显示系统实际正文 | **通过**。正文「李四：明天高数作业记得交到第三章」逐字一致；详情「原文」一栏同文 | `p5_step7_message.png`、`p5_step8_detail_before_fix.png` | 未验证 |
| 5 | 有群名 / 发送人则正确显示 | **通过**（修复后）。用 `-S messaging --conversation ... --message 李四:...` 投递真实 MessagingStyle：详情显示「来源类型 群聊」「群名称 2024级高数A班学习交流群」「发送人 李四」，卡片一行写「Shell · 2024级高数A班学习交流群 · 李四」。**修复前**这三项全是「未知」 | `p5_step11_messaging_fixed.png`、`p5_step12_messaging_detail.png`（修复前：`p5_step10_messaging_before_fix.png`） | 未验证（需微信真实群消息） |
| 6 | 无群名 / 发送人时显示「未提供」 | **通过**。普通文本通知：来源类型「来源类型未知」、发送人「发送人未知」，斜体区分「这不是读到的内容」 | `p5_step8_detail_before_fix.png` | 未验证 |
| 7 | 转清单后消息页 / 清单页 / 详情页一致 | **通过**。「转为清单」→ 表单带出原消息（原文 / 来源应用 / 来源类型 / 群名称 / 发送人）→ 创建安排 → 提示「已加入清单……日历里也能看到」；清单由 25 项变 26 项；已处理列表出现该条并标「已转为清单」；点「查看关联安排」进入安排详情，来源信息与消息页完全一致，并附「原消息」原文。日历 11 月 30 日出现蓝点 | `p5_step13_convert.png`、`p5_step14_created.png`、`p5_step16_handled.png`、`p5_step17_handled_detail.png`、`p5_step18_arrangement.png`、`p5_step19_calendar.png` | 未验证 |
| 8 | 重启应用后消息与安排仍在 | **通过**。`am force-stop` + 重装同签名包再启动：待处理 9 条 / 已处理 6 条一条不少，Shell 消息仍在 | `p5_step23_restart.png` | 未验证（整机重启） |
| 9 | 关闭来源后不再接收 | **通过**。关掉 `com.android.shell` 开关后再投递「不该被收下的通知」，回前台刷新，待处理仍是 9 条，没有出现那条消息；界面上「已保存的消息不会自动删除」的说明也在 | `p5_step21_source_off.png`、`p5_step22_source_off_result.png` | 未验证 |
| 10 | 撤销权限后显示未授权 | **通过**。`cmd notification disallow_listener` 后回到页面：状态「未授权」、标签「未收集」、按钮变「去系统设置开启」、「同步当前通知」变灰；已保存的 9 条消息一条没少，「上次连接 05:39」仍在 | `p5_step24_revoked.png` | 未验证 |

另外两条非需求清单内的观察：

- **提示条按需出现**：撤销权限或「已开启但一个来源都没选」时，消息页顶部出现一条提示
  （`p5_step23_restart.png` 里「已开启收集，但还没选择来源 / 去设置」），
  一切正常时不会出现。
- **来源清空后的计数**：「累计已收 4 条 · 累计丢弃 0 条」——4 条正是实际投递并被收下的条数，
  被白名单挡掉的那条既不算收下也不算丢弃（那不是错误）。

模拟器上**无法**验证的（必须真机）：

- 微信 / QQ 真实群消息的 `MessagingStyle` 是否带 `conversationTitle` 与发送人
  （不同版本差异很大，模拟器无法登录真实账号）；
- 厂商 ROM（MIUI / EMUI / ColorOS 等）对通知监听服务的后台限制与自杀行为；
- 手机重启后系统自动重绑服务的时间与可靠性；
- 同时收到大量通知时的真实压力。

---

## 十、未验证事项

1. **所有物理真机项**（第九节「真机」列）——本轮无真机。
2. **微信 / QQ / 钉钉 / 学习通真实通知的字段完整度**：
   这些应用是否真的把群名、发送人放进 `MessagingStyle`，只能真机验证。
   代码的立场是「系统给就存，不给就空」，所以字段缺失不会出错，但**覆盖率未知**。
3. **厂商 ROM 后台策略**：服务被系统杀掉后能否自动重绑、是否需要用户加白名单，未验证。
4. **手机重启后的首次重连时延**：模拟器上重启应用正常，整机重启未做。
5. **Keystore 异常路径**（用户改锁屏密码导致密钥失效、系统升级导致 Keystore 重置）：
   代码会丢弃并计数（`keystore_unavailable`），但**没有在真实异常设备上验证过**。
6. **超大数据量**：连续投递上千条通知时 spool 的表现，只按常量推算过，未实测。
7. **不同 Android 版本**：只在 API 34 模拟器上跑过。API 24（minSdk）到 API 33 的
   `getParcelable` 分支虽已写，但未在对应版本上运行。

---

## 十一、`flutter analyze` 结果

```
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 28.1s)
```

无 warning、无 info、无 lint 抑制（没有新增 `// ignore:`）。

---

## 十二、全量测试结果

```
$ flutter test --concurrency=3
00:02:01 +922: All tests passed!
```

- **922 项全部通过，0 失败 0 跳过。**
- 其中本轮新增 75 项（第八节），其余 847 项是项目一至项目四的既有回归，无一破坏。
- 说明：本机可用内存只有约 15 GB，默认并发（按 CPU 核数）会让 `flutter_tester`
  在 JIT 优化编译阶段触发 `Out of memory` 崩溃——这是**测试运行环境**的限制，
  与代码无关；用 `--concurrency=3` 跑完全量即全部通过。
  单文件运行时也验证过：`notification_project5_test` / `notification_native_config_test` /
  `notification_ui_test` 三项共 75 项，`--concurrency=1` 下 10 秒内跑完，全通过。

---

## 十三、新内部测试 APK

| 项 | 值 |
| --- | --- |
| 文件 | `dist/TaskFlow-v2.16.0-internal.apk` |
| 版本 | `2.16.0+40`（`versionName 2.16.0` / `versionCode 40`） |
| 代码提交 | `9373138` — `feat(v2.16): Android 系统通知监听与消息收集（项目五）` |
| 大小 | **71,690,773 字节**（68.4 MiB） |
| SHA-256 | `f2f647c7929cf32c396d5f937f5726f00e9cc7d82d867f6466a07bee5ddb1e23` |
| 构建命令 | `flutter build apk --release --android-project-arg allowDebugSigning=true` |
| 签名 | **内部测试签名**（debug keystore）。不能上架，也不能覆盖正式签名包 |

校验方法：

```bash
sha256sum TaskFlow-v2.16.0-internal.apk
# f2f647c7929cf32c396d5f937f5726f00e9cc7d82d867f6466a07bee5ddb1e23
```

安装（同签名可直接覆盖，数据保留）：

```bash
adb install -r TaskFlow-v2.16.0-internal.apk
```

首次使用要走一遍授权：

1. 打开应用 →「我的」→「通知监听」；
2. 点「去系统设置开启」，在系统「通知使用权」列表里勾选「消息收集」；
3. 回到应用，状态应变成「已授权 · 服务已连接」；
4. 在「收集哪些应用」里勾选要收的应用（默认一个都不勾）。

**这个包只能给自己或明确知情的同学做内部测试**，不要外发——签名是调试用的，
而且通知内容属于高度隐私的数据。

---

## 附：一句提醒

本轮只做项目五，项目六（本地 AI 模型）、项目七（提醒调度）、项目八（备份迁移）**没有开始**。
应用内「帮助与已知限制」已同步改写：通知收集已实现，但**读不到应用内部的完整聊天记录**。
