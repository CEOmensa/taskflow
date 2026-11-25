# TaskFlow Offline 1.0 — 工程架构说明

> ## ⚠️ 当前版本（V2.7，`2.7.0+21`）现状摘要 —— 读本文前先看这一段
>
> 本文成文于更早的版本，**有些口径已经被 V2.7 改掉**。当前真实情况以
> [`docs/v2.7_final_delivery.md`](docs/v2.7_final_delivery.md) 与
> [`docs/acceptance_checklist_v2.7.md`](docs/acceptance_checklist_v2.7.md) 为准：
>
> - **安排只有三类**：考试 / 任务 / 个人安排。第四类「学习计划」已在 B6 删除
>   （`EventType`、紫色色板、`legacyCalendarType` 全部移除）。
> - **消息没有六态七筛选**：只剩「待处理 / 已处理 / 回收站」三条轴，
>   每条消息三条去路（转为清单 / 转化为已处理 / 删除）。
> - **数据源唯一**：`ArrangementStore`（`lib/shared/data/arrangement_store.dart`），
>   清单 / 日历 / 消息关联全部是它的只读投影（V2.10 起概览已并入清单）。
> - **AI 接管**：本地关键词规则，不联网、不读通知、不申请权限，
>   设置与草稿只在本次运行会话内有效。
> - **仍然没有**：真实数据库与持久化、真实通知监听、本地 AI 模型、云同步。
>
> 本文中凡与上述五条冲突的描述，属于**历史版本**，不要当成当前行为。


> 版本：V2.1 ｜ 项目一：基础框架与 UI/UX 视觉交互系统 ｜ 最后更新：2026-11-17
>
> V2.1 相对 V1.0 的变化：底部五栏收敛为四栏（工作台 / 日历 / AI 助手 / 我的）、
> 工作台内部三 Tab、任务与日历统一到同一份演示数据源、四类日历事件、
> 消息六态。**状态管理仍不引入第三方库**，理由见第五章。

---

## 一、架构目标

项目一的核心不是"把四个页面画出来"，而是**给后续所有业务模块留一个能长住的骨架**。
因此定了四条硬约束：

1. **页面不碰数据来源**：页面只从 mock 层读演示数据，后续换成数据库时页面代码不用改结构。
2. **组件不认识业务**：`TaskCard` 只接收 `TaskItem` 和回调，不读写数据、不决定业务规则。
3. **设计令牌只有一处**：颜色/字体/间距/圆角集中在 `design_system/`，页面禁止写魔法数字和色值。
4. **零第三方依赖**：状态、路由、日期计算全部用 Flutter SDK 自带能力，保证离线可构建、长期可维护。

---

## 二、技术选型与理由

| 领域 | 方案 | 为什么这么选 |
|---|---|---|
| UI 框架 | Flutter 3.47.9 / Dart 3.13.7 | 选 3.47 分支最后一个 hotfix（`3.47.9`），**不追刚发布的 3.50.0**。配套 AGP/Gradle/Kotlin 由官方模板固定，组合经过验证 |
| 设计规范 | Material 3 | 基础交互规范；视觉层由自建 `design_system` 覆盖，不直接套默认模板外观 |
| JDK | Temurin 17.0.21 | AGP 9.1.0 / Gradle 9.3.1 要求 Java 17+ |
| Android SDK | compile 36 / min 24 / target 36 | 沿用 Flutter 3.47.9 模板默认值，避免手动降 minSdk 触发 Flutter 引擎的兼容检查 |
| 状态管理 | `StatefulWidget` + `ChangeNotifier` + `InheritedWidget` | 与策划案指定的 Riverpod 有偏差，**决策依据见 5.1**：页面级状态用 `setState`，跨页共享的演示数据用单例 `ChangeNotifier`，注入用 `InheritedWidget`。零第三方依赖，离线可构建 |
| 路由 | Navigator 1.0 + 命名路由表 | 路由数量少且固定，常量表 + 参数对象最清晰；后续可平滑替换为 go_router，路由常量不变 |
| 主题色板 | `ThemeExtension<AppPalette>` | 让"主题设置"能真正切换浅色/深色，而不是摆一个没反应的入口；所有组件用 `context.palette` 取色 |
| 本地化 | `flutter_localizations`（SDK 自带） | Android 中文显示与日期选择器中文化，**不是第三方包** |
| 依赖 | 除 `flutter` / `flutter_test` / `flutter_localizations` 外，**0 个** | 完全离线可构建，减少供应链与版本冲突风险 |

### 版本组合（实测可构建）

```
Flutter 3.47.9  •  Dart 3.13.7
Gradle 9.3.1    •  AGP 9.1.0  •  Kotlin 2.4.0
JDK 17.0.21+9   •  build-tools 36.0.0  •  platform-tools 37.0.1
```

---

## 三、分层与目录职责

| 目录 | 职责 | 依赖方向 |
|---|---|---|
| `lib/main.dart` | 引擎绑定、锁定竖屏、启动 App | → `app/` |
| `lib/app/` | `TaskFlowApp` 根组件、`AppConfig` 全局配置、`AppTheme` 主题构建 | → `navigation/`, `design_system/` |
| `lib/core/` | 常量文案、纯 Dart 日期工具、错误抽象 | 被所有层依赖，自身不依赖 UI |
| `lib/navigation/` | 路由表 `AppNavigation`、主容器 `AppShell`、导航配置 `AppTabs / AppRoutes / AppNavigator` | → `features/` |
| `lib/design_system/` | 色板/字体/间距/圆角令牌 + 14 类通用组件 | 不依赖任何 feature |
| `lib/features/*/presentation/` | 四个主页面、工作台三个内嵌页与页面私有 widget | → `design_system/`, `shared/`, `*/data/`, `*/mock/` |
| `lib/features/*/data/` | **跨页共享的演示数据源**（`ChangeNotifier` 单例） | 只依赖 `shared/models/` |
| `lib/features/*/mock/` | **明确标记 DEMO ONLY** 的种子数据，只在首次访问时被 `data/` 读取一次 | 只被同模块 `data/` 引用 |
| `lib/shared/models/` | 跨模块展示模型（任务、事件、消息、高亮、消息来源 `MessageOrigin`） | 纯数据，无 UI 依赖 |
| `lib/shared/widgets/` | 预留的跨模块共享 widget 位置 | — |

> **V2.2 的来源建模**：`MessageOrigin`（应用 / 类型 / 群名 / 发送人）是
> `shared/models/message_origin.dart` 里的值对象，`InboxMessage.origin` 与
> `TaskItem.origin` 共用同一类型——转化时整块传，不在两处各拼一套字符串。
> 因此「消息栏与任务栏显示一致」是类型层面的保证，不是约定。

**依赖原则**：`design_system` 不 import `features`；`features/A` 不 import `features/B/presentation`；
今日进度通过 `shared/data/arrangement_progress.dart` **从共享数据源现算**，不自己硬编码一份
（V2.10 起概览页取消，统计函数搬到共享层，清单页直接复用）。

---

## 四、导航系统设计

### 4.1 唯一的 Scaffold 与底部导航

```
MaterialApp
└── AppShell (唯一 Scaffold)
    ├── PopScope               # Android 返回键
    ├── AppShellScope          # InheritedWidget，向下提供 switchTab
    ├── body: IndexedStack    # 四个主页面常驻，保留滚动/筛选状态
    └── bottomNavigationBar: AppBottomNavigation
```

`AppScaffold` **刻意不创建 Scaffold、也不创建底部导航**，它只负责状态栏样式、
SafeArea、统一标题区、宽屏限宽居中和把剩余空间交给页面的可滚动 body。
这样避免嵌套 Scaffold 造成的键盘遮挡、SnackBar 冲突和重复导航栏。

### 4.2 跨页面切栏与工作台内部 Tab

底部四栏：`AppTab { workbench, calendar, aiAssistant, profile }`。
「清单」和「消息」不再是底部栏目，而是**工作台的两个胶囊 Tab**
（`WorkbenchTab { checklist, messages }`，V2.10 起；此前还有独立的 `overview`）。
概览取消后，今日进度挂在清单顶部，工作台默认进入清单。

跨页跳转用两条路：

| 目标 | 调用 | 说明 |
|---|---|---|
| 换底部栏目 | `AppShellScope.maybeOf(context)?.onSwitchTab(AppTab.calendar)` | 日历、AI、我的 |
| 进工作台某 Tab | `AppShellScope.maybeOf(context)?.openWorkbench(WorkbenchTab.messages, messageFilter: InboxFilter.pending)` | 可**同时带筛选** |

`openWorkbench` 带筛选这一点是硬的：从「我的」点「消息 3 条待处理」进去必须**已经筛好**，
只跳过去不筛，等于把活又丢回给用户。

工作台两个 Tab 用 `PageView` + `KeepAlivePage` + `TickerMode`：保留各自的滚动位置、
搜索词、筛选状态，同时把隐藏页的动画停掉（两页的循环动画一起跑会白耗电）。
顶部胶囊与 `onPageChanged` 双向同步，Android 返回键在消息页先回清单。

### 4.3 子页面路由

| 路由常量 | 页面 | 参数 |
|---|---|---|
| `/` | `AppShell` | — |
| `/placeholder` | `PlaceholderPage` | `PlaceholderArgs` |
| `/tasks/form` | `TaskFormPage` | — |
| `/tasks/detail` | `TaskDetailPage` | `TaskDetailArgs` |
| `/inbox/import` | `ImportMessagePage` | — |
| `/settings/theme` | `ThemeSettingsPage` | — |
| `/settings/about` | `AboutPage` | — |

未知路由由 `onUnknownRoute` 统一落到占位页，不白屏、不崩溃。

### 4.4 Android 返回键

`PopScope(canPop: false)`：**非首页先回首页，首页再按则退出应用**。
子页面（详情/表单/设置）由 Navigator 正常 pop，行为符合 Android 习惯。

---

## 五、状态管理规范

### 5.1 与策划案的偏差：为什么没有引入 Riverpod（明确决策）

策划案（TF-01 第三章）指定 Riverpod。**项目一保留了零依赖方案**，这是一次
有记录的偏差，不是遗漏：

| 维度 | Riverpod | 当前实现 |
|---|---|---|
| 依赖 | `flutter_riverpod` + `riverpod_annotation` + 代码生成 | **0 个第三方包** |
| 离线构建 | 需要 `pub get` 成功拉到包 | 断网也能 `flutter build` |
| 本项目状态规模 | 1 个主题 + 4 份演示数据 | 5 个 `ChangeNotifier` 单例 |
| 测试方式 | `ProviderContainer` + override | 直接 `instance.resetForTest()` |

**判断依据**：项目一没有异步数据源、没有依赖图、没有生命周期复杂的 provider。
用 Riverpod 解决的是"没有发生的问题"，换来的是构建链上多三个包和一层代码生成。
策划案真正要的是「状态能从页面里提出来、跨页能同步」——这一点用
`ChangeNotifier` 单例 + `InheritedWidget` 已经做到，并且**有测试守着**
（勾任务 → 清单顶部今日进度变、加任务 → 日历多一条）。

**接入方案（项目二起）**：`features/*/data/*_store.dart` 里的单例都实现
`ChangeNotifier`，迁移时把它包成 `ChangeNotifierProvider` 即可，
页面侧的 `AnimatedBuilder` / `listen` 换成 `Consumer`，**不需要重写页面结构**。
这也是为什么数据层要独立成 `data/` 而不是塞在页面 State 里。

### 5.2 三层状态

- 页面局部状态（筛选、搜索词、选中日期、视图模式）→ `StatefulWidget` 的 `setState`。
- 唯一全局 UI 状态（主题模式）→ `AppConfig.themeMode`（`ValueNotifier<ThemeMode>`），
  `TaskFlowApp` 用 `ValueListenableBuilder` 重建 MaterialApp，切换即时生效。
- 跨页共享的演示数据 → `features/*/data/` 下的单例 `ChangeNotifier`
  （`DemoTaskStore` / `DemoInboxStore` / `DemoCalendarStore` / `AiChatStats`），
  页面 `addListener` 后重绘，退出应用即丢弃。
- 页面四种状态统一由 `AppStateView`（`normal / empty / loading / error`）承载。
  项目一没有真实异步数据源，因此只有 `normal / empty` 会真实出现；
  `loading / error` 分支已实现并在 `TaskDetailPage` 参数缺失时使用 `error`，
  **不伪装成"正在加载真实数据"**。

---

## 六、演示数据规范

- 种子集中在 `features/*/mock/*_mock_data.dart`，文件头有 `⚠️ 演示数据（DEMO ONLY）` 标识。
- **跨页可见的数据必须走 `features/*/data/` 的共享单例**，不能放在页面 State 里：
  V2.0 时日历自己造了 8 条事件、任务页读 `DemoTaskStore`，结果"任务加了一条、
  日历什么也没发生"——这正是验收清单 P0 第一条指出的问题。
- 日期以 `DateTime.now()` 为基准相对生成，避免写死日期几天后全变逾期。
- 页面里统一显示「演示数据」标签，未实现的动作统一用 `AppFeedback` 给明确反馈，
  统一文案来自 `AppStrings.comingSoon` / `AppConfig.placeholderMessage`。
- **数据是活的、但不是持久的**：新建 / 勾选 / 删除 / 归档 / 转化都**真的改内存数据**，
  清单、日历两处同步变化；退出应用后全部恢复种子。
- **日历的任务事件不复制**：`DemoCalendarStore.events` 每次读取都从
  `DemoTaskStore.items` 现算任务事件，只有考试 / 个人安排 / 学习计划存在日历自己那份里。
  派生而不是复制，是为了"只有一份真相"——复制就必然有同步失败的那一天。

---

## 七、Android 适配做法

| 风险 | 处理方式 |
|---|---|
| 刘海屏 / 状态栏 | `AppScaffold` 用 `SafeArea(bottom:false)` + `AnnotatedRegion<SystemUiOverlayStyle>`，状态栏图标随明暗主题反转 |
| 系统手势区 | `AppBottomNavigation` 用 `SafeArea(top:false, maintainBottomViewPadding:true)` |
| 不同屏宽 | `LayoutBuilder` + `AppSpacing.maxContentWidth=560` 限宽居中；月视图用 `GridView` 7 列自适应，不用固定宽高 |
| 不同屏高 | 页面统一 `ListView` / `SingleChildScrollView`，底部留 `AppSpacing.xxl` 呼吸区 |
| 长文本 | 标题/副标题一律 `maxLines` + `TextOverflow.ellipsis`，标签用 `Wrap` 自动换行 |
| 键盘遮挡 | 表单页 `resizeToAvoidBottomInset: true` + `SingleChildScrollView`；`AppBottomSheet` 按 `viewInsets.bottom` 加内边距 |
| 系统字体缩放 | 不强行钳制 `textScaler`，靠自适应布局与 ellipsis 兜底；测试覆盖 1.35 倍缩放 |
| 深色模式 | `AppPalette.dark` 全量色板；`ThemeMode.system` 跟随系统，`ThemeSettingsPage` 可手动切换 |

> V2.1 起在 Android 14 模拟器（1080×2400 / 420dpi）上实装核对过：状态栏不压标题、
> 手势条不压底部导航、深色模式下无白底卡片。真机仍未验证，见 README「已知限制」。

---

## 八、离线与权限策略

- `android/app/src/main/AndroidManifest.xml`：**无 `INTERNET` 权限**。
- `debug/`、`profile/` 下的 `INTERNET` 是 Flutter 模板为热重载调试保留的，仅影响开发构建。
- Release APK 的实际权限由 `aapt dump badging` 核对（结果见 `test_report.md`）。
- 无 Web 端、无 iOS 端、无云端服务器、无在线 AI API、无远程数据库、无云同步。

---

## 九、后续功能模块接入规范（重要）

### 9.1 目录扩展方式

```
features/tasks/
├── data/            # SQLite / DAO / 数据源实现（后续项目）
├── domain/          # 实体与用例（后续项目）
├── application/     # 状态与服务（后续项目）
├── presentation/    # 项目一已建：页面 + 私有 widget
└── mock/            # 项目一演示数据，接入真实数据后删除
```

页面接入真实数据时，**只替换数据来源**：`TasksPage` 当前从
`TasksMockData.items()` 取 `List<TaskItem>`，后续改为从 application 层取同类型列表即可，
`TaskCard`、`StatusTag`、`AppStateView` 等组件无需改动。

### 9.2 预留的接入点

| 后续能力 | 建议落点 | 项目一是否实现 |
|---|---|---|
| 任务 CRUD / SQLite | `features/tasks/data` + `domain` | ❌ |
| 课程 / 考试数据 | `features/calendar/data` + `domain` | ❌（课程不在范围内，考试走日历演示数据） |
| 真实日历事件计算 | `features/calendar/application` | ❌ |
| 通知监听 / 消息收集 | `features/inbox/data`（Android 原生通道） | ❌ |
| 系统分享接收 | `android/app/src/main/AndroidManifest.xml` 增 intent-filter | ❌ |
| 本地 AI / 问答 | `features/profile/` 下新增 AI 模块 | ❌ |
| 后台提醒调度 | `core/` 下新增 scheduling 服务 | ❌ |

### 9.3 关于 `NotificationListenerService` 的澄清

你提供的链接指向的是 **Android 官方 `NotificationListenerService` API**
（通知读取服务），它**不是"监管系统的 SDK"**。它的用途是：App 在获得用户明确授权后，
读取其他应用发出的通知，用于「消息自动进收集箱」这类功能。

接入时需要注意：

- 需要在 Manifest 声明 `android.permission.BIND_NOTIFICATION_LISTENER_SERVICE`；
- 用户必须在「设置 → 通知使用权」里**手动开启**，代码无法自动获取；
- 涉及隐私合规，必须明确告知用户收集范围，且数据只存本地；
- 属于策划案 2.2 中明确列出的「后续独立项目」，**项目一按边界没有接入**，
  也不在 Release APK 里声明任何相关权限。

### 9.4 新增组件规范

新组件放 `lib/design_system/components/`，必须：
① 有 `super.key`；② 只用 `context.palette` / `AppTypography` / `AppSpacing` / `AppRadius` 取样式；
③ 不 import 任何 `features/`；④ 不读写数据库；⑤ 提供合理默认值；⑥ 在 `component_guide.md` 登记。

---

## 十、重要设计决策记录

| 决策 | 原因 | 代价 |
|---|---|---|
| 不用第三方状态管理 | 项目一无业务数据，避免过度架构 | 后续业务复杂时需评估引入，但页面结构不必推倒 |
| `AppScaffold` 不是 Scaffold | 避免嵌套 Scaffold 的键盘/SnackBar 冲突 | 子页面需自己用 Scaffold（已统一封装） |
| `IndexedStack` 常驻四页 | 切换后保留滚动位置与筛选状态 | 四个页面常驻内存，本项目页面都很轻，可接受 |
| 不引入 Riverpod | 项目一没有异步数据源与依赖图，见 5.1 | 后续业务复杂时按 5.1 的迁移路径接入 |
| 任务事件从任务表派生 | 避免两份数据不同步 | 每次读日历都要遍历任务表（演示量级可接受） |
| 主题用 `ThemeExtension` | 让深色模式与主题设置成为真功能 | 组件必须统一用 `context.palette`，不能硬编码颜色 |
| 只装 commandline-tools + emulator | 无需 Android Studio 即可构建与模拟器验证 | 真机验证仍需手工完成，已如实记录 |
| Release 用 debug 签名 | 保证"能直接安装" | 上架前必须换正式签名 |

---

## 十一、V2.11 删除与回收站的数据流

### 11.1 一条记录同时承载两侧状态

`Arrangement` 一张表同时是「消息」和「安排」，靠 `messageId` 是否为空区分消息侧。
消息转来的安排与它的原消息**共用同一行**（主键就是 `messageId`），所以：

- 从清单删除时一次写入同时改 `arrangementState = deleted` 与
  `messageState = recycle`，两侧必然一起成功或一起失败；
- 回收站按 `deletedAt` 排序天然只有一条，不会出现「安排一条 + 消息一条」；
- 恢复时整条复用、永久删除时整行删除，都不会新建第二条。

手动安排（`messageId == null`）也走同一套删除入口；它不会出现在任何消息查询里
（消息域一律按 `messageId != null` 过滤），但会进回收站。

### 11.2 四个入口的边界

| 入口 | 调用 | 结果 |
|---|---|---|
| 清单卡片左滑 / 详情删除 / 日历主动删除 | `recycleArrangementSnapshot` | 整行进回收站，30 天 |
| 提示条「撤销」 | `undoRecycledArrangement` | 用删除前快照整条回库 |
| 回收站「恢复」 | `restoreRecycledArrangement` | 从当前记录原样恢复，不开表单 |
| 消息页「删除消息」 | `moveToRecycle` | 只改消息侧，安排继续 active，7 天；两条轴不混 |

新建后立刻撤销（`quick_add_fab`）显式传 `toRecycle: false`：那等于「从来没加过」，
不能在回收站里留下一条。

### 11.3 期限与迁移

`recycle_source` 列（schema v3）记这次从哪一侧删的：`checklist` 30 天、
`message` 7 天。v2 库里已经进回收站的行在迁移时显式标 `legacy`：
**不猜期限、不进自动清理名单**，只由用户在回收站里手动处理。
`ArrangementStore.purgeExpired` 按每条记录自己的来源分流：清单项整行删除，
消息项沿用「删消息、保留安排」的旧规则。

### 11.4 附件

回收期间不调用任何附件删除 API——记录还在，图片必须能读。
永久删除走 `deleteArrangement` 的事务痕迹 `orphaned_at`，启动时
`AttachmentService.reconcileOrphans` 只回收失去归属的记录与密文。
它按 `attachments.id` 定位文件，不碰其他安排的附件；`importImage` 从不删
`sourcePath`，因此相册原图不会被动到。

---

## 12. V2.12 消息转清单的图片数据流

### 12.1 两个存储系统，不谎称原子

`ArrangementStore.convert` 是一条数据库事务：成功才把消息写成
`processed · active`，失败内存和库都不变；同一 `messageId` 已有安排时幂等返回原记录。
图片则逐张走 `AttachmentService.importImage`：校验 → 加密 → 写密文 → 写附件元数据，
单张失败由附件服务删掉自己的残文件。

**安排记录和图片文件不是同一事务**，所以界面按 `docs/v2.12_message_convert_images.md`
的阶段表分项汇报，不用一句「已保存」盖掉丢图。

### 12.2 写入顺序

1. 面板收集待选图片（只有临时明文路径），用户可在创建前预览 / 移除；
2. `InboxMessageActions.convert` 把写入交给 `ConvertToArrangementSheet` 的 `submit` 回调；
   面板在回调返回前保持打开并显示「正在创建…」，按钮与系统返回键都上锁；
3. 回调重新过一遍门禁，先 `convert` 拿到安排稳定 ID，再逐张 `importImage`；
4. 全成功 → 面板关闭，SnackBar 说清图片张数；
   部分失败 → 面板不关，显示失败序号和原因，只保留失败图供重试；
   用户取消 → 提示条明说「安排已保存，但 N 张图片没存上」。
5. 重试走 `retryOnlyImages`：不再调用 `convert`，只补存失败项，因此不会生成第二条安排，
   也不会重复导入已成功的图片。

### 12.3 公共编排

`features/quick_add/presentation/picked_image_persistence.dart` 提供
`importPickedImages` / `discardPickedImages` / `purgeAttachments`，
`widgets/pending_image_section.dart` 提供待选图片界面。
快速添加与消息转清单都调这两处，不再各写一套选图和加密逻辑。
消息转清单传 `discardFailed: false`，让失败图片的临时明文留到重试或取消，
避免「提示失败却再也点不到那张图」。
