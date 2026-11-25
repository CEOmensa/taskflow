# TaskFlow 通用组件使用说明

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


> 全部组件位于 `lib/design_system/components/`，**不依赖任何页面、不读写数据库**。
> 改组件样式 → 用它的所有页面同时生效；改 `colors.dart` → 所有组件同时生效。

---

## 一、组件清单

| 组件 | 文件 | 职责 | 关键参数 |
|---|---|---|---|
| `AppScaffold` | `app_scaffold.dart` | 主页面统一骨架（非 Scaffold） | `title, subtitle, trailing, body, showHeader` |
| `AppBottomNavigation` | `bottom_navigation.dart` | 全 App 唯一底部导航 | `currentIndex, onTap` |
| `AppCard` | `app_card.dart` | 通用卡片容器 | `child, onTap, padding, backgroundColor` |
| `PrimaryButton` | `app_buttons.dart` | 品牌色主按钮 | `label, onPressed, icon, expand, dangerous` |
| `SecondaryButton` | `app_buttons.dart` | 描边次按钮 | 同上 |
| `AppTextField` | `app_text_field.dart` | 统一输入框 | `controller, hintText, validator, maxLines, suffix` |
| `AppFilterChip` | `filter_chip.dart` | 筛选标签 | `label, selected, onTap, count` |
| `SectionHeader` | `section_header.dart` | 模块标题 | `title, subtitle, actionLabel, onAction` |
| `StatusTag` | `status_tag.dart` | 状态/分类/优先级标签 | `label, tone(StatusTone), icon, compact` |
| `TaskCard` | `task_card.dart` | 任务卡片 | `task, now, onTap, onToggle` |
| `EventCard` | `event_card.dart` | 日历事件卡片 | `event, onTap, showDate` |
| `EmptyState` | `state_views.dart` | 空数据状态 | `title, message, icon, actionLabel, onAction` |
| `LoadingView` | `state_views.dart` | 加载状态 | `message` |
| `ErrorView` | `state_views.dart` | 错误状态 | `message, onRetry` |
| `AppStateView` | `app_state_view.dart` | 四态统一容器 | `state(AppViewState), child, 各状态配置` |
| `ConfirmDialog` | `confirm_dialog.dart` | 操作确认弹窗 | 静态 `show()`，返回 `Future<bool?>` |
| `AppBottomSheet` | `app_bottom_sheet.dart` | 底部弹出面板 | 静态 `show()`，键盘自适应 + **高度上限（避开状态栏）** |
| `PlaceholderPage` | `placeholder_page.dart` | 后续功能占位页 | `title, description, icon` |
| `AppFeedback` | `app_feedback.dart` | 统一 SnackBar / 删除确认 | `comingSoon, demoOnly, message, confirmDelete` |

---

## 二、典型用法

### 2.1 页面骨架

```dart
return AppScaffold(
  title: '任务',
  subtitle: '共 9 项 · 演示数据',
  trailing: _newTaskButton(context, palette),
  body: ListView(
    padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
    children: <Widget>[ /* ... */ ],
  ),
);
```

> 注意：`AppScaffold` 本身**不是 Scaffold**。主页面由 `AppShell` 提供唯一的 Scaffold
> 与底部导航；子页面（详情/表单/设置）自己用普通 `Scaffold`。

### 2.2 卡片与按钮

```dart
AppCard(
  onTap: () => Navigator.of(context).pushNamed(AppRoutes.taskDetail),
  child: Text('任务名称', style: AppTypography.cardTitle(context)),
);

PrimaryButton(label: '创建任务', icon: Icons.add_task_rounded, onPressed: _submit);
SecondaryButton(label: '取消', onPressed: () => Navigator.of(context).pop());
```

### 2.3 输入框与筛选

```dart
AppTextField(
  controller: _searchController,
  hintText: '搜索任务名称或分类',
  prefixIcon: Icons.search_rounded,
  onChanged: (String value) => setState(() => _query = value),
);

AppFilterChip(
  label: '已完成',
  selected: _filter == TaskFilter.completed,
  onTap: () => setState(() => _filter = TaskFilter.completed),
);
```

### 2.4 状态标签

```dart
StatusTag(label: '已逾期', tone: StatusTone.danger, compact: true);
StatusTag(label: task.categoryLabel, tone: StatusTone.brand, compact: true);
```

> 业务枚举 → 色调的映射写在页面或业务组件里（如 `TaskCard._statusStyle()`），
> `StatusTag` 本身只认识 `StatusTone`，不认识"任务"或"消息"。

### 2.5 弹窗与确认

```dart
// 底部面板（自动处理键盘遮挡）
AppBottomSheet.show<void>(
  context,
  title: '高等数学第 3 章随堂测验',
  subtitle: '11月14日 周六 · 考试',
  child: Column(children: <Widget>[ /* 详情内容 */ ]),
);

// 删除确认
final bool? ok = await AppFeedback.confirmDelete(
  context, title: '任务', message: '删除后不可恢复，请确认是否继续。',
);
if (ok == true) { /* 后续项目在这里执行真实删除 */ }
```

### 2.6 统一状态容器

```dart
AppStateView(
  state: visible.isEmpty ? AppViewState.empty : AppViewState.normal,
  emptyTitle: '没有符合条件的任务',
  emptyMessage: '换个筛选条件，或清除搜索内容',
  emptyActionLabel: '清除筛选',
  onEmptyAction: _reset,
  child: Column(children: taskCards),
);
```

### 2.7 统一反馈

```dart
AppFeedback.comingSoon(context, feature: 'AI 助手'); // "AI 助手：该功能将在后续版本开放"
AppFeedback.demoOnly(context);                      // "当前为界面演示，尚未接入本地数据库…"
AppFeedback.message(context, '自定义提示');
```

---

## 三、组件复用矩阵（验证通用性）

| 组件 | 首页 | 日历 | 收集箱 | 任务 | 我的 | 子页面 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| `AppScaffold` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ 关于页 |
| `AppCard` | ✅ | ✅ | ✅ | — | ✅ | ✅ |
| `SectionHeader` | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `StatusTag` | ✅ | ✅ | ✅ | ✅ | — | ✅ |
| `EmptyState` | — | ✅ | ✅ | ✅ | — | ✅ |
| `AppTextField` | — | — | ✅ | ✅ | — | ✅ 两个表单 |
| `AppFilterChip` | — | — | ✅ | ✅ | — | ✅ 两个表单 |
| `PrimaryButton` | — | — | ✅ | ✅ | — | ✅ |
| `SecondaryButton` | — | — | ✅ | — | — | ✅ |
| `AppBottomSheet` | — | ✅ | ✅ | — | — | — |
| `ConfirmDialog` | — | — | — | — | — | ✅ 任务详情 |
| `AppStateView` | — | — | — | ✅ | — | ✅ 任务详情 |
| `TaskCard` | — | — | — | ✅ | — | — |
| `EventCard` | — | ✅ | — | — | — | — |
| `AppFeedback` | ✅ | — | ✅ | ✅ | — | ✅ |

**跨页面复用验证**：`AppCard / SectionHeader / StatusTag / AppTextField / AppFilterChip /
AppBottomSheet / EmptyState / PrimaryButton` 等都在 **≥3 个页面**使用。
修改 `colors.dart` 的 `brand` 或 `AppRadius.card`，上述页面与组件会一起变化。

`TaskCard` 与 `EventCard` 是业务型组件，只用于对应页面；但两者内部都复用
`AppCard + StatusTag`，因此依然受设计系统统一控制。首页的「重点与今日安排」
用 `FocusSection`（一行一件事的紧凑行）而不是 `TaskCard`：任务卡一屏只放得下
四五条，而这一块要同时装下逾期任务、今天的安排和未来三天的日程，用大卡会让
「一眼看全」变成「一路往下翻」（V2.5 变更，见 10.1）。

> **`TaskCard` 只画圆环，不管「勾完之后卡片去哪」**（第十三轮）。勾选的三段动效
> （原地停留 → 收起 → 归入已完成）由任务页控制：页面持有停留卡片、负责分组与
> `SizeTransition`，`TaskCard` 只负责在 `isCompleted` 变化时弹一下圆环。
> 组件本身不碰数据源、也不做位移，符合下面「只接收数据与回调」的约定。


---

## 四、组件开发约定

1. 构造函数必须有 `super.key`。
2. 颜色一律 `context.palette.*`，字样式一律 `AppTypography.*`，尺寸一律 `AppSpacing.*` / `AppRadius.*`。
3. 不 `import` 任何 `features/**`；只依赖 `shared/models` 与 `design_system`。
4. 只接收数据与回调，不执行副作用（不写库、不发请求、不弹路由）。
5. 提供合理默认值，可选参数用 `?` + `??` 兜底。
6. 长文本必须 `maxLines` + `TextOverflow.ellipsis`，容器用 `Expanded` / `Flexible` / `Wrap`。
7. 交互元素加 `Semantics`（按钮、选中态），便于无障碍与自动化测试。
8. 新组件登记到本文件，并在 `test/design_system_test.dart` 补一个渲染/点击用例。

---

## 五、V2.0 新增组件（TF-01 UI/UX V2.0）

### 5.1 `AppSegmentedControl`（胶囊分段控件）

`design_system/components/segmented_control.dart`

工作台顶部「清单 / 消息」的切换器（V2.10 起；概览已并入清单，此前是
「概览 / 清单 / 消息」三格）。`AnimatedPositioned` 滑动指示器，
220ms `easeOutCubic`；每个分段包 `Semantics(button: true, selected: ...)`。

```dart
AppSegmentedControl(
  labels: const <String>['清单', '消息'],
  selectedIndex: index,
  onChanged: (int i) => setState(() => index = i),
)
```

> 测试里要点某个 Tab，必须用 `find.descendant(of: find.byType(AppSegmentedControl),
> matching: find.text('清单'))` 限定——页面正文里也有「清单」「任务」这些字。

### 5.2 `ProgressRing` / `ProgressRingSummary`（进度环）

`design_system/components/progress_ring.dart`

`CustomPainter` 画轨道 + 进度弧（从 `-π/2` 起画、圆头收尾），500ms `easeOutCubic`
插值；系统开「减少动画」时直接给终态。`Semantics` 里带百分比 `value`。

```dart
ProgressRing(
  value: 0.4,
  size: 92,
  strokeWidth: 9,
  color: palette.brand,
  semanticLabel: '今日任务进度',
  center: Text('40%'),
)
```

> **只负责画比例**，不知道比例从哪来。清单顶部的 `TodayProgressSummary` 与 AI 数据分析卡
> 都用它，保证两处字号/线宽一致。

### 5.3 AI 响应卡四件套

`design_system/components/ai_response_card.dart`

| 组件 | 用途 | 安全等级 |
|---|---|---|
| `AiTaskQueryCard` | 任务查询结果（列表 + 条数） | 一级：只读 |
| `AiStudyPlanCard` | 学习计划建议（确认 / 调整 + 冲突标签） | 二级：要确认 |
| `AiAnalysisCard` | 数据分析（进度环 + 已完成/待完成/逾期） | 一级：只读 |
| `AiActionConfirmCard` | 批量操作确认（危险色 + 影响说明） | 三级：危险 |

四者共用外壳 `AiResponseCard({icon, title, subtitle, child, trailing, accent, footer,
dangerous})`，所以圆角、内边距、图标尺寸只有一份定义。

### 5.4 清单顶部的今日进度（V2.10 起）

`features/tasks/presentation/widgets/today_progress_summary.dart`

概览页取消后，它唯一不可替代的能力「今日进度」被压缩成一行卡，放在清单最上方：

| 组件 | 说明 |
|---|---|
| `TodayProgressSummary` | 52dp 进度环 + 「今日进度 / 已完成 x / y 项」+ 逾期小字。全部完成时环变成功绿；**不可点击**，不改变筛选 |

口径来自 `shared/data/arrangement_progress.dart` 的 `todayProgress`：只数 `dueAt`
落在今天的正式安排，逾期是待完成的子集；统计全部安排，不用清单当前筛选冒充。

> 概览原来的 `FocusSection` / `InboxStatCard` / `QuickActionsPanel` / `TodayProgressCard`
> 已随 V2.10 合并**删除**：前两者与清单重复，快捷操作宫格与全局 FAB 和清单的
> 「添加安排」重复。历史说明保留在 `docs/b5_overview_notes.md`。

> `FocusSection` 每行 48dp 高（WCAG 2.5.5 触控下限），左边固定 24dp 槽位：
> 任务画勾选圆环、事件画类型圆点，两种占同宽，标题才在同一条竖线上。
> 状态标签包在 `Flexible` 里：320dp + 1.35 倍字体下「学习计划 · 待确认」会截断成
> 「学习计划 · 待…」，但整行不会溢出报红。

### 5.5 我的页面两个组件

`features/profile/presentation/widgets/`

| 组件 | 说明 |
|---|---|
| `AiModelStatusCard` | AI 模型状态：固定「未接入」，三行「模型状态 / 回复来源 / 数据位置」+ 演示说明 |
| `DataManageGrid` | 2×2 数据管理宫格，前三格显示当前演示数据真实条数 |

> `AiModelStatusCard` 的文案有硬约束：**不许**出现「正在加载 / 已就绪 / 占用 xx MB」。
> 项目一没有模型，任何加载态都是假的。`profile_data_manage_test.dart` 里有反向断言守着。

### 5.6 快速添加

`features/quick_add/`

| 文件 | 说明 |
|---|---|
| `quick_add_sheet.dart` | 面板本体。一句话输入 + 手动表单（日期/时间/预计耗时（小时+分钟，可留空）/备注/类型）；V2.5 起没有优先级与分类 |
| `quick_add_fab.dart` | 右下角 FAB + **顶层函数 `openQuickAdd(context)`** |

`openQuickAdd` 是顶层函数而不是 FAB 的私有方法：入口有两个（全局 FAB、清单页的
「添加安排」按钮），各写一份必然长歪。它负责「开面板 → 落库 → 4 秒 SnackBar + 撤销」，
页面只管摆按钮。三个入口的差异全部收敛成参数，见 8.1。

---

## 六、V2.1 新增组件

本轮新增 5 个（3 个在设计系统里，2 个在功能层但**跨页复用**）：

| 组件 | 文件 | 复用范围 | 解决的问题 |
|---|---|---|---|
| `AppSearchField` | `design_system/components/app_search_field.dart` | 任务页、消息页 | 之前两处各写一个「带放大镜的输入框」，图标大小、清空按钮、提示语都不一样 |
| `TimeGridBackdrop` | `calendar/presentation/widgets/time_grid.dart` | 周视图、日视图 | 两个视图各画一遍网格必然对不齐（56dp vs 60dp 那种） |
| `TimeBlock` | 同上 | 周视图、日视图 | 块高、长按拖动、吸附、虚线边框（AI 建议）全在这里；手势契约见 §6.3 |
| `DayDetailSheet` | `calendar/.../day_detail_sheet.dart` | 日历月视图 | 点日期弹出当日详情，按类型分组 |
| `showEventDetailSheet` | `calendar/.../event_detail_sheet.dart` | 日历 | 点开的本来就是同一件事，面板各写一份迟早不一致 |

### 6.1 `AppSearchField`

```dart
AppSearchField(
  controller: _searchController,
  hintText: '搜索消息内容或来源',
  onChanged: (String v) => setState(() => _query = v),
  // 可选：覆盖右侧按钮（任务页用它放「关闭搜索」）
  trailing: IconButton(icon: ..., onPressed: _toggleSearch),
)
```

约定：
1. **有字才出现清空按钮**，没字时右侧留空——不摆一个点了没反应的图标；
2. 清空只清输入框并回调空串，**不动筛选状态**（清搜索 ≠ 重置筛选）；
3. 右侧按钮需要换成别的动作时用 `trailing`，不要复制一份输入框。

### 6.2 时间轴三件套

```dart
TimelineMetrics.hourHeight      // 56dp/小时，周/日视图共用
TimelineMetrics.offsetOf(480)   // 8:00 → 距顶部多少像素
TimelineMetrics.minutesAt(px)   // 像素 → 分钟，自动吸附 15 分钟
```

`TimeBlock` 的 `compactTimeLabel` 由调用方（`TimelineBoard`）决定传不传：
一周 7 列时列宽只有 47dp，能不能放下「8:00-9:50」只有看板算得出来。
放不下就传 `null`，块里只留标题——截成「8:0…」比不写更糟。

`TimeBlock` 返回的是 `Positioned`，**必须**是 `Stack` 的直接子级。想给它套
`Align`/`FractionallySizedBox` 做分栏会在运行期报 `Incorrect use of ParentDataWidget`，
分栏请用 `LayoutBuilder` 量出列宽后把 `left` / `width` 算成像素传进来。

### 6.3 `TimeBlock` 的手势契约（V2.6 起：长按才拖）

| 用户动作 | 谁接住 | 结果 |
|---|---|---|
| 点一下 | `onTap` | 打开事件详情，时间不变 |
| 长按 500ms | `onLongPressStart` | 抖动 220ms + 触觉，进入 `_armed` |
| 按住并移动 | `onLongPressMoveUpdate` | 块跟手，块内实时显示**吸附后的目标时间** |
| 松手 | `onLongPressEnd` | 提交；目标 == 原值时不提交 |
| 竖直滑动 | 页面 `ListView` | 页面滚动，块不动 |
| 水平滑动 | 页面 `_withHorizontalSwipe` | 换月 / 换周 / 换日 |

四条容易踩的实现约束：

1. **只有真能拖时才挂长按识别器**（`onLongPressStart: _canDrag ? ... : null`）。
   挂上了即使 `_arm()` 里 return，长按也会赢下手势竞技场，
   用户在已完成 / 全天块上按住想滚动页面就滚不动了。
2. **系统中断走 `Listener.onPointerCancel`**。`LongPressGestureRecognizer`
   在已经识别成功后再被取消，**不会**回调 `onLongPressEnd`；不复位的话块会
   「歪在半空」。正常松手走的是 `PointerUp`，两条路互斥、不会重复触发。
3. **`_armed` 不会自己退回 false**。抖动播完就退回，等于让用户重新长按一次，
   与「长按和拖动是一套连续操作」相违。
4. **块的 `key` 不能省**。看板在拖动开始时把这块排到 `Stack` 最后（提高层级），
   没有 `ValueKey(event.id)` 的话 Flutter 按位置匹配 Element，
   `_armed` / `_dragPx` 会串到别的块上——表现为「拖着 A，B 在动」。

`_targetStart` 的边界：上界是 `24:00 - 时长 - 1 分钟`。差这 1 分钟是因为
`ClockLabel.of(1440)` 会回绕成 `00:00`，而 `durationMinutes` 又按
「结束早于开始 → 退回 30 分钟」处理，块的高度和位置会一起乱掉。
下界是 06:00（时间轴起点）；两者相等时用 `math.max` 兜住，
避免 `clamp(lower, upper)` 在「时长超过 18 小时」的异常数据上抛异常。

**拖动不跨日期**：只改当天的时刻，块永远留在原来那一列。跨天请用任务详情
里的日期控件——在时间轴上把块拖到「明天」需要另一套视觉（跨列预览），
本版没做，也不假装做了。

---

## 七、V2.2 新增组件：来源展示两件套

消息来源（应用 / 类型 / 群名 / 发送人）原来只有一个 `MessageSource` 枚举，
卡片上显示 `微信` 两个字就完了，任务端更是一个字段都没有。V2.2 补了数据模型
（`MessageOrigin` 值对象，见 `shared/models/message_origin.dart`）和两个展示组件：

| 组件 | 文件 | 用在哪 | 关键约束 |
|---|---|---|---|
| `MessageOriginLine` | `design_system/components/message_origin_view.dart` | 消息卡片顶部、任务卡片末行 | **一行**，超出省略，不换行 |
| `MessageOriginBlock` | 同上 | 消息详情面板、任务详情页 | **不截断**，长群名换行 |

### 7.1 `MessageOriginLine`

```dart
MessageOriginLine(
  origin: task.origin!,          // 来自消息的任务；手动任务没有 origin，不渲染这一行
  icon: Icons.forum_outlined,    // 可选；消息卡片左侧已有应用图标，传 null
  maxLines: 1,
  baseStyle: AppTypography.caption(context),  // 消息卡片传 overline（小一号）
)
```

排版规则（由 `MessageOrigin.parts` 决定，组件只负责画）：

| 场景 | 显示 |
|---|---|
| 群聊，字段齐全 | `微信 · 高数学习群 · 张三` |
| 群聊，缺发送人 | `微信 · 高数学习群 · 发送人未知` |
| 群聊，缺群名 | `微信 · 群聊名称未知 · 张三` |
| 私聊 | `微信 · 李四` |
| 只有应用 | `教务通知` |
| 全都没有 | `来源未知` |

三条硬约定：

1. **应用名加粗**，群名与发送人常规——三者共用一个 `·`，靠字重与顺序区分，
   不给每个字段配一个彩色标签（卡片会变成标签墙）。
2. **占位词用斜体**（`MessageOriginPart.inferred`）。斜体是「这不是读到的内容」
   的信号，且两种主题下都不影响对比度；不要用浅灰，那会掉到 4.5:1 以下。
3. **不臆造「张三」这种名字**。缺字段就写「发送人未知」，正文里的
   「学习委员：」是文本不是字段。

### 7.2 `MessageOriginBlock`

```dart
MessageOriginBlock(origin: latest.origin)   // 逐行：来源应用 / 来源类型 / 群名称 / 发送人
```

- **群名称只在群聊里出现**：给私聊摆一行「群名称 —」等于告诉用户这里本该有个群名。
- 四个字段全空时**不摆四行「未知」**，而是一句话说明「来源未知：这条消息没有
  携带来源信息」——四行「未知」的信息量等于零。
- 值的 `Text` 不加 `maxLines`：详情页就是给用户看全的地方，长群名换行显示。

### 7.3 任务端怎么接

`TaskItem.origin` 是 `MessageOrigin?`：

- `null` = 手动创建（快速添加 / 任务页输入框 / AI 页新建）→ 界面**整块不出现**；
- 非空 = 由消息转化而来，转换时整块传 `message.origin`，不做字段搬运。

因此「消息栏和任务栏显示一致」不是靠两边各自拼字符串，而是**同一个值对象**。
`TaskItem.copyWith` 用 `?? this.origin` 兜底，勾选完成、改优先级都不会丢来源。

---

## 八、V2.3 变更：面板参数化 + 高度上限 + 时长文案统一

本版**没有新增组件**。三处改的都是既有组件的参数或内部行为——需求第 7 条明写
「沿用现有设计系统和统一快速添加组件，避免另建一套行为不一致的表单」。

### 8.1 `QuickAddSheet` / `openQuickAdd` 的两个新参数

```dart
Future<bool> openQuickAdd(
  BuildContext context, {
  String initialTitle = '',        // 已填的名称带进面板
  String sheetTitle = '快速添加',   // 面板标题
  bool showKindSelector = true,    // 是否显示「类型：任务/考试/个人安排」三选一
})
```

| 参数 | 为什么加 | 谁在用 |
|---|---|---|
| `initialTitle` | 用户在任务页输入栏写了一半又想去设截止时间，重开面板不该让他重打一遍 | 任务页 `_openDetailedAdd()` |
| `sheetTitle` | 从任务页进来标题还写「快速添加」，用户会以为自己点错了按钮 | 同上，传「添加任务」 |
| `showKindSelector` | 任务页的入口只会建任务，再问一遍「这是任务吗」是废话，而且多一行会把主按钮挤到折叠线以下 | 同上，传 `false` |

`QuickAddResult` 同步加了 `note` 字段（默认 `''`）。以前面板没有备注入口，
落库时把「快速添加 · 演示数据」写进 `note`——**系统提示不该占用用户的数据字段**。
现在空就是空，演示范围由面板底部的固定标签承担。

### 8.2 `AppBottomSheet`：加高度上限

面板内容变长后（多了备注框和一行说明），标题钻进状态栏。原因是
`isScrollControlled: true` 时 `showModalBottomSheet` 不限高度，而 `SafeArea`
在面板内部，`MediaQuery.padding.top` 已经被消费成 0，面板自己算不出该让多少。

```dart
final FlutterView? view = View.maybeOf(context);
final double topInset = view == null || view.devicePixelRatio == 0
    ? 0
    : view.padding.top / view.devicePixelRatio;   // 物理像素 → 逻辑像素
constraints: BoxConstraints(maxHeight: media.size.height - topInset - 12)
```

三个要点：

1. **取 `View.padding` 而不是 `MediaQuery.padding`**：在 `SafeArea` 内部后者恒为 0，
   这是第一次修没修好的原因（截图上看还是钻进去）；
2. **除以 `devicePixelRatio`**：`View.padding` 是物理像素，1080×2400 / 420dpi 下
   要除 2.625 才是 dp；
3. **留 12dp 缝**，让面板和状态栏之间有视觉分隔，不是刚好贴着。

修在 `AppBottomSheet` 而不是 `QuickAddSheet`：所有底部面板（快速添加、消息详情、
日历事件详情、当日详情）都是同一个入口，谁先变高谁先出这个 bug。

### 8.3 `TaskItem.formatDuration()`：三处文案唯一来源

```dart
TaskItem.formatDuration(45)   // 45 分钟
TaskItem.formatDuration(60)   // 1 小时
TaskItem.formatDuration(90)   // 1 小时 30 分
task.durationLabel            // 上面三者的 getter 封装
```

三处共用：面板里的胶囊标签、`TaskCard` 时间行「预计 1 小时 30 分」、
详情页「预计耗时」行。以前面板写「1.5 小时」、卡片什么都不写——同一个数两种说法，
用户会怀疑哪个是真的。

`TaskCard` 时间行靠 `Text` 的 `ellipsis` 在放不下时先吃掉末尾。
**V2.5 起这一段只有两段**（优先级已移除，`priorityLabel` 也删了）：

```dart
[task.dueLabelAt(now), if (task.durationLabel != null) '预计 ${task.durationLabel}'].join(' · ')
```

顺序刻意：「什么时候交」比「要花多久」更不能丢。这与周视图「块内先省时间、
再省标题」是同一套分级逻辑（决策 30）。

---

## 九、V2.4 变更：同一个面板的编辑模式 + 卡片带目标 id

### 9.1 `QuickAddSheet.editingTask`：编辑就是同一张表

```dart
QuickAddSheet.show(
  context,
  title: '编辑任务',
  showKindSelector: false,
  editingTask: task,        // 非空 = 编辑模式
);
```

| 编辑模式下的差异 | 实现位置 | 理由 |
|---|---|---|
| 字段按 `editingTask` 预填 | `_text` / `_note` / `_priority` / `_category` / `_duration` / `_dueAt` / `_dueHasTime` 的 `late` 初始化 | 编辑不是重填一遍 |
| 不显示「识别」按钮，回车也不触发 | `if (!widget.isEditing)` + `onSubmitted` 内部判断 | 识别会用一句话覆盖用户刚改好的日期与分类 |
| 不显示「类型」三选一 | `if (widget.showKindSelector && !widget.isEditing)` | 这条已经是任务了 |
| 主按钮「保存修改」+ 底部说明改写 | `_submit` 上方 | 「加入任务列表」会让人以为又建了一条 |
| 耗时胶囊可取消选中 | `onTap` 里判断 `isEditing && _duration == minutes` | 原任务没有耗时时，不该被塞一个 60 分钟 |

`QuickAddResult.durationMinutes` 因此从 `int` 改成 `int?`：新建时面板默认选中
1 小时（不为空），编辑时可以取消（为空）。调用方 `_addCalendarEvent` 用
`result.durationMinutes ?? 60` 兜底——考试 / 个人安排没有「取消耗时」这条路。

> **V2.5 起这段已被取代**：「默认 1 小时」和「`?? 60` 兜底」都删了。
> 现在新建默认 `null`（= 未设置），考试 / 个人安排也不再有 60 分钟的默认值；
> 详见 §10.5。

### 9.2 `openEditTask()`：写回的入口

```dart
Future<bool> openEditTask(BuildContext context, TaskItem task);
```

和 `openQuickAdd` 放在同一个文件（`quick_add_fab.dart`），因为它们是同一件事
的两个方向，分开放一定会有一边忘了维护。

三处细节值得记住：

1. **进面板前先回数据源取最新值**：调用方手里可能是详情页打开那一刻的副本；
2. **保存时显式构造 `TaskItem`，不用 `copyWith`**：`copyWith` 无法表达「把截止
   时间置空」和「把耗时置空」，而编辑表单恰恰允许清空；显式构造也把
   `isCompleted` / `origin` 原样保留写在了明面上；
3. **`startAt` 置空**：面板没有「开始时间」字段，留着旧值会让日历块停在旧日期。

撤销就是把整条旧任务 `update` 回去，不逐字段回滚。

### 9.3 `DashboardHighlight` 的 `taskId` / `eventId`

展示模型原来只有 `id`（形如 `hl-task-001`），点卡片只能切 Tab。加两个可空
外键后，首页可以按 id 回数据源取最新值：

```dart
if (item.taskId != null) → push 任务详情
else if (item.eventId != null) → showEventDetailSheet
else → 退回任务列表
```

不靠裁剪 `id` 字符串反查：展示用的 id 是给人看的，不该承担外键职责。

### 9.4 删除了 `TaskFormPage`

`lib/features/tasks/presentation/task_form_page.dart` 与 `/tasks/form` 路由一起删除。
它是项目一早期的「新建任务表单占位页」，字段齐全但**没有任何入口**，提交只弹
「未保存」，而且行为与面板不一致（强制选截止日期）。留着它，后来的人会以为
编辑功能已经做了一半。

现在全项目只有一处任务表单：`QuickAddSheet`（新建）+ `editingTask`（编辑）。

---

## 十、V2.5 变更：三块合一 + 分类优先级退场

### 10.1 `FocusSection` 取代 `HighlightRail` / `TodayTimeline` / 首页待办列表

`features/dashboard/presentation/widgets/focus_section.dart`

概览页原来有三块：「重要事项」横向大卡、「今日学习安排」横向时间轴、「今日待办」
竖向大卡。三块回答的是同一个问题——「我现在该干什么」，却各占近一屏、各有一套
筛选，于是同一条任务可能同时出现在「重要事项」和「今日待办」里，任务与它派生出的
日历事件也会各出现一次。

现在合成一块：`SectionHeader('重点与今日安排') + FocusSection`。

```dart
FocusSection(
  entries: snapshot.focusEntries,   // 已按 逾期 → 今日 → 即将到来 排好序
  onTap: _openFocusEntry,           // 任务 → 详情页；事件 → 事件面板
  onToggle: (FocusEntry e) { ... }, // 只有 canToggle 的行有圆环
)
```

**分组、去重、排序全在 `DashboardMockData.focusEntriesFor()` 里算完**，组件只负责
画和回调。三个不变量因此只有一处实现：

1. 一条内容只落进一个组（逾期优先于今日，不会两边都出现）；
2. 任务派生事件（`sourceTaskId != null`）一律跳过，由任务那条代表它；
3. 去重**只认 `sourceTaskId` 这条真实关联，不按标题合并**——「线性代数期中考复习」
   这个任务和同名的学习计划是两件事，按名字合并会吞掉用户真正要做的准备。

`dashboard_focus_test.dart` 对这三条各有断言，其中「同名两条都在」是反向断言。

### 10.2 `KeepAlivePage`：PageView 里切走不销毁

`features/workbench/presentation/widgets/keep_alive_page.dart`

工作台 V2.5 起用 `PageView` 支持左右滑动切 Tab。`PageView` 默认会回收滑出视口的
页面，搜索词、筛选、滚动位置都会丢；包一层 `AutomaticKeepAliveClientMixin` 之后
切走不销毁，滑回来还在原处（`workbench_swipe_test.dart` 有断言）。

> 副作用要记住：三个页面都会一直留在树里，**测试里 `find.byType(Scrollable).first`
> 拿到的是 PageView 自己**（它排在所有页面之前），拖它只会左右翻页。要取某个页面
> 自己的列表，用 `test/support/workbench_nav.dart` 的 `pageScrollableOf(Page)`。

### 10.3 退役：`HighlightRail` / `TodayTimeline` / `DashboardHighlight`

三个文件已删除。`DashboardHighlight` 的 `taskId` / `eventId` 两个外键设计被
`FocusEntry` 继承（字段名不变），页面上的点击分支也照搬，没有回退。

### 10.4 `TaskCard` / `TaskDetailPage`：优先级与分类标签全部移除

V2.5 起卡片上没有左侧 3px 优先级色条、没有「高优先级」文案、没有分类标签；
详情页只剩「状态」一个标签。`TaskItem.priority` / `TaskItem.category` 字段仍在，
只是没有任何界面读它们（原因见 `docs/design_decisions.md` 决策 41）。

### 10.5 耗时：`null` 是一个正式取值，不是「还没填」

`durationMinutes` 现在只有两种状态，没有「默认值」这一档：

| 值 | 面板折叠行 | 卡片时间行 | 详情页 |
|---|---|---|---|
| `null` | 「未设置预计耗时」+「设置」 | 不出现「预计 …」 | 「未设置预计耗时」 |
| `45` | 「45 分钟」+「清空」+「修改」 | 「… · 预计 45 分钟」 | 「45 分钟」 |

三个细节：

1. **日历只认这个字段**：`null` 时 `startLabel` 取截止时刻、`endLabel` 留空
   （不编造时长）；有值时按「截止 − 耗时」反推起点。
2. **折叠行有「清空」**（只有已设耗时时出现），一步回到未设置；
   展开态里那个按钮叫「不设耗时」，因为它紧挨着确定 / 取消，写「清空」会被
   理解成「清空刚输入的数字」。
3. **与截止行的「清空」同名是已知代价**：两行各有 `截止` / `预计耗时` 小标题，
   测试用「按行取按钮」（`duration_custom_test` 的 `durationRow()`）而不是
   `find.text('清空')`，否则会命中两个。

### 10.6 `FocusSection` 的完成语义：勾掉就走

`FocusSection` 只显示**未完成**的事，因此：

- 行内圆环只有「空心圈」一种样子——不存在「勾上之后」的状态（`FocusStatus.completed`
  与 `FocusEntry.isCompleted` 已随之删除）；
- 勾掉之后该行立刻从板块消失，靠页面底部的 `AppFeedback`（「已标记完成 · 演示数据不保存
  + 撤销」）承担反馈；
- 所以 `onToggle` 的回调方**必须**给可见反馈，否则用户会觉得「点没了、也不知道点中了什么」。

`dashboard_focus_test.dart` 用两条用例守着：已完成的两条种子任务不出现；
勾选后「写回 store + 行消失 + 出现带撤销的提示」三件事同时成立。

---

## 十一、V2.10 变更：卡片日期块 + 创建时加图

### 11.1 `ArrangementCard` 的左侧日期块

`features/tasks/presentation/widgets/arrangement_card.dart`

卡片左侧原本只有 48dp 勾选圈；V2.10 起圈**上方**多了一列日期：

```
11月16日        ← arrangementDateBlock().date（同年省略年份，跨年写 2027年1月4日）
星期一          ← arrangementDateBlock().weekday
  ( ○ )         ← 48dp 勾选圈，位置与触控范围都没变
```

| 约定 | 说明 |
|---|---|
| 绝对日期在左、相对日期在正文 | 左边看「哪天」，正文时间行仍是「截止 明天 20:00」 |
| 没有日期就不出现 | 不编日期、不给星期；「未设置」由时间行说明 |
| `showDateBlock: false` | 日历「某一天」的面板里全是同一天，再标一遍是噪音 |
| 不接收点击 | 点日期块等于点卡片正文（进详情），不会误勾完成 |

文案由 `core/utils/date_utils.dart` 的 `shortDateLabel` / `weekdayName` 与
`arrangement_presentation.dart` 的 `arrangementDateBlock` 生成，都是纯函数，
`checklist_card_date_test.dart` 用写死的期望字符串核对（不是拿被测函数算一遍）。

时长从「相对时间 · 预计 1 小时 30 分」里拆出来单独一行：长标题 + 大字体下
两者挤一行会把时长省略掉，而时长正是要看清的信息之一。

### 11.2 `QuickAddSheet` 的「图片（可选）」

创建面板新增一段图片选择，规则只在两个地方：

| 层 | 负责什么 |
|---|---|
| `QuickAddSheet` | 选图（可逐次多张）、缩略图预览、移除；取消时删临时明文 |
| `openQuickAdd` | 安排落库拿到 ID 后逐张 `importImage`；如实汇报哪几张没存上；撤销时清附件 |

- 附件只认**安排 ID**，所以顺序不能反：先落库，再加密入库。
- 编辑模式不显示这一段：详情页的 `AttachmentSection` 已经能加、能看大图、能删。
- `picker` / `attachable` / `discardTemp` 三个参数只为测试注入（真实文件 I/O 在
  FakeAsync 里不会完成），生产默认值仍是真实实现。
- 部分失败**不说成功**：提示写明「第 2 张没存上（共 3 张），可以在这条安排的
  详情页重新添加」，安排本身不会重复创建。
- 撤销这次新建会 `listFor + delete` 清掉这批附件，避免留下界面点不到的孤儿密文。

---

## 十二、V2.11 变更：成对删除的回收站

### 12.1 `SwipeConfirmCard` 的复用

清单卡片与消息卡片共用 `design_system/components/swipe_confirm_card.dart`：
滑到触发位先吸附停住，确认弹窗盖上去时卡片仍可见；取消则原路滑回，
确认才继续滑出并回调 `onDismissed`。取消路径**不触碰数据源**，所以「数据不变」
是组件状态机保证的，不是调用方自己小心。

差异只在文案：清单侧确认框说明「安排与原消息一起进回收站、留 30 天」，
消息页维持「删除消息、留 7 天、不影响安排」的原文案。

### 12.2 `RecycleCard` 按来源显示

| 来源 | 辅助行 | 右侧 |
|---|---|---|
| 清单删除 | `任务/考试/个人安排 · 清单删除 · 时间 · 来源或手动创建` | `还剩 N 天` |
| 消息删除 | `类型 · 时间 · 来源` | `还剩 N 天` |
| 历史记录 | `历史记录 · 时间 · 来源` | `不自动清理` |

手动安排没有消息来源，显示「手动创建」而不是「来源未知」——后者会让人以为数据丢了。
详情面板里关联记录会明说「一起恢复、一起永久删除」，永久删除确认框也按来源给不同标题与正文。

---

## 十三、V2.12 变更：待选图片区与转清单面板

### 13.1 `PendingImageSection`

`features/quick_add/presentation/widgets/pending_image_section.dart` 是从快速添加
面板抽出的共享组件，负责「选、看、移除、临时明文清理」。两个创建面板都用它，
key 前缀分别为 `quick-add-image` 与 `convert-image`，测试互不干扰。

它只持临时明文路径；`handOff()` 表示所有权已交给写入方，`dispose` 就不再删。
部分失败时 `keepOnly(failed, discardDropped: false)` 只留下失败图——成功图的临时
明文已由导入函数删掉，不该再删第二次。

### 13.2 `ConvertToArrangementSheet`

与快速添加面板相比，它多出原文、来源、识别依据和「写入完成后才关闭」的约束：

| 状态 | 按钮 | 面板 |
|---|---|---|
| 可提交 | 创建安排 | 打开 |
| 写入中 | 正在创建…（禁点，系统返回键由 `PopScope` 拦住） | 打开 |
| 图片部分失败 | 重试保存图片 | 打开，显示失败序号与原因 |
| 全部成功 | — | 关闭，SnackBar 说清图片张数 |
| 数据库失败 | 创建安排 | 打开，保留所有待选图供重试 |

失败时面板不关闭，是这次的关键取舍：只有让用户留在原地，才谈得上「可重试、
可取消、状态可辨认」；写失败时消息仍是待处理，取消时才清临时明文。
