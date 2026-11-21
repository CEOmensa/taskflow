# TaskFlow UI 设计规范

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
>   清单 / 概览 / 日历 / 消息关联全部是它的只读投影。
> - **AI 接管**：本地关键词规则，不联网、不读通知、不申请权限，
>   设置与草稿只在本次运行会话内有效。
> - **仍然没有**：真实数据库与持久化、真实通知监听、本地 AI 模型、云同步。
>
> 本文中凡与上述五条冲突的描述，属于**历史版本**，不要当成当前行为。


> 依据《TaskFlow Offline 1.0 UI/UX 视觉与交互设计规范 V1.0》落地的实施文档。
> 视觉定位：**「理性科技，温和效率」**（Rational Tech, Gentle Efficiency）。
> 方向：**现代模块化卡片风（Modern Card-UI）+ 品牌专属「深蓝紫」科技色**。
> **所有数值集中定义在 `lib/design_system/`，页面不得自行写色值或魔法数字。**

---

## 一、整体视觉方向

- 品牌主色：**深蓝紫（Indigo）**，`#4F46E5`（浅）/ `#6366F1`（深）。
- 层次靠 **微色差背景 + 柔和投影 + 字重** 建立（浅色），深色靠 **表面色阶 + 1px 边框**。
- 卡片统一 `Surface` 底 + 16dp 圆角 + 16dp 内边距。
- 信息层级：Display → Page Title → Section Title → Card Title → Body → Caption。
- 状态用 **语义色 + 文字标签** 双重编码，不只靠颜色（兼顾色觉差异用户）。

---

## 二、色彩系统（Color Tokens）

### 2.1 色板（规范第 4 节，浅色 / 深色）

| 角色 | 浅色值 | 深色值 | 用途 |
|---|---|---|---|
| Primary | `#4F46E5` Indigo600 | `#6366F1` Indigo500 | 主按钮、选中态、AI 核心元素 |
| Primary Container | `#E0E7FF` Indigo100 | `#312E81` Indigo900 | 次要高亮背景、选中卡片底色 |
| Background | `#F8FAFC` Slate50 | `#0F172A` Slate900 | 页面底层背景 |
| Surface | `#FFFFFF` | `#1E293B` Slate800 | AppCard、底部导航、弹窗 |
| Text Primary | `#0F172A` Slate900 | `#F8FAFC` Slate50 | 标题、主要正文 |
| Text Secondary | `#64748B` Slate500 | `#94A3B8` Slate400 | 辅助说明、时间、未选中图标 |
| Divider/Border | `#E2E8F0` Slate200 | `#334155` Slate700 | 分割线、输入框默认边框 |
| Success | `#10B981` Emerald500 | `#059669` Emerald600 | 完成任务、成功提示 |
| Warning (Exam) | `#F59E0B` Amber500 | `#D97706` Amber600 | 考试倒计时、高优任务 |
| Error (Overdue) | `#EF4444` Red500 | `#DC2626` Red600 | 逾期任务、错误提示 |

### 2.2 颜色的四种角色（2026-11-14 重构）

早期版本把「填充色」直接当「文字色」用，结果黄色标签在浅紫底上只有 **1.74:1**、
绿色 **2.06:1**，远低于 WCAG AA 的 4.5:1。现在每个语义色都拆成四个角色：

| 角色 | 字段 | 用途 | 要求 |
|---|---|---|---|
| 填充 | `success` / `warning` / `danger` / `info` / `exam` / `brand` | 色条、滑动底色、实心块 | 图形 3:1 |
| 实心底 | `brandFill` / `dangerFill` | 主按钮、选中筛选标签（其上白字） | 文字 4.5:1 |
| 前景文字 | `brandInk` / `successInk` / `warningInk` / `dangerInk` / `infoInk` / `examInk` | 写在卡片上的彩色文字、优先级色条、事件圆点 | 4.5:1（文字）/ 3:1（图形） |
| 标签对 | `xxxSoft` + `onXxxSoft` | `StatusTag` 底色 + 文字 | 4.5:1 |

**实测对比度（`test/contrast_test.dart` 逐对断言，共 40 项）**

| 组合 | 浅色 | 深色 |
|---|---|---|
| 成功标签 文字/底色 | 6.78:1 | 7.58:1 |
| 警告标签 文字/底色 | 6.37:1 | 7.28:1 |
| 错误标签 文字/底色 | 6.80:1 | 6.93:1 |
| 信息标签 文字/底色 | 7.15:1 | 7.29:1 |
| 考试标签 文字/底色 | 7.57:1 | 7.89:1 |
| 品牌标签 文字/底色 | 8.06:1 | 7.66:1 |
| 主按钮 白字/`brandFill` | 6.29:1 | 6.29:1 |
| 危险按钮 白字/`dangerFill` | 4.83:1 | 4.83:1 |
| 次要文字/卡片 | 4.76:1 | 5.71:1 |

> 深色主题的 `brand`(`#6366F1`) 只用于图标等图形元素（对卡片 3.27:1 ≥ 3:1）；
> 一旦作为**文字**出现，必须换 `brandInk`(`#A5B4FC`，7.34:1)。

### 2.3 实现方式

- `ColorScheme` 承担 Flutter 标准颜色角色（primary / surface / error / outline）。
- `AppPalette extends ThemeExtension<AppPalette>` 承担项目语义角色
  （成功 / 警告 / 考试 / 标签对 / Ink）。
- 两者主色指向同一色值（`brand == colorScheme.primary`），不维护两套会漂移的色板。
- 改 `lib/design_system/colors.dart` 一处，五个页面与全部组件同时生效。

### 2.4 状态色映射

| 状态 | 色调 | 中文标签 |
|---|---|---|
| 待完成 / 信息提示 | info（蓝） | 待完成 |
| 已完成 / 已转任务 | success（绿） | 已完成 / 已转任务 |
| 即将截止 / 待处理 / 中优先级 | warning（黄） | 即将截止 / 待处理 |
| 已逾期 / 删除 / 高优先级 | error（红） | 已逾期 / 删除 |
| 考试 | exam（紫） | 考试 |

所有状态均「颜色 + 文字」双编码：任务卡同时显示「高/中/低优先级」文字，
收集箱 AI 状态带文字说明，不只靠颜色区分。

**日历只有两种事件色**（第十一轮）：紫 = 考试、黄 = 任务。图例、月视图圆点、
事件卡片左侧色条、首页时间轴共用这两个颜色。「课程」的蓝色与「个人」的绿色
不再是事件分类色——`info` 与 `success` 仍用于任务状态等信息表达，但不再出现在
日历事件上。

---

## 三、字体系统（Typography）

**不指定 `fontFamily`**：Android 默认字体栈自动回退到系统中文字体
（Roboto / Noto Sans CJK）。数字通过 `FontFeature.tabularFigures()` 强制等宽。

| 层级 | 方法 | 字号 | 字重 | 行高 | 用途 |
|---|---|---|---|---|---|
| Display | `AppTypography.display` | 32 | 700 | 1.2 | 大数据展示（距考试 12 天） |
| Page Title | `.pageTitle` | 24 | 700 | 1.3 | 页面大标题 |
| Section Title | `.sectionTitle` | 18 | 600 | 1.4 | 模块标题 |
| Card Title | `.cardTitle` | 16 | 500 | 1.4 | 任务名、事件名 |
| Body | `.body` | 14 | 400 | 1.5 | 正文、摘要 |
| Caption | `.caption` | 12 | 400 | 1.2 | 时间、说明、导航文字 |

兼容保留：`brand`（→pageTitle）、`overline`（→caption 加粗）、
`number`（→display）、`numberSmall`（16/700）、`bodyStrong`（14/600）。

---

## 四、间距与圆角（Spacing & Radius）

**4pt 倍数网格系统**（规范第 6 节），杜绝魔法数字。

| 令牌 | 值 | 用途 |
|---|---|---|
| `AppSpacing.page` | 20 | 页面左右边距 |
| `.cardPadding` | 16 | 卡片内边距 |
| `.cardGap` | 12 | 卡片之间 |
| `.sectionGap` | 24 | 模块之间 |
| `.titleContentGap` | 12 | 标题与内容之间 |
| `.itemGap` | 8 | 列表项之间 |
| `.xs/.s/.m/.l/.xl/.xxl/.xxxl` | 4/8/12/16/20/24/32 | 通用刻度 |
| `.buttonHeight` | 48 | 按钮 |
| `.bottomNavHeight` | 64 | 底部导航内容高度 |
| `.maxContentWidth` | 600 | 宽屏限宽居中 |

| 圆角令牌 | 值 | 用途 |
|---|---|---|
| `AppRadius.sm` | 8 | 标签、复选框 |
| `.md` | 12 | 按钮、输入框 |
| `.lg` | 16 | 标准卡片、底部面板 |
| `.sheet` | 24 | 底部弹窗顶部圆角 |

### 阴影（规范第 6/17/18 节）

- 浅色：`Y=4, Blur=12, Black(4%)` 柔和投影，建立 Z 轴深度（`AppTheme.shadows`）。
- 深色：**完全禁用阴影**，靠 1px 边框（`#334155`）+ 表面色阶区分层级。

---

## 五、页面布局规范

- 五个主页面统一用 `AppScaffold`：状态栏样式、`SafeArea`、统一标题区、
  `LayoutBuilder` 限宽居中、剩余空间交给页面 body。
- 页面 body 一律可滚动 `ListView`，底部留呼吸区。
- 首页用自定义问候区（规范第 9 节）：问候语 + 日期 + 头像入口。
- 首页视觉重心：**AI 状态卡**（Primary Container 底 + 雷达图标）→ 横向概览 →
  横向时间轴 → 今日待办（TaskCard）→ **AI 助手 FAB**（右下角微发光）。

---

## 六、底部导航（规范第 8 节）

- 全 App 唯一，`AppShell` 挂载；高度 64 + 系统安全区，顶部 1px 分割线。
- 图标 **线性 ↔ 面性** 无缝切换，文字 `Text Secondary → Primary`，**不做胶囊底、不做放大跳跃**。
- 五个图标固定：首页 / 日历 / 收集箱 / 任务 / 我的（outline ↔ rounded 两态）。
- 10% 透明度 Ripple，`SafeArea` 避开手势区域。

---

## 七、卡片 / 按钮 / 输入框 / 标签规范

### 卡片 `AppCard`
浅色：`Surface` 底 + 16dp 圆角 + 4% 柔投影（无描边）；深色：`Surface` 底 + 1px 描边（无阴影）。
支持 `onTap`、自定义 `padding/margin/backgroundColor/borderColor`。

### 按钮
| 组件 | 样式 | 高度 |
|---|---|---|
| `PrimaryButton` | 品牌色实心、白字、12dp 圆角、16sp 加粗 | 48 |
| `SecondaryButton` | Primary Container 底 + Primary 文字 | 48 |
| `dangerous: true` | 主按钮红底 / 次按钮红软底 | — |

### 输入框 `AppTextField`
`Surface` 填充 + `Divider` 描边 + 12dp 圆角；聚焦变 `Primary`；错误变 `Error`。
支持 `onSubmitted`（任务页「按 Enter 快速添加」）。

### 状态标签 `StatusTag`
- 高度**下限** 24dp（`ConstrainedBox`，不是写死 height），圆角 8dp，字号 12sp，
  左右内边距 8dp、上下 2dp。
- 7 种语义色调（brand/success/warning/danger/info/exam/neutral），前景取 `on*Soft`。
- 系统字体放大到 1.6 倍时标签自动长高，不裁字（有测试断言）。

### 任务卡片 `TaskCard`
- 左边缘 3px 优先级色条（`*Ink` 色，跟卡片等高拉伸）。
- 复选框视觉 24dp，**触控区 48×48dp**；勾选 200ms `easeOutBack` 弹跳。
- 标题最多 3 行；标签 `Wrap` 换行；时间行带「优先级文字」，不只靠色条。

---

## 八、空 / 加载 / 错误状态（规范第 16 节）

- `EmptyState`：居中 120×120 浅色圆形底 + 线性图标 + 标题 16sp + 说明 14sp + 可选操作。
  > **与规范的差异（已裁定）**：规范写「SVG 插画」，项目一不引入图片资源，
  > 统一用 `Material Icons` 线性图标替代；文档不宣称已实现 SVG。
- `LoadingView`：**骨架屏（Skeleton）呼吸动画**，禁止全屏居中转圈；
  系统开启「减少动画」时退化为静态灰块。
- `ErrorView`：局部错误，支持重试，绝不阻断其他信息。
- `AppStateView` 统一按 `normal/empty/loading/error` 切换。

---

## 九、动效（规范第 15/19 节）

- TaskCard 复选框勾选：200ms 缩放弹跳（`Curves.easeOutBack`），取消勾选也有即时颜色反馈。
- 弹窗：**300ms `easeOutCubic` 淡入 + 0.94→1.0 轻微放大**，由
  `ConfirmDialog.show()` 用 `showGeneralDialog` 实现（`dialogTheme` 只能配色，管不了曲线）。
- 子页面转场：`FadeUpwardsPageTransitionsBuilder`（从下往上轻微位移 + 渐变）。
- 首页 tab 切换：160ms 上移 6dp + 淡入（0.82→1.0），是共享轴过渡的等效实现，
  见 `design_decisions.md` 第 2 条。
- Ripple：可点击元素统一 `InkWell` / `InkResponse`，10% 透明度水波纹
  （`InkRipple.splashFactory`）；不再用裸 `GestureDetector` 承载主要点击。
- 骨架屏 / AI 指示器：呼吸闪烁（无限循环，非当前 tab 由 `TickerMode` 禁用）。
- **尊重「减少动画」偏好**：`context.reduceMotion` 为真时，勾选弹跳、弹窗转场、
  tab 过渡、骨架屏闪烁全部跳过，状态本身照常立即生效。

---

## 十、深色模式（规范第 18 节）

- 背景 `#0F172A`（Slate900），卡片 `#1E293B`（Slate800），**禁用阴影**，靠 1px 边框勾勒。
- 主色提亮到 `#6366F1`，文字用非纯白 `#F8FAFC`（避免光晕）。
- 默认 `ThemeMode.system` 跟随系统；「我的 → 主题设置」可手动切换，全局即时生效。
- **深色禁用一切阴影**，首页 AI FAB 也不例外（`design_decisions.md` 第 3 条）。
- 主题选择目前只存在内存，重启回到「跟随系统」；页面已如实注明。

---

## 十一、AI 相关（静态占位）

首页 AI 状态卡、收集箱 AI 指示器、首页 AI 助手 FAB 三处均为**静态占位形态**：
有完整视觉、无真实能力，点击提示「后续版本开放」。真实 AI 能力属后续项目，V1.0 不接入。

**文案红线**：
- 不出现「AI 核心待机中」「已拦截 N 条通知」这类会被理解为「已经在工作」的状态。
- 首页写「AI 功能尚未启用 / 本地模型与通知监听将在后续阶段接入」，并带「未接入」徽标。
- 收集箱顶部注明「消息来自本地模拟，AI 状态与通知监听尚未接入」。
