# TaskFlow Offline 1.0 — 工程架构说明

> 版本：V1.0 ｜ 项目一：基础框架与 UI 系统 ｜ 最后更新：2026-11-14

---

## 一、架构目标

项目一的核心不是"把五个页面画出来"，而是**给后续所有业务模块留一个能长住的骨架**。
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
| 状态管理 | `StatefulWidget` + `ValueNotifier` | 项目一无真实数据源，Provider/Riverpod/Bloc 属于过度设计。`ValueNotifier` 只用于全局 `ThemeMode` 一个状态 |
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
| `lib/features/*/presentation/` | 五大页面与页面私有 widget | → `design_system/`, `shared/`, `*/mock/` |
| `lib/features/*/mock/` | **明确标记 DEMO ONLY** 的演示数据 | 只被同模块页面引用 |
| `lib/shared/models/` | 跨模块展示模型（任务、事件、消息、课程） | 纯数据，无 UI 依赖 |
| `lib/shared/widgets/` | 预留的跨模块共享 widget 位置 | — |

**依赖原则**：`design_system` 不 import `features`；`features/A` 不 import `features/B/presentation`；
首页统计通过 `dashboard/mock/dashboard_mock_data.dart` 聚合任务与日历的演示数据，
而不是自己再硬编码一份。

---

## 四、导航系统设计

### 4.1 唯一的 Scaffold 与底部导航

```
MaterialApp
└── AppShell (唯一 Scaffold)
    ├── PopScope               # Android 返回键
    ├── AppShellScope          # InheritedWidget，向下提供 switchTab
    ├── body: IndexedStack    # 五个主页面常驻，保留滚动/筛选状态
    └── bottomNavigationBar: AppBottomNavigation
```

`AppScaffold` **刻意不创建 Scaffold、也不创建底部导航**，它只负责状态栏样式、
SafeArea、统一标题区、宽屏限宽居中和把剩余空间交给页面的可滚动 body。
这样避免嵌套 Scaffold 造成的键盘遮挡、SnackBar 冲突和重复导航栏。

### 4.2 跨页面切栏

首页"点击待办概览 → 任务页"这类跳转，页面通过
`AppShellScope.maybeOf(context)?.onSwitchTab(AppTab.tasks)` 请求切栏，
不需要全局事件总线，也不把 Shell 的 State 层层下传。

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

- 页面局部状态（筛选、搜索词、选中日期、视图模式）→ `StatefulWidget` 的 `setState`。
- 唯一全局状态（主题模式）→ `AppConfig.themeMode`（`ValueNotifier<ThemeMode>`），
  `TaskFlowApp` 用 `ValueListenableBuilder` 重建 MaterialApp，切换即时生效。
- 页面四种状态统一由 `AppStateView`（`normal / empty / loading / error`）承载。
  项目一没有真实异步数据源，因此只有 `normal / empty` 会真实出现；
  `loading / error` 分支已实现并在 `TaskDetailPage` 参数缺失时使用 `error`，
  **不伪装成"正在加载真实数据"**。

---

## 六、演示数据规范

- 全部集中在 `features/*/mock/*_mock_data.dart`，文件头有 `⚠️ 演示数据（DEMO ONLY）` 标识。
- 日期以 `DateTime.now()` 为基准相对生成，避免写死日期几天后全变逾期。
- 页面里统一显示「演示数据」标签，未实现的动作统一用 `AppFeedback` 给明确反馈，
  统一文案来自 `AppStrings.comingSoon` / `AppConfig.placeholderMessage`。
- **绝不把 mock 当真实数据**：新建任务、导入消息、归档、删除等操作只做表单校验与演示反馈，不落库。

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
| 课程 / 考试数据 | `features/calendar/data` + `domain` | ❌ |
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
| `IndexedStack` 常驻五页 | 切换后保留滚动位置与筛选状态 | 五个页面常驻内存，本项目页面都很轻，可接受 |
| 主题用 `ThemeExtension` | 让深色模式与主题设置成为真功能 | 组件必须统一用 `context.palette`，不能硬编码颜色 |
| 只装 commandline-tools，不装 Android Studio | 无人值守、无需 GUI 交互即可构建 APK | 无法做模拟器真机验证，已如实记录 |
| Release 用 debug 签名 | 保证"能直接安装" | 上架前必须换正式签名 |
