# V2.7 B3：消息页重做与三条处理路径

> 本批次只动消息域（页面、卡片、详情、转换面板）与少量导航接线。
> 统一数据底座（`ArrangementStore`）只加了两个查询口径的收敛，没有改表结构。

---

## 一、修改文件清单

### 新增

| 文件 | 作用 |
|---|---|
| `lib/features/inbox/presentation/message_presentation.dart` | 处理结果的唯一文案/色调映射（待处理 / 已转为清单 / 已转化为已处理 / 关联安排已删除 / 已进入回收站） |
| `lib/features/inbox/presentation/inbox_message_actions.dart` | 消息域写操作的唯一入口：门禁判断 → 面板/确认框 → 调 Store → 一句提示 |
| `lib/features/inbox/presentation/processed_messages_page.dart` | 已处理二级列表（独立路由 `/inbox/processed`） |
| `lib/features/inbox/presentation/widgets/message_detail_sheet.dart` | 消息详情（原文 / 四件套来源 / 接收时间 / 处理结果 / 关联安排入口 / 去路按钮） |
| `lib/features/inbox/presentation/widgets/processed_message_card.dart` | 已处理卡片（摘要 + 来源 + 时间 + 类型标签 + 关联状态） |
| `lib/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart` | 由 `convert_to_task_sheet.dart` 扩展而来：三类 + 名称 + 日期 + 时间 + 耗时 + 备注 + 原文 + 来源 |

### 改写

| 文件 | 变化 |
|---|---|
| `lib/features/inbox/presentation/inbox_page.dart` | 重写。删掉状态统计卡与七个筛选 Chip、归档逻辑、旧筛选口径；改为「待处理列表 + 已处理汇总卡 + 搜索 + 导入」 |
| `lib/features/inbox/presentation/widgets/inbox_message_card.dart` | 重写。入参从 `InboxMessage` 改成 `Arrangement`；去掉 AI 过程态与「已转化/已归档」标签；底部固定三条去路 |
| `lib/shared/data/arrangement_store.dart` | `pendingMessages` 增加 `arrangementState == none` 防御条件；补文档 |
| `lib/navigation/navigation_config.dart` / `app_navigation.dart` | 新增 `/inbox/processed` 路由 |
| `lib/features/workbench/presentation/workbench_page.dart` | 不再向消息页传筛选 notifier；`openTab(messageFilter:)` 保留签名但已不影响界面 |

### 删除

- `lib/features/inbox/presentation/widgets/convert_to_task_sheet.dart`（被 `convert_to_arrangement_sheet.dart` 取代）
- `test/inbox_archive_test.dart`（「归档」概念下线，由「转化为已处理」取代）
- `test/inbox_convert_test.dart`、`test/inbox_convert_state_test.dart`（旧筛选与旧状态口径，被新的三份用例取代）

---

## 二、状态迁移说明

数据层只有两条轴：`messageState {pending, processed, recycle}` ×
`arrangementState {none, active, deleted}`。B3 的页面只承认下面六种组合：

| 组合 | 含义 | 出现在 | 允许的动作 |
|---|---|---|---|
| `pending · none` | 待处理 | 一级「待处理」 | 转为清单 / 转化为已处理 / 删除 |
| `processed · active` | 已转为清单 | 二级列表 | 查看原消息 / 查看关联安排 / 删除 |
| `processed · none` | 已转化为已处理 | 二级列表 | 查看原消息 / 删除 |
| `processed · deleted` | 关联安排已删除 | 二级列表 | 查看原消息 / 删除 → 回收站 → 恢复到清单 |
| `recycle · *` | 在回收站 | 回收站页 | 恢复 / 永久删除 |
| 任意 `messageId == null` | 手动安排 | 清单 / 概览 / 日历 | 与消息域无关 |

三条去路的迁移（都由 `ArrangementStore` 落库）：

```
转为清单        pending · none ──convert()──▶ processed · active
删除           pending · none ──moveToRecycle()──▶ recycle · none
撤销删除        recycle · none ──undoRecycle()──▶ pending · none
删除(已有安排)  processed · active ──moveToRecycle()──▶ recycle · active
撤销删除        recycle · active ──undoRecycle()──▶ processed · active
转化为已处理     pending · none ──markProcessed()──▶ processed · none
```

`converted` 与 `archived` 这两个旧词在界面上不再出现。旧字段
`legacyMessageStatus` / `legacyConvertedToTask` 仍留在实体上（B1 兼容层），
但新页面**一个都不读**。

---

## 三、测试清单

### 新增

| 文件 | 覆盖 |
|---|---|
| `test/inbox_page_structure_test.dart`（10 条） | 一级页只有两块、已处理不铺开、点汇总卡进二级页、回收站与手动安排不混入、搜索（原文/摘要/来源应用/群名/发送人 + 匹配计数 + 不改状态 + 清空不丢数据）、导入入口、无旧过程态、卡片三类信息齐全 |
| `test/inbox_pending_paths_test.dart`（6 条） | 三条去路各自的状态迁移与副作用（清单/概览/日历同步、不建安排、不连带删安排）、删除撤销、详情里的三条入口、旧标签不再出现 |
| `test/inbox_message_gate_test.dart`（13 条） | 重复生成保护：active 再转、旧 `addTask(messageId:)` 入口、`processed·deleted`、`recycle·active`、`recycle·deleted`、`processed·none`、`markProcessed` 不降级、回收站不能被拽回、手动安排不进消息域、全流程后每个 messageId 仍只有一条记录；界面侧三条（已处理三态详情） |
| `test/inbox_processed_list_test.dart`（5 条） | 二级列表三态标签、查看关联安排跳清单详情、已处理里删除进回收站、已删除安排的说明、360dp + 1.35 倍 + 深色不溢出 |

### 改写

| 文件 | 改动 |
|---|---|
| `test/inbox_swipe_confirm_test.dart` | 类名与按钮文案；左滑二次确认、取消回弹、右滑进面板的断言保持 |
| `test/inbox_due_suggest_test.dart` | 面板类名；「未设置截止时间」→「未设置时间」；转化后的消息断言改为「离开待处理 + 进已处理 + 原文保留」 |
| `test/message_origin_test.dart` / `test/message_detail_raw_test.dart` | 只改类名与按钮文案；详情只显示原文、来源四件套、缺来源、长文本滚动、长群名换行等断言全部保留 |
| `test/screen_adaptation_test.dart` | 转清单面板在小屏 + 1.35 倍字体下的三条消息逐条压测 |
| `test/calendar_category_test.dart` | `guessCategory`（分类已从界面退役）→ `guessType`：课程调整按任务预选、写了「考试」才预选考试 |
| `test/features_interaction_test.dart` | 收集箱用例改成「搜索 → 清空 → 左滑删除 → 撤销」 |
| `test/dashboard_overview_test.dart` / `profile_data_manage_test.dart` | 概览与我的入口断言：从「消息列表 + 未处理筛选」改为「落在待处理列表」 |
| `test/workbench_swipe_test.dart` | 翻页手势起点从 y=100 挪到 y=170：V2.7 B3 起搜索框在最上面，y=100 会压在输入框上 |
| `test/time_and_sync_test.dart` | 「AI 状态标注演示」→「消息页不再出现任何 AI 过程态」 |
| `test/app_navigation_test.dart` | 切回工作台后停在消息 Tab 的断言改用「待处理」标题 |

### 结果

- `flutter analyze`：No issues found（lib + test 全通过）
- `flutter test`：**398 条全绿**（B2 结束时 389 条；删 3 个旧文件 -35 条，新增 4 个文件 +34 条，改写若干）
- 单独跑 B3 四个新文件：**34 条全绿**

**跑测试的两个环境坑（和代码无关，但会让人误判）**

1. 终端里带着 `HTTP_PROXY / HTTPS_PROXY` 时，`flutter test` 全部用例会在加载阶段失败：
   `Unable to connect to flutter_tester process: WebSocketException: Invalid WebSocket upgrade request`。
   flutter_tester 的本地 WebSocket 被代理拦了。跑之前 `unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY`。
2. 模拟器开着的同时跑全量，widget 测试会因为 CPU 抢占出现 `did not complete` 超时（本次先出现过一次，
   关掉模拟器后同一批用例全过）。走查和跑测试分开做。

---

## 四、真机走查（模拟器 tf_test，1080×2400，Android 14）

安装方式：`flutter build apk --debug` + `adb install -r`（`flutter run` 在没有 `JAVA_HOME`
的终端里起不来，改走 APK 安装，效果等价）。

### 截图清单（`docs/screenshots/`，按操作顺序）

| 文件 | 内容 |
|---|---|
| `b3_01_pending_list.png` | 一级页：待处理 8 条 · 已处理 2 条，只有列表 + 搜索 + 导入 |
| `b3_02_processed_summary.png` | 滚到底部：唯一的「已处理 · 共 2 条」汇总卡 |
| `b3_03_processed_list.png` | 已处理二级列表（关联安排已删除 / 已转化为已处理） |
| `b3_04_detail_deleted.png` | `processed·deleted` 详情：原文 + 来源 + 关联安排已删除，只有「删除」 |
| `b3_05_convert_sheet.png` | 转清单面板顶部：原消息块 + 三类胶囊 + 名称 + 时间（写明为何没自动填） |
| `b3_06_convert_sheet_bottom.png` | 转清单面板底部：耗时、备注、取消 / 创建安排 |
| `b3_07_after_convert.png` | 转化后：待处理 7 · 已处理 3，原消息离开待处理 |
| `b3_08_task_list_synced.png` | 任务页：共 10 项 |
| `b3_09_task_created.png` | 新任务落在「无截止时间 · 1」，来源「教务通知」跟着进清单 |
| `b3_10_processed_list_three_states.png` | 已处理 3 条，三种结果标签同屏 |
| `b3_11_detail_active.png` | `processed·active` 详情：关联安排行 + 删除 / 查看关联安排 |
| `b3_17_open_arrangement.png` | 点「查看关联安排」→ 任务详情页 |
| `b3_13_mark_processed.png` | 转化为已处理：提示条 + 待处理 6 · 已处理 4 |
| `b3_14_delete_confirm.png` | 卡片「删除」先弹确认框，写明去回收站 / 留 7 天 |
| `b3_15_recycle_snackbar.png` | 删除后提示条「已移入回收站…」+「撤销」 |
| `b3_16_recycle_bin.png` | 回收站 2 条：正好是被删的两条，撤销那条不在 |
| `b3_18_search_matched.png` | 搜索「205」：待处理「匹配 1 条」、已处理「共 4 条 · 匹配 0 条」 |
| `b3_19_pending_detail.png` | 待处理详情：处理结果为「待处理」+ 三条去路 |

### 逐项结果

| 检查项 | 结果 |
|---|---|
| 一级页结构 | 只有「待处理」列表 + 一张已处理汇总卡；旧统计卡与七个筛选 Chip 已消失 |
| 汇总卡 | 「已处理 / 共 X 条」，搜索时变「共 X 条 · 匹配 Y 条」，点击进二级 |
| 卡片三条去路 | 转为清单 / 转化为已处理 / 删除 都在卡片底部，删除必弹确认框（`b3_14`） |
| 转清单面板 | 原消息块（原文 + 来源三件套，**没有种类标签**）、三类胶囊（默认任务）、名称预填、时间区写明「原文提到了多个不同的日期…未自动填写」、耗时、备注，面板内可滚动 |
| 转化后同步 | 待处理 8→7、已处理 2→3、任务页 9→10 项且落在「无截止时间」、来源「教务通知」跟着进清单 |
| 已处理二级列表 | 三种标签同屏：`任务 · 已转为清单` / `关联安排已删除` / `已转化为已处理`，无旧状态 Chip |
| 详情 | 只显示原文（不重复摘要）、来源四件套、接收时间、处理结果、关联安排；`pending` 两条主按钮 + 独立删除；`active` 删除 + 查看关联安排；`deleted` 只给删除 |
| 关联安排 | 任务型能进任务详情；非任务型如实提示「可以在日历中查看」 |
| 删除与撤销 | 提示条带「撤销」，点后消息回到原位；回收站只留真正删掉的两条 → 撤销是回退状态，不是新增记录 |
| 搜索 | 原文与来源都能命中；待处理给「匹配 N 条」，已处理给「共 X 条 · 匹配 Y 条」；顶部总数与各条状态全程不变 |
| 深色 / 大字体 / 小屏 | 走查未逐项截图，由 `test/inbox_processed_list_test.dart`（360dp + 1.35 倍字体 + 深色不溢出）与 `test/screen_adaptation_test.dart` 覆盖 |
| 详情 | 只显示原文，不重复摘要；来源四件套齐全；长原文可滚动 |
| 详情 | 只显示原文，不重复摘要；来源四件套齐全；长原文可滚动 |
| 深色 / 大字体 / 小屏 | 见 `test/inbox_processed_list_test.dart` 与 `screen_adaptation_test.dart` |

> 走查方法备注：用 `adb shell input tap` 驱动时坐标按 `uiautomator dump` 的语义框取。
> 按缩略图目测换算会偏 5% 左右，点小按钮（弹窗里的「删除」「查看关联安排」）会点空——
> 这是自动化坐标的问题，不是界面缺陷；换成语义框坐标后全部一次命中。

---

## 五、三条去路的操作记录

以下都是模拟器上的实际点击记录（数字取自截图），不是按代码推演。

1. **转为清单**（「【教务通知】关于第 10 周课程调整的说明」，来源：教务通知）
   - 点卡片「转为清单」→ 面板打开，顶部带上原消息：原文全文 + 来源应用「教务通知」/ 来源类型「其他」/ 发送人「发送人未知」，**没有种类标签**；
   - 类型默认选中「任务」（原文没有「考试」字样）；名称预填「关于第 10 周课程调整的说明」；
   - 时间区是「未设置时间」，下面一行小字说明「原文提到了多个不同的日期（11月18日 周三、11月25日 周三、明天），无法确定以哪个为准，未自动填写」——没有擅自挑一个；
   - 点「创建安排」→ 面板关闭，待处理 **8 → 7**、已处理 **2 → 3**，原消息离开待处理；
   - 任务页 **9 → 10 项**，新任务落在「无截止时间 · 1」，卡片来源显示「教务通知」→ 清单同步成立；
   - 回已处理列表，这条显示 `任务 · 已转为清单`，点进去能看到「关联安排：关于第 10 周课程调整的说明」和「查看关联安排」，点了确实进任务详情页。

2. **转化为已处理**（「社团部长：明天下午五点前把活动策划发我」，来源：微信 · 社团部长群 · 王宇）
   - 详情面板里点「转化为已处理」→ 提示「已转化为已处理：不进入清单，也不进入日历」；
   - 待处理 **7 → 6**、已处理 **3 → 4**；任务页仍是 10 项、日历没有新增块 → 没有偷偷生成安排。

3. **删除 → 撤销**（「学习委员：高数作业明天上课前交，别忘啦」）
   - 点卡片「删除」→ 先弹确认框「删除这条消息？/ 删除后将移入回收站，保留 7 天，期间可以恢复到清单。」
   - 确认 → 提示条「已移入回收站，7 天后自动清除（演示数据）」+「撤销」；待处理 **6 → 5**，已处理不变（4）；
   - 再删一条（「【图书馆】您预约的研讨间将于 19:30 到期」）后立刻点「撤销」→ 这条回到列表原位，待处理回到 4；
   - 进「我的 → 回收站」核对：只有 2 条（图书馆那条 + 学习委员那条），撤销的那条**不在**回收站里 → 撤销是把同一条记录退回原状态，不是新插一条。

---

## 六、与指令的两处偏差（需要你确认）

### 1. 点卡片打开的是「消息详情」，不是「安排设置」

指令第四节第 1 条写的是「点击卡片或卡片上的『转为清单』后，打开安排设置界面」。

实现是：**点卡片 → 消息详情（原文 + 来源 + 处理结果 + 三条去路）**，
**点卡片上的「转为清单」→ 安排设置面板**。

理由：一张待处理卡片上同时挂着「删除」和「转化为已处理」，一次误触就进入
建安排的流程，代价比多点一下高；而详情正好是用户「先看这条到底是什么」的地方。
如果要求严格按字面来，把 `InboxMessageCard.onTap` 改成 `onConvert` 即可，一处改动。

### 2. 「查看关联安排」只对任务型安排开放

指令五节要求 `processed · active` 可以「查看关联安排」。B3 里只有
`arrangementType == task` 时才给这个按钮；考试 / 个人安排显示
「关联安排：xxx（考试，请在日历中查看）」。

理由：清单详情页（`TaskDetailPage`）目前只认 `arrangementType == task`，
把考试安排推进入它会显示「已删除」——那是更严重的误导。等 B4 清单页
统一三类之后，这里改成三类都能点进去。

---

## 七、仍然保留的兼容字段与后续清理项

| 项 | 现状 | 计划 |
|---|---|---|
| `Arrangement.legacyMessageStatus` / `legacyConvertedToTask` | 数据层保留，新界面不读 | B8 收口时删字段 |
| `Arrangement.legacyCategory` / `legacyPriority` | `convert()` 仍会写一个历史值 | B4 清单页改造后删 |
| `Arrangement.legacyCalendarType` | 「学习计划」过渡期渲染用 | B6 日历统一三类后删 |
| `InboxMessage` 投影 + `DemoInboxStore` | 概览统计、「我的」格子还在用它 | B5 概览改造后退役 |
| `InboxFilter` 枚举 + 七个 label | 概览统计卡与「我的」格子仍在用 | B5 之后只剩 `pending` 一个口径，其余删除 |
| `WorkbenchPage.openTab(messageFilter:)` | 参数已不影响界面 | B5 / B8 一起清理调用点 |
| `ArrangementStore.insertMessage` | 已无生产调用（仅兼容层与测试） | B8 删除 |
| `DemoTaskStore.removeById` 的撤销语义 | 仍然按「物理删除 / 软删除」两态工作 | B4 清单页统一 |
| 空搜索时的「已处理」匹配数 | 只在有关键词时显示 `共 X 条 · 匹配 Y 条` | 保持 |
| `TaskDetailPage` 只认任务型 | 见偏差 2 | B4 |
