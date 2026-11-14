# TaskFlow Offline 1.0 — 开发记录

> 项目一：基础框架与 UI 系统 ｜ 开发日期：2026-11-14 ｜ 主开发：WorkBuddy

---

## 阶段一：开发环境搭建

### 环境检查（开工前的真实结果）

按策划案 3.1 逐项检查，结论是**这台机器一行 Flutter 都跑不了**：

| 检查项 | 结果 | 影响 | 处理 |
|---|---|---|---|
| Flutter / Dart SDK | 均未安装（PATH 无） | 阻断全部 | 下载 Flutter 3.47.9 stable zip |
| JDK | 未安装 | 阻断 Gradle | 下载 Temurin 17.0.21+9 |
| Android SDK | 未安装（无 ANDROID_HOME） | 阻断 APK 构建 | 下载 commandline-tools，装 platform/build-tools |
| Android Studio | 未安装 | 不影响命令行构建 | 用 commandline-tools 替代 |
| VS Code | PATH 中无 | 不影响构建 | 记录为遗留项 |
| 模拟器 / 真机 | 无 | **无法做真机验证** | 如实记录，改用多尺寸 widget test |
| Git | 2.55.0 可用 | 无 | 用于最终提交 |
| 网络 | 6 个下载源全部 HTTP 200 | 无 | 仅开发期使用 |

工作区 `C:\Users\Mensa\Desktop\taskflow` 开工前**完全为空**，没有需要保留或覆盖的旧工程。

### 实际安装动作

- 工具链统一放在 `C:\Users\Mensa\dev\toolchain\`，**不改系统 PATH、不改注册表**。
- Flutter SDK 1.9 GB + JDK 183 MB + cmdline-tools 147 MB，用国内镜像下载后解压。
- `sdkmanager` 12.0 无人值守安装：`platform-tools 37.0.1`、`platforms;android-35/36`、
  `build-tools;35.0.0/36.0.0`。
- `flutter create --platforms=android` 生成 Android 骨架，只拷贝 `android/`、`.metadata`、`.gitignore`，
  保留自己写的 `lib/`，不覆盖用户文件。

### 版本决策

**选 3.47.9 / Dart 3.13.7，而不是刚发布的 3.50.0**：策划案要求"不盲目追新、组合要验证过"。
3.47.9 是 3.47 分支最后一个 hotfix，模板固定 Gradle 9.3.1 / AGP 9.1.0 / Kotlin 2.4.0 / JDK 17，
互不冲突。版本组合记录在 `architecture.md`。

### 阶段产物与遗留

- ✅ Flutter 工程、环境配置记录、五大文档骨架。
- ⚠️ 没有真机/模拟器，无法提供"首次运行截图"与真机安装验证，这一条**没有虚报**。

---

## 阶段二：工程目录与基础架构

- 建立策划案规定的完整目录（含 `assets/{images,icons,fonts}/`、`docs/`、`lib/` 分层、`test/`）。
- 设计系统：`colors.dart`（`AppPalette` ThemeExtension，浅/深双色板）、`typography.dart`、
  `spacing.dart`、`radius.dart`。
- `app_theme.dart` 构建 Material 3 主题 + 注入色板 + 状态栏样式；`app_config.dart` 存包名/版本/全局主题状态。
- 导航：`AppShell`（唯一 Scaffold + IndexedStack + PopScope）、`AppShellScope`（InheritedWidget）、
  `AppBottomNavigation`、命名路由表 `AppNavigation`。
- `AppScaffold` 统一页面骨架（状态栏 / SafeArea / 标题区 / 限宽居中）。
- `pubspec.yaml` **零第三方依赖**（只有 flutter / flutter_test / flutter_localizations，全是 SDK 自带）。

**技术优化**：策划案允许"必要的技术优化"。把色板做成 `ThemeExtension` 而非静态常量，
是为了让「主题设置」成为真功能、同时把 Android 深色模式真正适配，而不是一个没反应的入口。

---

## 阶段三：五大核心页面

按策划案顺序完成：

| 页面 | 文件 | 关键实现 |
|---|---|---|
| 首页 | `dashboard_page.dart` + 4 个 widgets | 品牌头、2×2 概览、重要事项（颜色/标签区分）、今日课程、快捷操作、四种跳转 |
| 日历 | `calendar_page.dart` + `month_grid.dart` + `view_switcher.dart` | 真实月份切换、日期选中、月/周/日三视图、事件区随选择变化、空状态、事件详情弹窗 |
| 收集箱 | `inbox_page.dart` + `inbox_message_card.dart` | 总数/待处理统计、搜索、5 种状态筛选、卡片详情面板、手动导入、空状态 |
| 任务 | `tasks_page.dart` | 搜索、5 种状态筛选 + 5 种分类筛选、任务卡片、详情跳转、新建入口 |
| 我的 | `profile_page.dart` + `settings_tile.dart` + `settings_pages.dart` | 三组设置入口、真实主题切换、关于页、全部入口有明确行为 |

演示数据统一放 `features/*/mock/`，文件头标 `⚠️ 演示数据（DEMO ONLY）`；
首页统计从任务/日历 mock **聚合**，不重复硬编码一份。

---

## 阶段四：通用组件库

完成策划案第七部分全部 15 个组件，另加 3 个：

- 新增 `AppFilterChip`（收集箱/任务/两个表单共用，避免两页各写一套筛选标签）。
- 新增 `AppStateView`（normal/empty/loading/error 四态统一容器）。
- 新增 `AppFeedback`（统一"尚未开放"/"演示模式"反馈，避免每个页面各写 SnackBar）。

组件复用矩阵见 `component_guide.md`，`AppCard / SectionHeader / StatusTag / AppTextField /
AppFilterChip / AppBottomSheet / EmptyState` 都在 3 个以上页面复用。

**实施顺序说明**：策划案把"页面"排在阶段三、"组件"排在阶段四，但页面天生依赖组件。
实际按"设计系统 → 组件 → 页面"实现，阶段交付格式仍按策划案六阶段组织，避免先写页面再大范围重构。

---

## 阶段五：页面交互完善

- 底部导航切换（IndexedStack 保留页面状态）。
- 日历：上/下月、点击日期、周/日视图切换、回到今天、事件详情底部面板。
- 收集箱/任务：搜索实时过滤、筛选实时改变列表、清除筛选、清空按钮。
- 表单占位页：必填校验、字数校验、日期选择器、来源/分类/优先级选择、提交演示反馈。
- 任务详情：`ConfirmDialog` 删除确认 → 明确提示"演示模式未删除"。
- 安卓返回键：非首页先回首页，首页再按退出；子页面正常 pop。
- 所有未实现入口统一走 `AppFeedback.comingSoon()` 或 `PlaceholderPage`，
  文案统一"该功能将在后续版本开放"，**不伪装成已完成功能**。

---

## 阶段六：测试与最终交付

实际执行的命令与结果见 `docs/test_report.md`。

---

## 遇到的问题与修复（全部真实记录）

| # | 问题 | 原因 | 修复 |
|---|---|---|---|
| 1 | 首轮 `flutter analyze` 报 11 个问题 | 缺 `services.dart` import、`FontWeight.w650` 不存在、`const EmptyState` 带动态参数、`case '/'` 与 `AppRoutes.shell` 重复、5 处未使用 import/变量 | 逐条修复，第二轮 `No issues found!` |
| 2 | `flutter test` 报 `Invalid WebSocket upgrade request` | 本机 `HTTP_PROXY/HTTPS_PROXY` 代理拦截了 flutter_tester 的本地 WebSocket | 测试时用 `env -u HTTP_PROXY ... NO_PROXY=localhost,127.0.0.1 flutter test` |
| 3 | PowerShell `Add-Type` 生成图标被安全策略拦截 | 策略禁止运行时编译/加载 .NET 代码 | 改用纯 Node.js 标准库（zlib + CRC32）手写 PNG 编码器生成 5 个密度图标 |
| 4 | 一个 widget test 的 finder 歧义（3 个 GestureDetector 都含"已完成"） | 测试定位器写得太宽 | 改为 `find.widgetWithText(AppFilterChip, '已完成')` |
| 5 | `IconButton.color` 潜在弃用风险 | Flutter 新版本 API 变化 | 改为把颜色放在 `Icon(...)` 上 |
| 6 | `int.compare` 不存在的排序写法 | 笔误 | 改为显式比较 `date` 再比较 `startLabel` |
| 7 | `AppConfig.minSdkVersion` 初值 23 与模板实际 24 不一致 | 先写了估计值 | 查 `FlutterExtension.kt` 确认 compile 36 / min 24 / target 36 后对齐 |

---

## 未解决 / 需用户操作的事项

1. **真机或模拟器验证**：当前无设备，未做真机安装与实拍。
   需要你开启手机「USB 调试」并连上电脑，或安装 Android Studio 后创建模拟器，
   然后执行 `flutter devices` 与 `flutter install`（命令见 README）。
2. **Android Studio / VS Code**：未安装，不影响本次交付的 APK；如需图形化调试请自行安装。
3. **正式签名**：Release APK 用模板的 debug 签名，能装能用；上架前需替换正式 keystore。

---

## 版本提交

最终 Git 提交记录见仓库 `git log -1`，提交内容包含全部源码、Android 工程、文档与测试。
