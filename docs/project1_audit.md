# 项目一（基础框架与 UI 系统）交付自查

> **2026-11-18 更新：本报告的 4 个缺口已在 V2.4 全部关闭。**
> 任务编辑 ✅（复用 `QuickAddSheet` 的编辑模式）、无入口的 `TaskFormPage` ✅（已删除）、
> 首页重要事项 / 今日待办直达 ✅、PRD 导航口径 ✅。
> 项目一正式收口，2.4.0+18；逐条证据见 `docs/acceptance_checklist_v2.4.md`。
> 下面正文保留自查当时的样子，不回头改写——它记录的是「当时的判断」。


> 对照需求给出的九项内容逐条核查，命令与数字都是现场跑出来的，不是凭印象。
> 核查日期：2026-11-18 ｜ 版本 `2.3.0+17` ｜ 核查方式：读代码 + 跑测试 + 装包看屏

## 零、一句话结论

**九项里 9 项都有落地物，但其中 3 项带边界、2 项有明确缺口**（见第四节）。
不缺「框架」，缺的是「框架里该长但还没长的肉」——任务编辑、几个管理入口。

| 项 | 内容 | 状态 | 一句话 |
|---|---|---|---|
| 1 | Flutter 工程初始化 | ✅ 完成 | 86 个 dart 文件 / 17,445 行，零第三方依赖 |
| 2 | 页面结构 | ✅ 完成 | 分层清晰：app / core / design_system / navigation / features / shared |
| 3 | 四大一级菜单 | ⚠️ 完成但有偏差 | 实现是四栏，PRD 写的是五栏（策划案 V2.0 改的） |
| 4 | 首页及其二级页面入口 | ⚠️ 基本完成 | 8 类入口都通，1 处偏弱（重要事项不进详情） |
| 5 | 主题系统 | ✅ 完成 | 浅色 / 深色 / 减少动画 / 字体放大，全部可切 |
| 6 | 通用 UI 组件 | ✅ 完成 | 22 个文件 / 31 个组件类，跨 3+ 页面复用 |
| 7 | 页面基础交互 | ⚠️ 基本完成 | 动效、撤销、滑动、返回键都有；**任务编辑是占位** |
| 8 | 模拟数据和占位状态 | ✅ 完成 | 演示数据 + 12 处明确占位，没有一处假装已完成 |
| 9 | 基础 APK 构建 | ✅ 完成 | `2.3.0+17`，51 MB，无 INTERNET 权限，模拟器装得上 |

---

## 一、逐项核查（带证据）

### 1. Flutter 工程初始化 ✅

| 核查项 | 结果 |
|---|---|
| 工程可构建 | `flutter analyze lib test` → No issues found（26.9s） |
| 依赖 | `pubspec.yaml` 只有 `flutter` + `flutter_localizations`，**第三方 0 个** |
| 入口 | `main.dart` 只做三件事：绑引擎、锁竖屏、`runApp` |
| Android 配置 | `compileSdk 36 / minSdk 24 / targetSdk 36`，`applicationId cn.edu.cumt.taskflow`，`android:label="TaskFlow"`，品牌图标 `@mipmap/ic_launcher` |
| 中文与本地化 | `flutter_localizations` + `supportedLocales [zh_CN, en_US]`（日期选择器等 Material 组件跟着中文） |
| 资源目录 | `assets/{images,icons,fonts}` 已建（本版未用，留给后续） |
| 工程脚本 | `tools/build_apk.sh`（签名判断 + 哈希）、`tools/test.sh`（摘代理） |

> 坑的记录：本机 `HTTP_PROXY` 常驻会让 `flutter_tester` 连不上 127.0.0.1，
> 表现为「所有用例在 loading 阶段失败」。所以约定**必须走 `./tools/test.sh`**。

### 2. 页面结构 ✅

```
lib/  86 个文件 / 17,445 行
├── app/            根组件、主题、静态配置
├── core/           常量、日期工具、应用级时钟、错误抽象
├── navigation/     路由表、AppShell、导航配置
├── design_system/  色板/字体/间距/圆角 + 22 个组件文件
├── features/       9 个业务模块（workbench / dashboard / ai_assistant /
│                   quick_add / calendar / inbox / tasks / profile）
└── shared/         跨模块模型（TaskItem / CalendarEvent / Inbox* / MessageOrigin）
```

分层规则是**单向**的：`features` 可以依赖 `design_system` 与 `shared`，
`design_system` 不反向依赖任何 `features`。这条在 `docs/architecture.md` 有记录，
也是「组件能跨页复用」的前提。

### 3. 四大一级菜单 ⚠️（实现四栏，PRD 写五栏）

实现（`lib/navigation/navigation_config.dart`）：

```dart
enum AppTab { workbench, calendar, aiAssistant, profile }
enum WorkbenchTab { overview, tasks, inbox }   // 工作台内部三个 Tab
```

| 一级栏目 | 内容 |
|---|---|
| 工作台 | 概览 / 任务 / 消息（三个 Tab，`IndexedStack` 保状态） |
| 日历 | 月 / 周 / 日 三视图 + 四类事件 + 拖动 |
| AI 助手 | 四条预设指令 + 四类结构化卡片 + 模拟流式 |
| 我的 | 数据管理八格 + 设置 + 关于 |

**偏差说明**：`PRD.md` 第 42 行写的是「五个底部导航入口：首页 / 日历 / 收集箱 /
任务 / 我的」。V2.0 按 TF-01 UI/UX 策划案把收集箱与任务收进工作台、新增 AI 助手栏，
`docs/architecture.md` 第 5 行与 `历史版本/README.md` V2.0.0 条目都记了这次调整，
但 **PRD 原文没同步**——这是文档漂移，不是实现缺漏。

### 4. 首页及其二级页面入口 ⚠️

首页（`dashboard_page.dart`）共 8 类可点区域，逐个核过：

| 区域 | 点下去到哪 | 真实吗 |
|---|---|---|
| 进度环 | 任务 Tab / 日历栏 | ✅ |
| 重要事项（横滑卡） | **任务 Tab（列表顶部）**，不定位到那一条 | ⚠️ 偏弱 |
| 待处理消息四格 | 工作台消息 Tab **并带上对应筛选** | ✅ |
| 快捷操作宫格 | 快速添加面板（任务 / 考试 / 个人安排）、录入消息 | ✅ |
| 今日日程时间轴 | 事件详情面板（→ 关联任务 → 标记完成） | ✅ |
| 今日待办 | 勾选完成 / 进任务 Tab | ✅ |
| AI 助手卡 | 我的页 | ✅ |
| 查看全部 | 对应列表 | ✅ |

二级页面清单：任务详情、任务表单（占位，**无入口**，见第四节）、导入消息、主题设置、
关于、通用占位页。消息详情与日历事件详情做成**底部面板**而不是新页面——这是刻意的，
点开不用离开上下文，返回不用按两次。

### 5. 主题系统 ✅

| 能力 | 实现 |
|---|---|
| 浅色 / 深色 / 跟随系统 | `AppConfig.themeMode`（`ValueNotifier`）驱动整个 `MaterialApp` 重建，我的页可切 |
| 色板 | `ColorScheme` 手写（不 `fromSeed` 近似），主色 `#2563EB`，深浅两套 |
| 字体 | `TextTheme` 六级 + `AppTypography` 语义取用 |
| 间距 / 圆角 | 4pt 网格 `AppSpacing`、`AppRadius` |
| 阴影 | 浅色 4% 柔投影，**深色完全禁用**（靠 1px 边框分层的规范） |
| 减少动画 | 跟随系统 `disableAnimations`，勾选动效跳过位移但仍给状态反馈 |
| 字体放大 | `screen_adaptation_test` 在 1.35 倍下遍历五大页面 |
| 对比度 | `contrast_test` 用 WCAG 公式逐对断言，深浅两套全部 ≥4.5:1（图形 ≥3:1） |

### 6. 通用 UI 组件 ✅

`lib/design_system/components/` 22 个文件、31 个组件类，按用途分：

- **容器**：`AppScaffold`、`AppCard`、`AppBottomSheet`
- **按钮**：`PrimaryButton`、`SecondaryButton`
- **输入**：`AppTextField`、`AppSearchField`、`AppFilterChip`、`AppSegmentedControl`
- **业务卡**：`TaskCard`、`EventCard`、`InboxMessageCard`、`SwipeConfirmCard`、`ProgressRing(+Summary)`
- **AI 卡五件套**：`AiResponseCard` / `AiTaskQueryCard` / `AiStudyPlanCard` / `AiAnalysisCard` / `AiActionConfirmCard`
- **反馈**：`AppFeedback`、`ConfirmDialog`、`StatusTag`、`SectionHeader`
- **状态**：`EmptyState`、`LoadingView`、`ErrorView`、`AppStateView`、`PlaceholderPage`
- **导航**：`AppBottomNavigation`

复用矩阵在 `docs/component_guide.md` 第三节：`AppCard` / `PrimaryButton` /
`AppBottomSheet` / `EmptyState` 都在 ≥3 个页面使用。

### 7. 页面基础交互 ⚠️

真的能操作的（都有测试）：

| 交互 | 落点 |
|---|---|
| 栏目切换 | 240ms + 14dp 方向感知位移 + 淡入，`IndexedStack` 保状态 |
| 任务勾选 | 三段式（圆环反馈 → 停留 600ms → 收起归组），可撤销 |
| 左滑删除 | 停在 88dp 触发位 → 确认框 → 删除 → 3 秒撤销（任务与消息同一套手感） |
| 右滑消息转任务 | 确认面板（可改任务名 + 识别截止时间）→ 写入共享数据源 |
| 搜索 / 筛选 | 两个搜索框合成 `AppSearchField`；筛选与统计共用 `InboxFilter.matches()` |
| 面板 | 统一 `AppBottomSheet`（键盘自适应 + 高度上限） |
| 返回键 | 非工作台先回工作台 → 工作台内非概览先回概览 → 再退出 |
| 空状态 | 6 处真实空态（无任务 / 无消息 / 无日程…） |

**缺口**：任务的「编辑」是占位（详情页点「编辑任务」只提示开发中）。
`task_form_page.dart` 里其实有一个字段齐全的表单，但**没有接任何入口**，
提交也只给演示反馈、不写数据——等于半成品放在仓库里。

### 8. 模拟数据和占位状态 ✅

| 数据源 | 内容 |
|---|---|
| `demo_task_store` | 10 条任务，覆盖未设截止 / 全天 / 已逾期 / 已完成 / 高优先级 |
| `demo_inbox_store` | 10 条消息，六种状态 + 九种来源形态（含缺字段） |
| `demo_calendar_store` | 任务事件从任务表**派生**（不双写），另有考试 / 个人安排 / 学习计划 |
| `ai_mock_data` | 四条预设指令的关键词规则，命中不了就直说「处理不了」 |

占位状态（点开明确告诉你「没做」，**不假装**）：

- 数据管理八格：任务 / 考试 / 消息 是真数字；聊天记录 / 偏好记忆 / 附件空间 /
  回收站 / App 数据 写「暂不可用」；
- 设置里 8 项走 `PlaceholderPage`：AI 模型管理、学习偏好、AI 自动化、通知监听权限、
  提醒与通知、数据管理、隐私与安全、帮助与已知限制；
- 全应用统一标识「演示数据」，快速添加面板底部固定写「退出后不保存」。

> 一处设计取舍要说明：`LoadingView` / `ErrorView` 组件齐全，但只有任务详情页用到
> 一次。因为演示数据是**同步内存数据**，没有真实网络或数据库等待，硬塞骨架屏
> 反而是作假。等接 SQLite（项目二）再启用。

### 9. 基础 APK 构建 ✅

```bash
$ aapt2 dump badging dist/TaskFlow-v2.3.0-internal.apk
package: name='cn.edu.cumt.taskflow' versionCode='17' versionName='2.3.0'
minSdkVersion:'24'  targetSdkVersion:'36'
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'   # 仅此一条，无 INTERNET
```

- 大小 53,504,706 字节（51.0 MB），SHA-256 `32306C15…49C62`；
- 签名 `CN=Android Debug`（内部测试用；`flutter build apk --release` 在缺
  `key.properties` 时**故意失败**，防止 debug 包冒充正式包）；
- 已装到 AVD `tf_test`（API 34 / 1080×2400）跑通，22 张截图在 `docs/screenshots/`；
- 17 个历史版本归档在 `历史版本/`，逐个校验过哈希。

---

## 二、自动化测试覆盖

`./tools/test.sh --concurrency=1` → **255 条全绿**（1 分 47 秒），25 个测试文件。
覆盖面：

| 类别 | 代表用例 |
|---|---|
| 设计系统 | 令牌一致性、对比度（WCAG 公式 40 对）、1.35 倍字体三档分辨率 |
| 导航 | 四栏切换、过渡契约 240ms、返回键行为、状态保留 |
| 任务 | 增删改查、勾选三段式、左滑确认、截止三态语义（本版新增 8 条） |
| 消息 | 六态流转、七筛选计数、转任务、归档、来源四字段与占位词 |
| 日历 | 四类事件、派生一致性、拖动吸附、冲突提示 |
| 跨页一致 | 任务改动 → 首页/日历/概览同步；跨分钟与跨天刷新 |
| 数据管理 | 八格数字、清理演示数据、版本号一致性 |

---

## 三、与 PRD 的三处偏差（都是记录过的，不是遗漏）

| 偏差 | PRD 写法 | 实际 | 记录位置 |
|---|---|---|---|
| 导航栏数量 | 五个（首页/日历/收集箱/任务/我的） | 四个（工作台/日历/AI 助手/我的） | `docs/architecture.md` 第 5 行、`历史版本/README.md` V2.0.0 |
| 状态管理 | 指定 Riverpod | `ChangeNotifier` + `ValueNotifier`（零依赖） | `docs/architecture.md` 5.1（偏差声明） |
| 日历分类 | 四类（考试/课程/任务/个人） | 四类（考试/任务/个人安排/学习计划，去掉课程） | `docs/design_decisions.md` 决策 4 |

三处都是**后续策划案覆盖 PRD**，代码与文档一致；不一致的只有 PRD 原文没改。

---

## 四、真实缺口清单（按影响排序）

| # | 缺口 | 影响 | 属于项目一还是后续 |
|---|---|---|---|
| 1 | **任务编辑是占位**：详情页点「编辑任务」只提示开发中 | 建错了只能删了重建 | 项目一（应补） |
| 2 | **`task_form_page.dart` 是死代码**：字段齐全但无入口、提交不写数据 | 维护者会以为已有编辑能力 | 项目一（该删或该接） |
| 3 | 首页「重要事项」点击只切到任务 Tab，不打开那条任务 | 多点一次，且列表长时要自己找 | 项目一（小） |
| 4 | 12 处入口是占位页（AI 模型管理 / 通知监听 / 提醒 …） | 点开只有说明 | 属于项目五~九，**写清即可** |
| 5 | `LoadingView` / `ErrorView` 基本没用上 | 无实际影响（数据是同步的） | 项目二接数据库后再启用 |
| 6 | 真机仍未验证；TalkBack 未走完整流程 | 手感与厂商 ROM 差异未知 | 交付风险，非功能缺失 |
| 7 | PRD 原文未同步导航栏数量 | 新人读 PRD 会以为少做了一栏 | 文档问题，一句话能补 |

---

## 五、给你的三个选择

**A. 就这样收口，进入项目二（本地数据库）**
把第 2 条死代码删掉、第 1 条写进已知限制，然后开工 SQLite。
好处：项目一的框架已经够撑起后面九个项目，早一天进数据库早一天有真数据。

**B. 花半天补任务编辑（推荐）**
新建/编辑共用 `TaskFormPage`，接上详情页「编辑任务」入口，顺带把死代码变活代码。
好处：项目一的功能闭环真正做到「增删改查」，后面项目三不用回头补地基。
代价：多 1 个版本（`2.4.0`）、约 10 条新测试。

**C. 先修文档与三处小缝**
同步 PRD 导航描述、删死代码、让「重要事项」直达任务详情。
好处：半天内让「文档 = 代码」；代价：功能上没变化。

我的建议是 **B + C 合并做一版**：反正要动 `TaskFormPage`，顺手把入口、文档、
首页直达一起改掉，一个版本解决三件事。
