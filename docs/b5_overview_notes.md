# V2.7 B5：概览页换数据源，一个「近期安排」

> 本批次只动概览页及其直接依赖：数据源、区域结构、展示规则、完成交互、
> 排序分组、详情入口、四端同步。**不碰**日历长按拖动逻辑、日历视图动画、
> AI 接管设置、回收站数据规则、消息页三条去路（见第九节）。
>
> 一句话验收口径：**概览上只读一份正式安排；考试、任务、个人安排在同
> 一个「近期安排」里平权出现；勾完成与清单页同一套动效；改一处四处同步；
> 回收站只归档消息，不影响安排。**
>
> 版本记录：初版提交 `1557c9c`；复核发现 `confirmedArrangements` 多了一条
> `messageState != recycle`，导致「消息进回收站 → 安排从概览消失」。已撤回该
> 条件、补 7 条回归测试，见 2.3 与 8.3.1。

---

## 一、修改文件清单

### 新增

| 文件 | 作用 |
|---|---|
| `lib/features/dashboard/presentation/recent_arrangements.dart` | 概览分组的**纯函数**。`RecentGroup{overdue, today, upcoming, noDue, completed}`、`groupRecentArrangements`、`recentGroupLabel`、`compareArrangementsByTime`、`todayProgress`。不依赖任何 Widget，可单测 |
| `lib/features/dashboard/presentation/widgets/recent_arrangements_section.dart` | 「近期安排」区域本体：五组渲染 + 一个统一空状态。卡片复用 `ArrangementCard`，动效复用 `ArrangementCompletionMotion` |
| `lib/features/tasks/presentation/widgets/arrangement_completion_motion.dart` | **从清单页抽出来的共享完成动效**（泛型 `G` 表示分组枚举）。停留 / 收起 / 展开三段时序、撤销、停留卡片对账、按锚点插回原位全在这里 |
| `lib/design_system/components/arrangement_group_header.dart` | 组头组件（圆点 + 「组名 · 条数」）+ `arrangementGroupColor` + `ArrangementGroupTone`。清单页与概览页共用 |

### 改写

| 文件 | 变化 |
|---|---|
| `lib/features/dashboard/presentation/dashboard_page.dart` | **重写**。只读 `ArrangementStore.confirmedArrangements`；结构收敛为「问候 → 今日进度 → 近期安排 → 快捷操作」；删除 `OverviewGrid` / `InboxStatCard` / `FocusSection` / `DashboardMockData` 四条旧依赖；点卡片进 `ArrangementDetailPage`（只传 id）；勾完成交给共享动效层 |
| `lib/features/tasks/presentation/tasks_page.dart` | 拆掉自己那套 `_held` / `_entering` / 三个 `AnimationController`，改用共享 `ArrangementCompletionMotion<_TaskGroup>`；组头改 `ArrangementGroupHeader`；逾期组措辞委托 `overdueGroupLabel`。**行为不变，实现合并** |
| `lib/features/tasks/presentation/arrangement_presentation.dart` | 新增 `overdueGroupLabel`：组头措辞（已逾期 / 已过期 / 已逾期／已过期）唯一出处，清单页与概览页共用 |
| `lib/shared/data/arrangement_store.dart` | 复核修正 `confirmedArrangements` / `aiSuggestions` 的筛选口径：**只按 `arrangementState` 与 AI 建议判定，不看 `messageState`**（初版曾误加 `messageState != recycle`，见 2.3） |
| `lib/features/dashboard/presentation/widgets/today_progress_card.dart` | 文案从「今日任务」改「今日安排」；空态 / 全完成 / 有过期三句重写，不再假定只有任务 |

### 删除

| 文件 | 原因 |
|---|---|
| `lib/features/dashboard/presentation/widgets/overview_grid.dart` | 旧「今日概览」四宫格（今日待办 / 已完成 / 今日日程 / 最近考试），四张卡都只做跳转筛选，与「近期安排」回答同一个问题 |
| `lib/features/dashboard/presentation/widgets/inbox_stat_card.dart` | 旧「待处理消息 / 待确认」统计卡 |
| `lib/features/dashboard/presentation/widgets/focus_section.dart` | 旧「重点事项」区，与「近期安排」重复 |
| `lib/features/dashboard/mock/dashboard_mock_data.dart` | 旧投影层：把 TaskItem + CalendarEvent 拼成 `FocusEntry`，同一条安排会重复出现 |
| `lib/shared/models/focus_entry.dart` | 上面那份投影的模型，随投影层一起走 |
| `test/dashboard_focus_test.dart` | 跟着 `FocusEntry` 走 |

### 前后对比

```
B4 前：DemoTaskStore.items ┐
        DemoCalendarStore   ├→ DashboardMockData.snapshot() → FocusEntry[] → 四个区域
        DemoInboxStore      ┘        （按标题猜类型、同一条可能重复）

B5 后：ArrangementStore.confirmedArrangements → groupRecentArrangements() → 一个「近期安排」
        （arrangementState == active && !isAiSuggested，三类平权）
```

---

## 二、数据源迁移说明

### 2.1 唯一入口

概览只认一个入口：`ArrangementStore.instance.confirmedArrangements`。
页面里没有第二处 `where`，也没有中间快照（`DashboardSnapshot` 已删）。

页面不再判断「这条是不是 AI 建议」，也不看消息状态——**口径下沉到 Store**。
理由：页面各写一份过滤，迟早有一处漏掉，于是同一件事在两个页面「在 / 不在」。

### 2.2 保留的三个旧 Store 是什么状态

`DemoTaskStore` / `DemoCalendarStore` / `DemoInboxStore` **仍在**，因为日历页与
消息页还在读它们（B6 才统一）。B5 只是让**概览**绕开它们，与 B4 对清单页
的处理一致。概览页里已经没有任何对这三个 Store 的 import。

### 2.3 一次走偏与撤回：**不能**按 `messageState` 过滤安排（复核结论）

B5 初版在这里加过一条 `a.messageState != MessageState.recycle`，理由是
「用户把消息扔进回收站，就是不要这条了」。**那个推断是错的**，它把两条独立
的轴混成了一条，造出一组自相矛盾的状态：

| 消息 | 安排 | 清单 | 日历 | 概览（错误版） |
|---|---|---|---|---|
| `recycle` | `active` | 显示 | 显示 | **不显示** |

同一条安排在三个页面两种答案。更要紧的是它违反了 B2 立下的规则：

> **删消息不连带删安排。**

用户删的是「那条聊天通知」，不是「我为它排好的事」。他可能已经在这件事上花了
两个小时，凭什么因为清理了一个消息盒子就把计划抹掉。

**正确口径只有两条，一行都不能多：**

```dart
_items!.where((a) => a.isActive && !a.isAiSuggested)
// isActive 就是 arrangementState == active
```

`aiSuggestions` 同样去掉 `messageState` 条件——建议也不会因为消息进回收站而
从日历消失（消息在回收站里时，它挂的建议仍按原样显示）。

撤回后的三档行为（`test/recycle_keeps_arrangement_test.dart` 逐条守）：

| 用户动作 | 消息 | 安排 |
|---|---|---|
| 删消息（进回收站） | 从待处理 / 已处理消失，进回收站 | **不动**，清单 / 概览 / 日历照常显示 |
| 撤销删除（`undoRecycle`） | 回到删除前的状态 | 不动 |
| 永久删除（`purgeMessage`） | 彻底不存在 | `clearMessage` 剥掉 messageId / origin / 原文 / 接收时间，**变成手动安排**；来源区域整块隐藏，不显示「来源未知」 |

要让安排消失，唯一的路是删安排本身（`removeArrangement`）。

**这条口径现在的边界很干净**：`messageState` 只决定「这条消息在消息域的哪一栏」，
`arrangementState` 只决定「这条安排在清单 / 概览 / 日历里在不在」。两者互不越界。

### 2.4 概览与清单读的是同一份数据

`dashboard_recent_test` 有一条专门守这个口径：同一个标题在概览与清单里
必须是同一条记录（同 id），不是两份各自维护的副本。

---

## 三、展示规则：三类在一张单子上

| 维度 | 考试 | 任务 | 个人安排 |
|---|---|---|---|
| 类型标签 | `考试`（橙） | `任务`（蓝） | `个人安排`（绿） |
| 时间语义 | 开始时刻 | 截止时刻 | 开始时刻 |
| 有时间的卡片文案 | `今天 15:00` | `截止 今天 16:00` | `今天 17:00` |
| 有时长 | `时长 2 小时` | `预计 1 小时` | `时长 1 小时` |
| 没有时间 | `未设置时间` | `未设置截止时间` | `未设置时间` |
| 过期文案 | `已过期` | `已逾期` | `已过期` |
| 只有日期没有时刻 | `11月17日（全天）`，**不补 00:00** | 同左 | 同左 |

颜色、文案、状态判定全部来自 `arrangement_presentation.dart`，概览页自己
不写任何颜色常量或中文状态词。类型标签颜色沿用 B4（橙 / 蓝 / 绿）。

**来源行**：`ArrangementCard` 只在 `origin != null` 时画来源行。手动建的安排
`origin` 为 null，因此**不显示来源行**，也不会出现「来源未知」占位——
「来源未知」只给「确实来自消息但字段缺失」的历史数据。

**未确认的 AI 建议不进近期安排**：由数据源保证，组件不再过滤一次。

### 逾期组组头的三类措辞

| 组内构成 | 组头 |
|---|---|
| 全是任务 | `已逾期 · n` |
| 全是考试 / 个人安排 | `已过期 · n` |
| 三类混在一起 | `已逾期／已过期 · n` |

与清单页同一份实现（`overdueGroupLabel`）。卡片仍显示自己的准确状态，
组头只是这一组的概览，不替卡片改词。

---

## 四、完成交互与动效复用

### 4.1 为什么把动效抽出来

用户要求「概览的完成动画必须与清单页是同一套组件和时序」。两页各写一份
`AnimationController` 是不可能保持一致的：B4 的清单一套是 600/240/200ms
三段，谁复制时手滑写成 500ms，用户就会在两个页面看到两种手感。

所以把清单页原来那一整套逻辑抽成 `ArrangementCompletionMotion<G>`：

```dart
late final ArrangementCompletionMotion<RecentGroup> _motion;
_motion.toggle(arrangement, group: g, index: i, nextId: id, reduceMotion: reduceMotion);
_motion.wrap(card, arrangement.id);   // 渲染时把停留卡片插回原位
_motion.insertGhosts(groups);         // 分组后按锚点插回
_motion.reconcile();                  // 别处改了数据时丢掉对不上的停留卡
_motion.undo(arrangement);            // 撤销
```

泛型 `G` 就是为了让两页共用：清单用 `_TaskGroup`（六组），概览用
`RecentGroup`（五组），动效逻辑一行都不用改。

### 4.2 时序（两页完全相同）

| 阶段 | 时长 | 表现 |
|---|---|---|
| `kCompletionHold` | 600ms | 原地显示已完成样式（勾选 + 轻微缩放），**数据已经写进 Store**，但卡片不动 |
| `kCompletionCollapse` | 240ms | 透明度 → 0，高度收起 |
| — | 0 | 重新分组排序，卡片出现在「已完成」组 |
| `kCompletionEntrance` | 200ms | 新位置淡入 + 轻微上移 |

关键顺序：**先改数据、后动视图**。停留期内用户看到的是「已经勾上了」，
而不是「点了没反应」。

### 4.3 撤销

- 停留期内再点一次 = 取消完成，状态不会来回翻转（有专门用例守）；
- 收起动画进行中再点 = 忽略，不打断也不重复；
- 提示条 4 秒内「撤销」→ 只翻 `isCompleted`，**不改** `arrangementType`、
  `origin`、`dueAt`、`durationMinutes`，**不新建**记录（同 `arrangementId`）；
- `SnackBar.persist = false` 必须显式写：带 action 的 SnackBar 默认永久挂着。

### 4.4 完成后去哪

进「已完成」组，**不删除**。用户还能点开详情、还能撤销。

### 4.5 系统「减少动画」

`MediaQuery.disableAnimations` 为真时跳过位移，直接写状态 + 给文字反馈，
不做假动画。

---

## 五、排序与分组

### 5.1 五组，顺序即渲染顺序

`已逾期 / 已过期` → `今天` → `接下来` → `无明确时间` → `已完成`

判定顺序（一条只进一组，先判先赢）：

1. `isCompleted` → 已完成
2. `arrangementStatusOf == overdue` → 逾期组
3. `dueAt == null` → 无明确时间
4. `dueAt` 是今天 → 今天
5. 其余 → 接下来

### 5.2 四条硬规则

- **不重复**：先判完成再判逾期，已完成的逾期任务只算「已完成」；
- **没时间不判逾期**：`dueAt == null` 永远 `pending`，它连哪天做都没定；
- **只知道日期就按当天结束算**：`dueHasTime == false` 时用日期比较，
  今天的事过了零点不会立刻变红；
- **不补时间**：只知道日期就显示「（全天）」，不塞一个 00:00 当真实时刻。

### 5.3 组内排序

按 `dueAt` 升序；没有时间的排最后；同一时刻按标题。第三条是为了顺序稳定——
不稳定的话，新增一条会让两条同时间的卡片互换位置，看着像列表在乱跳。

### 5.4 空组与空页

- **空组不显示标题**（空着的小标题只会让人找「是不是漏了」）；
- **整页只给一个统一空状态**：`近期没有安排` / `在清单里添加考试、任务或个人安排，
  这里会立刻出现`。三类各给一个空状态等于什么都没说。

### 5.5 今日进度

`todayProgress` 只数 `dueAt` 落在今天的安排，三类一起算。没设时间的不进分母
（否则「今天的完成率」永远到不了 100%）。`overdue` 是 `pending` 的子集，
不是额外相加。

---

## 六、详情入口

任意条目点进去都是**同一个** `ArrangementDetailPage`，只传 `id`：

```dart
Navigator.of(context).pushNamed(
  AppRoutes.arrangementDetail,
  arguments: ArrangementDetailArgs(id: arrangement.id),
);
```

为什么不传整条记录：详情页要用**打开那一刻**的最新值。传快照会让用户看到
已经被别处改过的旧数据。

详情页字段：名称、类型、状态、日期时间、预计耗时、地点、备注、完成状态、
来源应用、来源类型、群名 / 私聊对象、发送人、原消息、编辑、删除（可撤销）。
手动安排不显示「来源未知」；记录已被删掉时给状态页，不拿旧快照硬画。

---

## 七、四端同步：改一处，四处跟着变

概览、清单、日历、消息读的是同一条 `Arrangement`。概览订阅 `ArrangementStore`
的 `notifyListeners()`，所以：

| 动作 | 概览的表现 | 谁写的 Store |
|---|---|---|
| 消息转安排 | 立即出现（无来源时也不卡） | `convertToArrangement` |
| 概览勾完成 | 停留 → 收起 → 落进「已完成」 | 概览自己 |
| 清单勾完成 | 概览上同一条变「已完成」并换组 | 清单页 |
| 清单改时间 / 改类型 | 概览立即换组、换标签 | `openEditArrangement` |
| 日历长按拖动 | 概览时间跟着变、可能换组 | 日历页 |
| 删除（任一入口） | 概览立即移除 | `removeArrangementSnapshot` |
| 消息进回收站 | **概览照旧显示**它挂的安排 | `moveToRecycle`（只改 `messageState`） |
| 永久删除消息 | 安排变成无来源安排，**仍在概览** | `purgeMessage`（`clearMessage`） |

消息侧：安排被删后，消息**保留在已处理**、详情显示「关联安排已删除」、
**不自动回待处理**，也不允许从概览重新创建（创建入口在清单 / 快速添加）。

---

## 八、测试与检查结果

### 8.1 `flutter analyze`

```
Analyzing taskflow...
No issues found! (ran in 3.7s)
```

### 8.2 全量测试

```
00:30 +449: All tests passed!
```

449 条，0 失败。B5 之前是 429 条（其中 11 条因旧概览断言失败），本批次净增 20 条。

> **跑测试前必须清代理**：本机 `http_proxy/https_proxy` 指向本地代理端口时，
> `flutter_tester` 的 WebSocket 握手会被代理拦掉，表现为
> `Unable to connect to flutter_tester process: Invalid WebSocket upgrade request`
> 且 43 个文件全部「loading 失败」。正确姿势：
>
> ```bash
> env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY flutter test
> ```

### 8.3 用户指定必须补的五类测试

| 类别 | 要求 | 实际 | 位置 |
|---|---|---|---|
| 数据源 | 8 | 8 | `dashboard_overview_test`（6）+ `dashboard_recent_test`（1）+ `design_system_test`（1） |
| 完成交互 | 7 | 10 | `dashboard_overview_test` 概览侧 4 + `task_completion_animation_test` 共用动效 6 |
| 四端同步 | 6 | 8 | `time_and_sync_test`（3）+ `inbox_pending_paths_test`（1）+ `calendar_block_drag_test`（2）+ `dashboard_overview_test`（2） |
| 分组与文案 | 7 | 10 | `dashboard_recent_test`（6）+ `dashboard_overview_test`（1）+ `arrangement_overdue_group_label_test`（3） |
| 详情与适配 | 5 | 7 | `home_to_detail_test`（3）+ `arrangement_entry_points_test`（4） |
| **回收站不摘安排（复核追加）** | 7 | 7 | `recycle_keeps_arrangement_test`（7），逐条对应复核清单 |

### 8.3.1 复核追加的 7 条（`test/recycle_keeps_arrangement_test.dart`）

| 复核清单项 | 用例 |
|---|---|
| 消息已生成 active 安排后进入回收站，清单仍显示 | ✅ 第 1 条 |
| 同一情况下，概览仍显示 | ✅ 第 2 条 |
| 同一情况下，日历仍显示 | ✅ 第 3 条 |
| 回收站只隐藏消息，不隐藏关联安排 | ✅ 第 4 条（消息离开待处理/已处理、进回收站；安排 `confirmedArrangements` 里还在） |
| 永久删除消息后，安排转为无来源安排，三处仍显示 | ✅ 第 5 条（顺带断言不出现「来源未知」） |
| 未确认 AI 建议仍不显示在概览 | ✅ 第 6 条（撤回回收站过滤 ≠ 放开 AI 建议） |
| 同一 arrangementId 在清单、概览和日历中保持一致 | ✅ 第 7 条（卡片 widget 读 `arrangement.id`，日历读 `sourceTaskId`） |

这 7 条都走**真实路径**：`store.convert('msg-007', …)` → `store.moveToRecycle('msg-007')`，
不手搓 `Arrangement(...)`。手搓能造出库里永远不会出现的状态，测了也不算数。

### 8.4 新增 / 改写的测试文件

| 文件 | 条数 | 说明 |
|---|---|---|
| `test/dashboard_recent_test.dart` | 15 | **新增**。分组 5、组内排序 2、组头措辞 5、今日进度 2、数据源口径 1。全是纯函数测试，不渲染 |
| `test/dashboard_overview_test.dart` | 19 | **重写**。页面结构 3、数据源 5、完成交互 4、混排 1、快捷操作 2、适配 4 |
| `test/home_to_detail_test.dart` | 3 | **重写**。三类都进 `ArrangementDetailPage`，任务显示「截止时间」、个人安排显示「时间」，返回后仍在概览页 |
| `test/time_and_sync_test.dart` | 8 | **改写 3 条**。勾选同步、删除同步、无时间不计进度。旧的 `pendingCount` / `scrollToTodayTodo` 辅助函数随旧文案一起删掉 |
| `test/recycle_keeps_arrangement_test.dart` | 7 | **复核追加**。回收站只归档消息、不归档安排（见 2.3 与 8.3.1） |
| `test/design_system_test.dart` | — | 「首页统计由任务/日历聚合」改成「概览统计与统一数据源同一口径」 |
| `test/arrangement_store_test.dart`、`calendar_category_test.dart`、`app_navigation_test.dart`、`features_interaction_test.dart`、`screen_adaptation_test.dart`、`task_add_flow_test.dart` | — | 旧概览文案断言批量替换（`今日概览` → `近期安排`） |

### 8.5 适配

| 场景 | 结果 | 覆盖位置 |
|---|---|---|
| 360dp | 无溢出 | `screen_adaptation_test`、`dashboard_overview_test`（360×780） |
| 412dp | 无溢出 | `screen_adaptation_test` |
| 600×960 大屏 / 折叠屏外屏 | 无溢出 | `screen_adaptation_test` |
| 深色主题 | 无溢出，颜色走色板 | `dashboard_overview_test`、`features_interaction_test` |
| 1.35 倍字体 | 无溢出，完成圆圈不被裁剪 | `dashboard_overview_test`、`screen_adaptation_test` |
| 长标题 | 折行不溢出，整条留在树上 | `dashboard_overview_test` |
| 长来源（`2024级高数A班学习交流群`） | 不溢出、不硬截断 | `dashboard_overview_test`（360dp 用例） |
| 无日期 / 无时间 / 无耗时 | 显示「未设置…」，不补假值 | `dashboard_overview_test`、`dashboard_recent_test` |
| 三类混排 | 标签各按自己颜色 | `dashboard_overview_test` |
| 同一时刻多条 | 各出现一次，不吞并、不重复 | `dashboard_overview_test`「混排」组 |
| 已完成与未完成混排 | 同屏，已完成在后 | `dashboard_overview_test`「混排」组 |

### 8.6 真机视觉：**待补**

本批次所有结论均来自 widget test 与静态分析，**没有**真机截图 / 录屏。
与 B4 一样，补测口径是不替代的：手势跟手性、状态栏高度、深色下的真实对比度、
动画在 60/120Hz 上的观感，只有真机能看。

待补截图清单（按 B4 编号续）：

| 编号 | 内容 |
|---|---|
| B5-01 | 概览首屏（浅色，412dp，有逾期 + 今天） |
| B5-02 | 概览首屏（深色，412dp） |
| B5-03 | 概览 360dp + 1.35 倍字体（检查长标题折行） |
| B5-04 | 勾完成的三个中间帧：停留 / 收起 / 落进已完成 |
| B5-05 | 撤销提示条 + 撤销后回到原组 |
| B5-06 | 空状态（一条安排都没有） |
| B5-07 | 概览点进详情 → 返回仍在概览 |
| B5-08 | 消息转安排后切回概览，新条目在列表里 |

---

## 九、明确没做的事（避免误解为已完成）

- **日历数据源没换**。日历仍读 `ArrangementStore.arrangements`（只滤 active，
  含 AI 建议）。与清单的差别只有 AI 建议一项，**与回收站无关** → B6。
- **`DemoTaskStore` / `DemoCalendarStore` / `DemoInboxStore` 没删**。消息页与
  日历页还在用；B6 / B7 收尾时才拆。
- **没做类型筛选**。概览不做「只看考试」这类切换，筛选是清单页的事。
- **概览不支持左滑删除**。删除入口在详情页，避免首页误删。
- **没做下拉刷新**。数据靠 `ArrangementStore` 推送，不需要手动拉。
- **没有真实推送 / 通知**。项目一全程离线演示数据。
- **版本号没动**，仍是 `2.6.0+20`。B 系列（B1–B8）做完再统一定版。

---

## 十、已知限制与下一批次待办

| 编号 | 限制 | 影响 | 计划 |
|---|---|---|---|
| L1 | 日历读 `arrangements`（含未确认 AI 建议），清单 / 概览读 `confirmedArrangements`（不含） | 这是**有意的分工**：日历要把建议画成虚线的「待确认」块，清单不能把模型的想法当成用户的安排。**与回收站无关**——回收站只归档消息，三个页面对安排一视同仁 | B6 若统一，应让日历主列表也读 `confirmedArrangements`、建议区单独取 `aiSuggestions`，而不是把建议塞回主列表 |
| L2 | 概览分组是五组、清单是六组 | 同一批数据在两页组名不完全对应（概览没有「3 天内」与「未来」的区分） | 有意为之：概览一屏扫读，分太细要滑三屏。若验收觉得别扭，B6 可统一为六组 |
| L3 | 详情页删除后返回概览，无「已删除」占位 | 用户只看到条目消失 + 提示条 | 提示条已够，暂不改 |
| L4 | 真机视觉未验（见 8.6） | 手感与深浅色对比度无真机证据 | 待真机补测 |
| L5 | 概览无分页 / 无「查看更多」收起 | 安排很多时首屏很长 | 可与 L2 一起在 B6 评估 |

### 下一批次（B6）建议顺序

1. 日历读 `confirmedArrangements`，建议区改读 `aiSuggestions`（解 L1）；
2. 拆 `DemoCalendarStore`，日历直接吃 `ArrangementStore`；
3. 概览 / 清单分组口径对齐评估（解 L2）；
4. 真机补测 B5-01 ~ B5-08。

---

## 十一、验收状态

### 11.1 代码验收：**通过**（2026-11-21 复核修复后）

| 项 | 结果 |
|---|---|
| 概览改读 `ArrangementStore` | ✅ |
| 三类安排都能显示与完成 | ✅ |
| 完成动画与清单复用同一组件 | ✅ |
| 未确认 AI 建议已排除 | ✅ |
| 未来安排分组问题已修 | ✅ |
| **回收站消息关联的安排不再从概览消失** | ✅ 复核修复，撤回 `messageState != recycle`，补 7 条回归 |
| `flutter analyze` | ✅ No issues found |
| `flutter test` | ✅ 449 条全通过 |

### 11.2 视觉验收：**待补**

真机截图与录屏（B5-01 ~ B5-08，见 8.6）尚未做，作为最终视觉验收证据补做。
在那之前，本批次的结论只覆盖「代码行为 + 布局层适配」，不含真机手感与真实
对比度。

### 11.3 本次复核留下的教训

**跨纬度的过滤条件不要凭直觉加。** `messageState` 与 `arrangementState` 是两条
正交的轴，在「查安排」的地方引入「查消息状态」的条件，一定会让某两个页面对同
一条记录给出不同答案。写类似过滤时先问一句：**这个字段决定的是「这条消息在
哪」，还是「这条安排在哪」？**

另一条：**测试也能固化 bug。** 初版有一条「回收站里的记录不显示」的用例，
它把错误行为写成了期望值，于是全绿。复核时把它反了过来——测试断言的方向，
本身就承载着产品规则。
