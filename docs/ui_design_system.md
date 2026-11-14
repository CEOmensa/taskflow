# TaskFlow UI 设计规范

> 现代简约 + 高级效率工具 + 轻量科技感。
> 目标：成熟商业 App 的视觉品质，简洁但不简陋，精致但不过度装饰。
> **所有数值集中定义在 `lib/design_system/`，页面不得自行写色值或魔法数字。**

---

## 一、整体视觉方向

- 品牌色：**深蓝紫**，稳重、偏学习工具气质，避免荧光色与大面积渐变。
- 层次靠**留白 + 极淡描边 + 字重**建立，不靠复杂阴影、玻璃拟态、发光效果。
- 卡片统一纯色底 + 1px 极淡描边 + 18px 圆角，不使用多层投影。
- 信息层级：页面标题 → 模块标题 → 卡片标题 → 正文 → 辅助说明 → 时间与数字。
- 状态用**语义色 + 文字标签**双重编码，不只靠颜色（兼顾色觉差异用户）。

---

## 二、色彩系统

### 2.1 色板（浅色 / 深色）

| 令牌 | 浅色值 | 深色值 | 用途 |
|---|---|---|---|
| `brand` | `#3D3A8C` | `#8C87FF` | 品牌主色、选中态、主按钮 |
| `brandDeep` | `#2A2765` | `#8C87FF` | 强调文字、按下态 |
| `brandAccent` | `#6C63FF` | `#8C87FF` | 日历事件圆点等轻量点缀 |
| `brandSoft` | `#EFEEFA` | `#2C2950` | 轻量底色、图标底、选中胶囊 |
| `onBrand` | `#FFFFFF` | `#12141C` | 主色上的文字/图标 |
| `background` | `#F5F6FA` | `#12141C` | 页面背景 |
| `surface` | `#FFFFFF` | `#1C1F2A` | 卡片/弹窗/导航背景 |
| `surfaceAlt` | `#F0F1F7` | `#242836` | 次级容器、禁用态 |
| `surfaceMuted` | `#FAFBFD` | `#181B25` | 极轻底色 |
| `divider` | `#E6E8F0` | `#303544` | 分割线、卡片描边、输入框边框 |
| `textPrimary` | `#1A1C27` | `#F2F3F8` | 主要文字 |
| `textSecondary` | `#666B7C` | `#A5AABE` | 次要文字、说明 |
| `textHint` | `#9AA0B0` | `#71788E` | 提示、占位符、灰显日期 |
| `success` | `#17A673` | 同 | 已完成 / 成功 |
| `successSoft` | `#E6F6EF` | `#18382C` | 成功标签底 |
| `warning` | `#F59E0B` | 同 | 即将截止 / 提醒 |
| `warningSoft` | `#FEF3E2` | `#3A2E17` | 提醒标签底 |
| `danger` | `#E5484D` | 同 | 逾期 / 删除 / 高优先级 |
| `dangerSoft` | `#FDECEC` | `#3B2226` | 危险标签底 |
| `info` | `#2F6FED` | 同 | 课程 / 待完成 / 信息 |
| `infoSoft` | `#E9F0FE` | `#1D2A44` | 信息标签底 |
| `exam` | `#8B5CF6` | 同 | 考试 / 倒计时 |
| `examSoft` | `#F1ECFE` | `#2C2447` | 考试标签底 |
| `shadow` | `#141A2A4A` | `#33000000` | 预留（默认卡片不用阴影） |

### 2.2 实现方式（重要）

色板不是一堆静态常量，而是 `AppPalette extends ThemeExtension<AppPalette>`，
注入 `ThemeData.extensions`。组件统一用：

```dart
context.palette.surface     // 而不是 AppColors.surface / Colors.white
```

因此改 `lib/design_system/colors.dart` 一处，五个页面与全部组件同时生效；
`ThemeSettingsPage` 切换 `ThemeMode` 时深浅色也会整体切换。

### 2.3 状态色映射

| 状态 | 色调 | 中文标签 |
|---|---|---|
| 待完成 / 课程 / 今日提醒 | `info` | 待完成 / 课程 |
| 已完成 / 已转任务 | `success` | 已完成 / 已转任务 |
| 即将截止 / 待处理 / 中优先级 | `warning` | 即将截止 / 待处理 |
| 已逾期 / 删除 / 高优先级 | `danger` | 已逾期 / 删除 |
| 考试 | `exam` | 考试 |
| 分类 / 版本信息 | `brand` / `neutral` | 作业、演示数据等 |

---

## 三、字体系统

**不指定 `fontFamily`**：Android 默认字体栈自动回退到系统中文字体
（Roboto / Noto Sans CJK），中文显示正常，也无需打包字体文件。

| 层级 | 方法 | 字号 | 字重 | 行高 | 用途 |
|---|---|---|---|---|---|
| 品牌标识 | `AppTypography.brand` | 22 | 700 | 1.25 | 首页 TaskFlow 标识 |
| 页面主标题 | `.pageTitle` | 25 | 700 | 1.25 | 日历/收集箱/任务/我的 |
| 模块标题 | `.sectionTitle` | 17 | 600 | 1.35 | 今日概览、重要事项 |
| 卡片标题 | `.cardTitle` | 15 | 600 | 1.4 | 任务/消息/事件名称 |
| 正文 | `.body` | 14 | 400 | 1.5 | 详情、说明 |
| 强调正文 | `.bodyStrong` | 14 | 600 | 1.5 | 按钮、重要数值 |
| 辅助说明 | `.caption` | 12.5 | 400 | 1.45 | 时间、地点、脚注 |
| 眉题/小标签 | `.overline` | 11 | 600 | 1.3 | 星期、状态标签、版本号 |
| 大数字 | `.number` | 26 | 700 | 1.1 | 概览统计 |
| 次级数字 | `.numberSmall` | 16 | 700 | 1.2 | 统计小块、时间 |

所有标题类文本都带 `maxLines` + `TextOverflow.ellipsis`，防止长文本撑破布局。

---

## 四、间距与圆角

| 令牌 | 值 | 用途 |
|---|---|---|
| `AppSpacing.page` | 20 | 页面左右安全边距 |
| `.cardPadding` | 16 | 卡片内边距 |
| `.cardGap` | 12 | 卡片之间 |
| `.sectionGap` | 26 | 模块之间 |
| `.itemGap` | 10 | 列表项之间 |
| `.xs / .s / .m / .l / .xl / .xxl` | 4 / 8 / 12 / 16 / 20 / 28 | 通用刻度 |
| `.buttonHeight` | 48 | 主/次按钮 |
| `.smallButtonHeight` | 38 | 弹窗内按钮 |
| `.inputHeight` | 48 | 输入框目标高度（用 contentPadding 实现） |
| `.icon / .iconLarge / .iconSmall` | 20 / 24 / 16 | 图标尺寸 |
| `.bottomNavHeight` | 64 | 底部导航内容高度（另叠系统安全区） |
| `.avatar` | 42 | 头像 |
| `.maxContentWidth` | 560 | 宽屏限宽居中 |

| 圆角令牌 | 值 | 用途 |
|---|---|---|
| `AppRadius.card` | 18 | 卡片 |
| `.button` | 14 | 按钮 |
| `.input` | 14 | 输入框 |
| `.tag` | 8 | 状态标签 |
| `.chip` | 10 | 筛选标签、导航选中胶囊 |
| `.sheet` | 24 | 底部弹窗顶部圆角 |
| `.avatar` | 14 | 头像 |

---

## 五、页面布局规范

- 五个主页面统一用 `AppScaffold`，它提供：状态栏样式、`SafeArea(bottom:false)`、
  统一标题区（标题 + 副标题 + 右侧操作）、`LayoutBuilder` 限宽居中、剩余空间交给页面 body。
- 页面 body 一律是可滚动的 `ListView`，底部固定留 `AppSpacing.xxl` 呼吸区。
- 页面顺序：**标题区 → 主控件（搜索/切换）→ 筛选 → 模块标题 → 内容卡片 → 状态标识**。
- 卡片之间 10–12px，模块之间 26px，形成清晰节奏，避免"一摞卡片"。
- 首页不使用标准标题区，改用品牌头（标识 + 日期 + 头像入口 + 问候语），强化品牌辨识度。

---

## 六、底部导航

- 全 App 唯一，`AppShell` 挂载，五个主页面不重复创建。
- 高度 64 + 系统安全区；顶部 1px 分割线。
- 选中态：品牌色图标 + `brandSoft` 胶囊底 + 加粗文字；未选中：`textHint` 线性图标。
- 五个图标固定：首页 / 日历 / 收集箱 / 任务 / 我的（outline ↔ rounded 两态）。
- 点击有 InkWell 涟漪，`AnimatedContainer` 150ms 过渡。
- `SafeArea(top:false, maintainBottomViewPadding:true)` 避开 Android 手势区域。

---

## 七、卡片 / 按钮 / 输入框 / 标签 / 图标规范

### 卡片 `AppCard`
纯 `surface` 底 + `divider` 1px 描边 + 18px 圆角 + 16px 内边距，**无阴影**。
支持 `onTap`（InkWell 涟漪）、自定义 `padding / margin / backgroundColor / borderColor`。

### 按钮
| 组件 | 样式 | 高度 | 用途 |
|---|---|---|---|
| `PrimaryButton` | 品牌色实心、白字、14px 圆角、无 elevation | 48 | 主要动作 |
| `SecondaryButton` | 描边、主文字色 | 48 | 取消、次要动作 |
| `dangerous: true` | 主按钮变红 / 次按钮红描边 | — | 删除确认 |

两者都支持 `icon`、`expand`、`dangerous`、`onPressed: null` 自动禁用态。

### 输入框 `AppTextField`
`surface` 填充 + `divider` 描边 + 14px 圆角；聚焦边框变 `brand` 1.5px；
错误态变 `danger`；支持 `prefixIcon / suffix / validator / readOnly / maxLines`。
`controller` 与 `initialValue` 不可同时传（有 assert 保护）。

### 状态标签 `StatusTag`
圆角 8px 的小胶囊，7 种语义色调（`brand/success/warning/danger/info/exam/neutral`），
支持 `icon` 与 `compact`（更紧凑，用于卡片内）。

### 筛选标签 `AppFilterChip`
选中：品牌色实心 + 白字；未选中：`surface` + 描边 + 次要文字色。
收集箱、任务页、两个表单页共用。

### 图标
统一用 Material Icons **rounded / outlined** 系列，尺寸取 `AppSpacing.icon*`。
不用彩色渐变图标、不用图片图标，保证深浅色都清晰。

---

## 八、空 / 加载 / 错误状态

- `EmptyState`：品牌浅底圆角图标块 + 标题 + 说明 + 可选操作按钮。
- `LoadingView`：细圆环进度 + 文案。
- `ErrorView`：复用 `EmptyState`，图标与配色改为错误态，支持重试回调。
- `AppStateView` 统一按 `normal / empty / loading / error` 切换，页面不各写一套。

---

## 九、深色模式

- `AppPalette.dark` 提供完整对照色板（背景 `#12141C`、卡片 `#1C1F2A`、
  主文字 `#F2F3F8`、品牌色提亮到 `#8C87FF`）。
- `AppTheme.overlayStyle()` 根据亮度反转状态栏图标，保证刘海屏状态栏可读。
- 默认 `ThemeMode.system` 跟随 Android 系统；「我的 → 主题设置」可手动切换，真实生效。
- `values-night/styles.xml` 保留 Flutter 模板的深色 `LaunchTheme`，启动页用品牌色底，昼夜一致。

---

## 十、APP 图标与启动页

- 图标：深蓝紫圆形底 + 白色双箭头（`>>`，呼应"流"），由纯 Node.js 生成 5 个密度 PNG
  （48/72/96/144/192），不依赖图片素材下载。
- 启动页：品牌色 `#3D3A8C` 背景 + 居中矢量双箭头标识（`taskflow_mark.xml`），
  `drawable/` 与 `drawable-v21/` 两份保持一致，Flutter 首帧后系统自动移除。
- Android 应用显示名：`TaskFlow`。
