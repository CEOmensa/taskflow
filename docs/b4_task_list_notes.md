# V2.7 B4：清单页吃中央数据源，三类安排平权

> 本批次只动「安排」这条主线：清单页、安排详情页、编辑面板、消息/日历两个第二入口。
> 消息域（B3）与回收站（B2）的行为不变；概览页仍走旧投影，留给 B5。
>
> 一句话验收口径：**清单里能看见考试、任务、个人安排三类；三类的标签、完成、
> 详情、编辑、删除、来源与原文关联全部可用；没有一条考试被投影成任务。**

---

## 一、修改文件清单

### 新增

| 文件 | 作用 |
|---|---|
| `lib/features/tasks/presentation/arrangement_presentation.dart` | 三类的状态 / 文案 / 色调唯一来源。`ArrangementStatus{pending, completed, overdue}`、`arrangementStatusLabel`（任务「已逾期」/ 其他「已过期」）、`arrangementTimeLabel`、`arrangementTimeFieldLabel`、`arrangementDurationLabel`、`arrangementTypeTone`。**不依赖 `TaskItem`** |
| `lib/features/tasks/presentation/widgets/arrangement_card.dart` | 清单卡片，入参是 `Arrangement`。类型标签有才显示（缺类型时不补「个人安排」）、耗时文案任务写「预计 X」/ 其他写「时长 X」、来源行 `MessageOriginLine`、左滑走 `SwipeConfirmCard` |
| `lib/features/tasks/presentation/arrangement_detail_page.dart` | **三类共用的安排详情页**（`/arrangements/detail`）。只吃 id，回 Store 取记录；被删掉时给状态页而不是硬画旧快照 |
| `lib/design_system/components/check_circle.dart` | 从 `TaskCard` 里抽出来的 `CheckCircle`（公开），保证清单卡与概览卡的圆环是同一个组件 |

### 改写

| 文件 | 变化 |
|---|---|
| `lib/shared/data/arrangement_store.dart` | 新增 B4 三段写入口：`createArrangement`（手动三类，`messageId = null`）、`updateArrangement`（允许改类型，并清 `legacyCalendarType`）、`removeArrangementSnapshot` + `restoreRemoved`（快照式删除/撤销）。新增两个只读口径：`confirmedArrangements`（正式安排，清单 / 概览用）与 `aiSuggestions`（未确认建议，只在日历）。新增 `_nextManualId()`：微秒时间戳撞车时加 `-2/-3` 后缀，避免 `add` 撞主键静默覆盖 |
| `lib/shared/models/arrangement.dart` | `copyWith` 增加 `clearLegacyCalendarType`，改类型时能真正把历史「学习计划」类型清掉 |
| `lib/features/tasks/presentation/tasks_page.dart` | 重写。数据源从 `DemoTaskStore.items` 改成 `ArrangementStore.confirmedArrangements`（**页面不再自己写 `.where((a) => !a.isAiSuggested)`**）；组头按组内实际类型给「已逾期 / 已过期 / 已逾期／已过期」；卡片换 `ArrangementCard`；点卡片进 `arrangementDetail`；左滑删文案改「删除这条安排？」；勾选提示改「已标记完成」；添加入口改「添加安排 · 考试 / 任务 / 个人」；顺手修 `daysUntil` 参数顺序 bug（见第四节） |
| `lib/features/quick_add/presentation/quick_add_sheet.dart` | 新增 `editingArrangement`；编辑安排时显示类型三选一；时间字段标签按类型（截止 / 时间）、空值文案（不设截止时间 / 不设时间）、底部说明三类分别重写 |
| `lib/features/quick_add/presentation/quick_add_fab.dart` | 新增 `openEditArrangement`：回 Store 取最新 → 面板 → `updateArrangement` → 提示条「撤销」按旧值（含旧类型）回滚 |
| `lib/features/inbox/presentation/inbox_message_actions.dart` | `openArrangement` 三类统一进 `arrangementDetail`，不再按类型分流；`!isActive` 时提示「关联安排已删除，原消息仍然保留」 |
| `lib/features/inbox/presentation/widgets/message_detail_sheet.dart` | `canOpenArrangement = hasArrangement`（不再限定 task）；关联安排行改成「关联安排：X（考试）」，删掉「请在日历中查看」 |
| `lib/features/calendar/presentation/widgets/event_detail_sheet.dart` | 重写。用 `byId(event.sourceTaskId ?? event.id)` 定位记录；三类都能「查看关联安排」和「标记完成」；「启动专注」只给任务；记录不存在时说「这条安排已经不在清单里了」 |
| `lib/navigation/navigation_config.dart` / `app_navigation.dart` | 新增 `/arrangements/detail` 路由与 `ArrangementDetailArgs` |
| `lib/design_system/components/task_card.dart` | 删掉私有 `_CheckCircle`，改用共享组件 |

### 未删除但仍在使用

`DemoTaskStore` / `DemoCalendarStore` / `DemoInboxStore` 三个兼容适配器都还在：
概览页与日历页仍读它们（B5 / B6 才统一）。B4 只是让**清单页与详情页**绕开它们。

---

## 二、三类在一张单子上的口径

### 2.1 一条安排能怎么被表达

| 维度 | 考试 | 任务 | 个人安排 |
|---|---|---|---|
| 类型标签 | `考试`（橙） | `任务`（蓝） | `个人安排`（绿） |
| 时间语义 | 开始的时刻 | 截止的时刻 | 开始的时刻 |
| 卡片时间文案 | `今天 15:00` | `截止 今天 16:00` | `今天 17:00` |
| 详情字段名 | `时间` | `截止时间` | `时间` |
| 耗时文案 | `时长 2 小时` | `预计 1 小时` | `时长 1 小时` |
| 状态文案（过期） | `已过期` | `已逾期` | `已过期` |
| 勾完成含义 | 这场考过了 | 这件事做完了 | 这件事办完了 |
| 出现在日历 | 是（有 `dueAt` 时） | 是 | 是 |

> 「已逾期 / 已过期」分开写不是措辞洁癖：一场考完的考试不是「逾期没交」，
> 用「逾期」会让用户以为自己还欠着什么。
>
> **组头也跟着变（B4 验收第 2 条拍板，2026-11-21）**：这一组的措辞取决于组里
> 实际有什么，而不是固定写「已逾期」——
>
> | 组内构成 | 组头 |
> |---|---|
> | 全是任务 | `已逾期` |
> | 全是考试 / 个人安排 | `已过期` |
> | 三类混在一起 | `已逾期／已过期` |
>
> 卡片仍然显示自己的准确状态（考试「已过期」、任务「已逾期」），组头只是这一组
> 的概览，不替卡片改词。实现见 `tasks_page.dart` 的 `_groupLabel`，证据见
> `test/arrangement_overdue_group_label_test.dart` 三条用例。

### 2.2 分组与排序

分组口径与 V2.6 一致，只是现在三类一起分：
`已逾期 / 今天 / 即将到期（3 天内）/ 未来 / 无截止时间`，已完成单独成组。

**不按类型分区**：一张单子上三类混排，靠卡片上的类型标签区分。
把「今天要做什么」切成三个抽屉，用户还得自己把三张单子拼起来看。

### 2.3 数据流

```
ArrangementStore（唯一可写数据源）
   ├─ 清单页        confirmedArrangements（正式安排，不含未确认 AI 建议）
   ├─ 概览页        confirmedArrangements（B5 起改；现阶段仍读 DemoTaskStore）
   ├─ 日历页        arrangements（含 AI 建议，建议区要画虚线）+ aiSuggestions
   ├─ 安排详情页    byId(id)
   ├─ 编辑面板      updateArrangement(id, type: …)
   ├─ 消息「查看关联安排」 → /arrangements/detail
   └─ 日历事件详情  byId(sourceTaskId ?? id)
```

三条写入口都要过 Store，没有第二条路径：

| 操作 | 入口 | Store 方法 |
|---|---|---|
| 新建（三类） | 清单页「添加安排」/ 全局 FAB | `createArrangement(type: …)` |
| 编辑（含改类型） | 详情页「编辑安排」 | `updateArrangement(id, type: …)` |
| 删除 + 撤销 | 详情页「删除安排」/ 清单左滑 | `removeArrangementSnapshot` + `restoreRemoved` |

**删除为什么用快照**：B3 之前「先记 `TaskItem` 再恢复」，而考试与个人安排根本没有
`TaskItem` 形态，撤销回来会退化成任务型。快照里带着原样的类型、时间、来源和原文。

### 2.4 未确认的 AI 建议不进清单（B4 验收第 1 条拍板，2026-11-21）

**规则**：清单只显示**正式的 active 安排**；`isAiSuggested == true` 且未被用户确认的
记录不进入清单。

- 清单 / 概览 → `ArrangementStore.confirmedArrangements`（`isActive && !isAiSuggested`）
- 日历建议区 → `ArrangementStore.aiSuggestions`（继续虚线 + 「待确认」，等 B7 接管流程）
- **不要在页面里散落 `.where((a) => !a.isAiSuggested)`**：这条口径只允许有一个出处，
  否则迟早漏一处，同一件事在两个页面上「在 / 不在」

**为什么**：AI 提的「学习计划」在用户点确认之前只是建议，不是他认下的安排。直接摊进
清单等于模型替他决定了「今天要自习两小时」——那是越权，不是帮忙。

**B7 的接口约束**：用户确认 AI 建议时，必须把它**转成三类正式安排之一**
（考试 / 任务 / 个人安排），转换后清单、概览、日历三处同步显示。不允许新增
「第四类」或让 `isAiSuggested == true` 的记录直接出现在清单里。

**证据**：`test/arrangement_list_three_types_test.dart` 第 8 条（未确认建议不进清单、
不计入总数）、`test/arrangement_type_change_test.dart` 第 4 条（改成考试后立即被
`confirmedArrangements` 收录）。

---

## 三、测试清单

### 新增

| 文件 | 条数 | 覆盖 |
|---|---|---|
| `test/arrangement_three_types_test.dart` | 10 | 数据层：三类都能建且不混进消息域、同微秒连建两条不覆盖、编辑可改类型且清 `legacyCalendarType`、清空时间/耗时是真清空、三类都能勾完成、删除+撤销三类原样回来、消息派生安排删除后原消息显示「关联安排已删除」且撤销复活、清单查询只给 active 三类；**新增 2 条**：正式口径与建议口径不重叠且相加等于 `arrangements`、确认建议后才进正式清单（B7 的数据前提） |
| `test/arrangement_list_three_types_test.dart` | 8 | 界面层：三类同屏 + 类型标签 + 时间文案按类型分开、三类都能在清单上勾完成、点考试进安排详情（「时间」而非「截止时间」）、消息派生考试详情有来源与原消息、编辑面板能改类型（任务→考试）、详情页删除 + 撤销后类型不丢、左滑删文案说「安排」、未确认 AI 建议不进清单且不计入总数 |
| `test/arrangement_entry_points_test.dart` | 4 | 第二入口：消息「查看关联安排」考试/个人安排都进安排详情、已删除安排的消息不给入口、日历事件详情三类都能标记完成（只有任务给「启动专注」）、日历 →「查看关联安排」考试进安排详情页 |
| `test/arrangement_type_change_test.dart` | 4 | 第 3 条拍板的六项约束：改类型清 `legacyCalendarType`、更新 `arrangementType`、任务→考试离开任务投影并进日历、考试→任务进任务投影按任务规则显示、标题/来源/原文/时间/耗时/完成态全保留、不新增记录且 `messageId` 不变 |
| `test/arrangement_overdue_group_label_test.dart` | 3 | 第 2 条拍板的组头三态：全任务「已逾期」、全考试/个人「已过期」、混排「已逾期／已过期」，同时断言卡片仍各说各的准确状态 |

### 改写（13 个既有文件）

`task_add_flow_test`、`task_edit_test`、`task_no_category_priority_test`、`duration_custom_test`、
`task_completion_animation_test`、`task_swipe_confirm_test`、`features_interaction_test`、
`round4_regression_test`、`time_and_sync_test`、`message_origin_test`、`dashboard_overview_test`、
`workbench_swipe_test`、`inbox_processed_list_test`

改动集中在三类断言：
1. 入口文案「添加任务 · 设置截止时间等」→「添加安排 · 考试 / 任务 / 个人」，面板标题「添加任务」→「添加安排」；
2. 详情页标题「任务详情」→「安排详情」，删除按钮「删除任务」→「删除安排」；
3. 清单条数不再写死 9/10，改为按 `ArrangementStore.instance.arrangements` 里
   `!isAiSuggested` 的条数算——写死会在每次改种子时误报。

### 结果

- `flutter analyze`：**No issues found**（lib + test）
- `flutter test`：**427 条全绿**（B3 结束时 398；B4 主体 +20，验收拍板 +9）
- 单独跑 B4 五个文件：**29 条全绿**

> ⚠️ 一个测试写法坑（本次真的踩到了）：`ArrangementStore get store => …;` 必须写在
> **顶层**。写进 `main()` 里会被当成名为 `get` 的局部变量，于是所有 `store.xxx`
> 报 `undefined_method`，而 `flutter test` 只在加载阶段报 parser 错，看起来像
> 「整批用例没跑」。

---

## 四、顺手修掉的一个潜伏 bug

`tasks_page.dart` 分组时把 `AppDateUtils.daysUntil` 的参数写反了（`now, due`），
得到的天数恒为负，于是 **「未来」分组永远是空的**，所有远期安排都被塞进
「即将到期（3 天内）」。

正确调用是 `daysUntil(due, now)`。修复后：一周后的事进「未来」，三天内的事留在
「即将到期」。这条属于长期潜伏的显示错误，用户在清单里看到的是「所有事都很急」。

---

## 五、兼容项与清理计划

B3 保留的兼容项继续保留，B4 新增两条。**清理的前提都是先确认没有页面再读它们。**

| 兼容项 | 现在谁还在读 | 计划 |
|---|---|---|
| `legacyMessageStatus` / `legacyConvertedToTask` | 无人读（B3 起新页面全不读） | B8 统一删字段 |
| `legacyCalendarType` | 日历渲染（历史「学习计划」三条仍要紫色虚线） | B6 日历统一三类后删 |
| `legacyPriority` / `legacyCategory` | 无人读（V2.5 起从界面退役） | B8 一起删 |
| `InboxFilter` / `openTab(messageFilter:)` | 无人读（B3 起消息页无筛选） | B8 删签名 |
| `insertMessage` | 导入页仍在用 | B7 随导入链路一起收 |
| `DemoTaskStore` | **概览页**（B5 改） | B5 后降级为只读投影，B8 删 |
| `DemoCalendarStore` | **日历页**（B6 改） | B6 后同上 |
| `DemoInboxStore` | 导入页 | B7/B8 |
| `TaskCard` / `TaskDetailPage` | 概览页「今日待办」、日历任务事件 | B5/B6 收敛后与 `ArrangementCard` / `ArrangementDetailPage` 合并 |

---

## 六、明确没做的事（避免误解为已完成）

1. **概览页还是只认任务型**。它读 `DemoTaskStore.items`，所以「今日待办」里看不到
   考试与个人安排。B5 的题目，本批次不动。
2. **清单不显示未确认的 AI 建议**——这是**已拍板的正式规则**（见 2.4 与第七节第 1 条），
   不是权宜之计。日历上的虚线块继续保留，等 B7 接管流程把它们转成正式安排。
3. **日历仍按四类渲染**（含历史「学习计划」）。B6 统一。
4. **没有新增排序 / 按类型筛选**。三类混排 + 类型标签是刻意的：排序与筛选是 B5 概览
   与 B6 日历统一之后才好定口径。
5. **改动仍然只在内存里**，退出应用恢复种子数据（演示模式不变）。

---

## 七、三处拍板结果（2026-11-21 已定，已落进代码与测试）

> 本节原名「需要你确认的三处判断」。三条都已由用户拍板，下面是**最终口径**，
> 代码、测试、文档三处一致；后续批次不得偏离。

### 1. 未确认的 AI 建议：继续排除（已正式成规则）

| 规则 | 落点 |
|---|---|
| 清单只显示正式的 active 安排 | `ArrangementStore.confirmedArrangements` |
| `isAiSuggested == true` 且未确认的内容不进清单 | 同上（`isActive && !isAiSuggested`） |
| 这类建议继续留在日历建议区，等 B7 接管流程 | `ArrangementStore.aiSuggestions` + 日历虚线渲染 |
| 不许在多个页面散落 `.where((a) => !a.isAiSuggested)` | 口径只允许一个出处；`tasks_page.dart` 已改为直读 `confirmedArrangements` |
| B7 确认建议时必须转成三类正式安排之一 | 转换后清单 / 概览 / 日历同步显示，不允许第四类 |

为什么：AI 提的学习计划在用户点「确认加入」之前只是建议。摊进清单等于模型替他
决定了「今天要自习两小时」，是越权。理由与接口约束写在 2.4。

证据：`test/arrangement_list_three_types_test.dart` 第 8 条；
`test/arrangement_type_change_test.dart` 第 4 条（改成考试后立刻进 `confirmedArrangements`）。

### 2. 组头措辞：按组内实际类型动态给

| 组内构成 | 组头 |
|---|---|
| 全是任务 | `已逾期` |
| 全是考试 / 个人安排 | `已过期` |
| 三类混在一起 | `已逾期／已过期` |

具体卡片仍显示自己的准确状态与时间含义——组头是概览，不改卡片的词。
落地：`tasks_page.dart` 的 `_groupLabel`；证据：`test/arrangement_overdue_group_label_test.dart`
（3 条，分别覆盖三种构成，并交叉断言卡片文案）。

### 3. 编辑允许修改类型（六个「必须」）

允许改类型（真实场景：一开始记成任务，后来发现是考试或班会的安排）。改类型时必须：

1. 清除旧的 `legacyCalendarType`；
2. 更新 `arrangementType`；
3. 任务 → 考试 / 个人安排：从任务投影中消失，并出现在日历；
4. 考试 / 个人安排 → 任务：进入清单并按任务规则显示；
5. 保留标题、来源、原文、时间、耗时和完成状态；
6. 不创建第二条记录，不改变 `messageId`。

落地：`ArrangementStore.updateArrangement(..., type: ...)` + `Arrangement.copyWith(clearLegacyCalendarType: true)`。
证据：`test/arrangement_type_change_test.dart` 4 条用例逐项对应上述六条，
其中第 1 条同时验证「先勾完成再改类型，完成态不被洗掉」，第 3 条验证往返改类型
不产生第二条记录。

---

## 八、验收状态：**代码通过，真机视觉待补**（2026-11-21）

### 8.1 结论

用户口径：**B4 代码验收通过，真机视觉验收待补。**

已确认符合要求：三类安排平权、统一详情、编辑、删除、来源同步，以及「未来」分组修复
（`daysUntil` 参数顺序 bug）。

不能判定为完整真机验收通过的原因——三条都要在补测里消掉：

1. 模拟器没有启动；
2. 没有完成 8 张 B4 真机截图；
3. 没有验证三类清单卡片在真实屏幕上的布局与操作。

### 8.2 当时的磁盘阻塞（已解除）

```
INFO  | Checking: hasSufficientDiskSpace
INFO  |   Error: Your device does not have enough disk space to run avd: `tf_test`
FATAL | Your device does not have enough disk space to run avd: `tf_test`.
```

| 项 | 走查当时 | 现在 |
|---|---|---|
| C: 可用空间 | **1.44 GB**（324 GB 用掉 322 GB） | **97 GB**（清回收站 84.7 G + 缓存，WorkBuddy 数据迁 D） |
| `taskflow/build` | 3.8 GB（`flutter clean` 删过，可用空间反而降到 1.44 G） | 可随时重建 |
| `~/.android/avd` | 4.2 GB（B3 走查留下的 userdata，**未删**，可复用） | 未动 |

结论：**阻塞是磁盘空间，不是代码。** 空间已在 13:33 解决，因此 B4 只剩「跑一遍、
截图」这一步，不需要再改任何代码。

### 8.3 补测执行顺序

1. `emulator -avd tf_test -no-snapshot-load &`，等 `adb shell getprop sys.boot_completed` 为 1；
2. `flutter build apk --debug` → `adb install -r build/app/outputs/flutter-apk/app-debug.apk`；
3. 按 8.4 逐项验证，按 8.5 截图（坐标取 `uiautomator dump` 的 bounds，别目测换算）。

### 8.4 补测清单（用户指定的 10 项）

| # | 验证项 | 自动化测试已覆盖 | 真机仍需确认 |
|---|---|---|---|
| 1 | 清单同时显示考试、任务、个人安排 | `arrangement_list_three_types_test` 第 1 条 | 三类同屏的视觉密度、要不要滚动 |
| 2 | 三类标签颜色和文字正确 | 同上第 1 条（文案）+ `arrangementTypeTone`（色调） | 真实屏幕色差、深色主题对比度 |
| 3 | 三类安排都能完成 | 同上第 2 条 | 勾选动画、触控热区 |
| 4 | 三类安排详情都能打开 | 同上第 3 条 + `arrangement_entry_points_test` | 转场动画、返回栈 |
| 5 | 三类编辑与改类型后投影正确 | `arrangement_type_change_test` 4 条 | 编辑面板在 360dp 下的换行 |
| 6 | 删除后撤销不把考试 / 个人退化成任务 | 同上第 6 条 + 数据层第 6 条 | SnackBar 3 秒窗口内的真实操作节奏 |
| 7 | 来源和原文显示正确 | 同上第 4 条 | 长来源折行、原文块高度 |
| 8 | 长标题 / 长来源 / 字体放大 / 深色主题不溢出 | 既有 `screen_adaptation_test`、`inbox_processed_list_test` | 1.35 倍字体 + 深色同开的极端组合 |
| 9 | 未来安排不再全部错误归入「即将到期」 | 无专属用例，靠 `daysUntil(due, now)` 修复 | 一周后的安排确实落在「未来」组 |
| 10 | 消息关联安排、日历详情、清单详情用同一条数据 | `arrangement_entry_points_test` | 三入口来回跳转后状态仍一致 |

### 8.5 截图清单（待补，`docs/screenshots/`）

| 文件 | 内容 |
|---|---|
| `b4_01_list_three_types.png` | 清单页：考试 / 任务 / 个人安排三类同屏，卡片带类型标签 |
| `b4_02_exam_detail.png` | 考试安排详情：类型标签「考试」、字段名「时间」、耗时、地点 |
| `b4_03_message_origin_detail.png` | 消息派生的安排详情：来源信息 + 原消息原文 |
| `b4_04_edit_kind_selector.png` | 编辑面板：类型三选一（任务 / 考试 / 个人安排） |
| `b4_05_edit_saved.png` | 改成考试并保存后：详情页标签变「考试」、字段名变「时间」 |
| `b4_06_delete_undo.png` | 详情页删除后的提示条与「撤销」 |
| `b4_07_calendar_event_exam.png` | 日历事件详情（考试）：查看关联安排 / 标记完成，没有「启动专注」 |
| `b4_08_message_open_arrangement.png` | 消息「查看关联安排」→ 考试安排详情页（不再是「请在日历中查看」） |

> 8.4 的「自动化测试已覆盖」一列只证明逻辑，不证明视觉。`b4_*.png` 生成之前，
> B4 的验收状态就停在「代码通过 / 视觉待补」。

---

## 九、B5 开工前的硬前置：概览必须换数据源

**现状**：概览页仍读 `DemoTaskStore.items`——那是「类型 = 任务」的投影，所以
「今日待办」里**看不到考试与个人安排**。这是 B4 留给 B5 的部分，不是漏做。

**B5 必须做**：概览改为直接读统一 `ArrangementStore`，用 `confirmedArrangements`
（与清单同一口径，同样排除未确认的 AI 建议），让概览完整显示考试、任务、个人安排。

**验收判据**：

- 概览的「今日待办」条数与清单「今天」组对得上；
- 考试 / 个人安排出现在概览，类型标签正确；
- 概览页不再读 `DemoTaskStore`；`DemoTaskStore` 只作为历史投影留给 B8 清理。

---

## 十、项目外缓存的清理纪律（2026-11-21 拍板）

**不要擅自删除项目目录之外的任何缓存目录。** 这些目录虽然可再生，但删除涉及重建成本
和可能正在被占用的文件：

- `C:\Users\Mensa\.gradle\caches`
- Pub 缓存（`%LOCALAPPDATA%\Pub\Cache`）
- AVD userdata（`~/.android/avd`）
- 其他项目外部目录

真要清理，流程缺一不可：

1. 先列清单：**具体目录 / 当前占用 / 预计释放空间 / 重建成本**（重下要多久、要不要重新登录）；
2. 说明影响面（例如删 AVD userdata = 模拟器回到首次启动状态）；
3. **等用户明确授权**再动手，一次一批，每批做完复核。

当前没有清理必要：C 盘 97 GB 可用，B4 补测与 B5 开发都不受空间限制。

