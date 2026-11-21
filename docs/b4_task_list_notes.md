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
| `lib/shared/data/arrangement_store.dart` | 新增 B4 三段写入口：`createArrangement`（手动三类，`messageId = null`）、`updateArrangement`（允许改类型，并清 `legacyCalendarType`）、`removeArrangementSnapshot` + `restoreRemoved`（快照式删除/撤销）。新增 `_nextManualId()`：微秒时间戳撞车时加 `-2/-3` 后缀，避免 `add` 撞主键静默覆盖 |
| `lib/shared/models/arrangement.dart` | `copyWith` 增加 `clearLegacyCalendarType`，改类型时能真正把历史「学习计划」类型清掉 |
| `lib/features/tasks/presentation/tasks_page.dart` | 重写。数据源从 `DemoTaskStore.items` 改成 `ArrangementStore.arrangements`（并排除未确认的 AI 建议）；卡片换 `ArrangementCard`；点卡片进 `arrangementDetail`；左滑删文案改「删除这条安排？」；勾选提示改「已标记完成」；添加入口改「添加安排 · 考试 / 任务 / 个人」；顺手修 `daysUntil` 参数顺序 bug（见第四节） |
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
> 用「逾期」会让用户以为自己还欠着什么。组头也跟着变——「已逾期」这一组
> 里如果全是考试与个人安排，组头改说「已过期」。

### 2.2 分组与排序

分组口径与 V2.6 一致，只是现在三类一起分：
`已逾期 / 今天 / 即将到期（3 天内）/ 未来 / 无截止时间`，已完成单独成组。

**不按类型分区**：一张单子上三类混排，靠卡片上的类型标签区分。
把「今天要做什么」切成三个抽屉，用户还得自己把三张单子拼起来看。

### 2.3 数据流

```
ArrangementStore（唯一可写数据源）
   ├─ 清单页        arrangements（排除 isAiSuggested）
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

---

## 三、测试清单

### 新增

| 文件 | 条数 | 覆盖 |
|---|---|---|
| `test/arrangement_three_types_test.dart` | 8 | 数据层：三类都能建且不混进消息域、同微秒连建两条不覆盖、编辑可改类型且清 `legacyCalendarType`、清空时间/耗时是真清空、三类都能勾完成、删除+撤销三类原样回来、消息派生安排删除后原消息显示「关联安排已删除」且撤销复活、清单查询只给 active 三类 |
| `test/arrangement_list_three_types_test.dart` | 8 | 界面层：三类同屏 + 类型标签 + 时间文案按类型分开、三类都能在清单上勾完成、点考试进安排详情（「时间」而非「截止时间」）、消息派生考试详情有来源与原消息、编辑面板能改类型（任务→考试）、详情页删除 + 撤销后类型不丢、左滑删文案说「安排」、未确认 AI 建议不进清单且不计入总数 |
| `test/arrangement_entry_points_test.dart` | 4 | 第二入口：消息「查看关联安排」考试/个人安排都进安排详情、已删除安排的消息不给入口、日历事件详情三类都能标记完成（只有任务给「启动专注」）、日历 →「查看关联安排」考试进安排详情页 |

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
- `flutter test`：**418 条全绿**（B3 结束时 398 条；新增 3 个文件 +20 条）
- 单独跑 B4 三个新文件：**20 条全绿**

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
2. **清单不显示未确认的 AI 建议**。日历上那些虚线块（`isAiSuggested`）是模型提的建议，
   还没被用户确认。塞进清单等于替用户把建议当成待办；而 AI 与清单怎么协作是 B7 的题目。
3. **日历仍按四类渲染**（含历史「学习计划」）。B6 统一。
4. **没有新增排序 / 按类型筛选**。三类混排 + 类型标签是刻意的：排序与筛选是 B5 概览
   与 B6 日历统一之后才好定口径。
5. **改动仍然只在内存里**，退出应用恢复种子数据（演示模式不变）。

---

## 七、需要你确认的三处判断

### 1. 清单排除未确认的 AI 建议（可能是最需要拍板的一条）

指令要求「清单页直接读取中央 `ArrangementStore` 的 active 安排」。实现读的是
`arrangements`（active 三类），但**额外排除了 `isAiSuggested == true`** 的记录。

理由：那三条是「AI 建议 · 待确认」的学习计划，用户没点过「确认加入」。直接摊进清单，
等于模型替用户决定了「今天要自习两小时」。如果你的口径是「active 就该全显示」，
把 `tasks_page.dart` 里 `_items` 的 `.where((a) => !a.isAiSuggested)` 去掉即可，一行。

### 2. 组头在「逾期组全是考试/个人」时说「已过期」

指令没有规定组头措辞。实现按卡片上的状态标签对齐：整组都不是任务时说「已过期」。
若要求组头固定写「已逾期」，改 `_groupLabel` 一处。

### 3. 编辑面板允许「改类型」

指令写了「三类都要能编辑」，没有说能不能改类型。实现允许（任务 → 考试是真实场景：
一开始当成作业记下，后来发现是要去考场的考试）。

代价是编辑面板多了一行「类型」三选一，且改类型时必须清掉 `legacyCalendarType`，
否则日历会按旧类型（紫色虚线）画一条已经是考试的记录——这条已经写进测试。

---

## 八、真机走查：**未完成（磁盘空间不足，非代码问题）**

安装方式与 B3 一致（`flutter build apk --debug` + `adb install -r`），但这一轮**没能跑起来**。

### 卡在哪里

```
INFO  | Checking: hasSufficientDiskSpace
INFO  |   Error: Your device does not have enough disk space to run avd: `tf_test`
FATAL | Your device does not have enough disk space to run avd: `tf_test`.
```

真实的磁盘状态（走查前实测）：

| 项 | 值 |
|---|---|
| C: 可用空间 | **1.44 GB**（324 GB 已用 322 GB） |
| `taskflow/build` | 3.8 GB（已用 `flutter clean` 删掉，但可用空间只从 1.9 GB 变成 1.44 GB，说明机器上有别的写入在同时吃空间） |
| `~/.android/avd` | 4.2 GB（B3 走查留下的 userdata，未删） |

模拟器在 `hasSufficientDiskSpace` 这一步就被拦下，进程直接 FATAL 退出，`adb devices`
始终为空，因此**一张截图都没产出**，`docs/screenshots/` 下没有 `b4_*.png`。
这一节因此不写「逐项结果」，不拿代码推演冒充走查。

### 补做方式（腾出 3 GB 后一条命令跑完）

1. 腾空间：清 `~/.gradle/caches` 与 Pub 缓存（可再生），或删掉 AVD 里不需要的快照；
2. `emulator -avd tf_test -no-snapshot-load &`，等 `adb shell getprop sys.boot_completed` 为 1；
3. `flutter build apk --debug` → `adb install -r build/app/outputs/flutter-apk/app-debug.apk`；
4. 按下面清单顺序截图（坐标用 `uiautomator dump` 的语义框取，别目测）。

### 截图清单（待补，`docs/screenshots/`）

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

### 走查项与测试的对应关系（截图补齐前，先这样交叉核对）

| 检查项 | 目前由谁保证 |
|---|---|
| 清单同屏三类 + 类型标签 | `arrangement_list_three_types_test.dart` 第 1 条 |
| 三类勾完成 | 同上第 2 条 |
| 考试详情字段名「时间」 | 同上第 3 条 |
| 来源与原消息块 | 同上第 4 条 |
| 编辑改类型（任务→考试） | 同上第 5 条 |
| 删除 + 撤销类型不丢 | 同上第 6 条 + 数据层第 6 条 |
| 消息「查看关联安排」三类 | `arrangement_entry_points_test.dart` 第 1 条 |
| 日历事件详情三类标记完成 | 同上第 3 条 |
| 深色 / 1.35 倍字体 / 360dp | 既有 `screen_adaptation_test.dart` 与 `inbox_processed_list_test.dart`（B4 未新增专属用例） |

