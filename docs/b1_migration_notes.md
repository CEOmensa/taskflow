# B1 数据底座迁移说明（V2.7）

> 执行依据：用户《B1 数据底座执行指令》十条。
> 完成时间：2026-11-19
> 结果：**351 条测试全绿**（335 旧 + 16 新增），`flutter analyze lib test` 无问题。
> 下一步：**停在 B1，等你验收后再进 B2**。

---

## 一、改了哪些文件

| 文件 | 性质 | 说明 |
|---|---|---|
| `lib/shared/models/arrangement.dart` | 新增 | `Arrangement` 实体 + 三个枚举 + `toTask()` / `toEvent()` / `toInboxMessage()` 投影 + 支持清空的 `copyWith` |
| `lib/shared/data/arrangement_store.dart` | 新增 | 唯一可写数据源 + 三份旧种子的迁移 + 幂等 `convert` + 回收站三方法 + 7 天清理 |
| `lib/features/tasks/data/demo_task_store.dart` | 重写 | 195 行 → 131 行，删掉 `List<TaskItem>`，全部转发 |
| `lib/features/calendar/data/demo_calendar_store.dart` | 重写 | 264 行 → 130 行，删掉 `List<CalendarEvent> _own` 与对任务 store 的监听 |
| `lib/features/inbox/data/demo_inbox_store.dart` | 重写 | 93 行 → 95 行，删掉 `List<InboxMessage> _items` |
| `lib/features/inbox/presentation/inbox_page.dart` | 微调 | 转化时传 `messageId`，并用返回的落库对象（3 行） |
| `test/arrangement_store_test.dart` | 新增 | 16 条数据底座用例 |

**没有改任何界面**（除了上面那 3 行）。这是 B1 的自我约束：先证明底座等价，再谈界面。

---

## 二、实体字段与旧模型的对应

用户指定的 14 个字段全部落地，另有 8 个**为"零丢失迁移"必须补的字段**。

### 2.1 用户指定字段

| 字段 | 类型 | 迁移自 |
|---|---|---|
| `id` | String | 消息 id / 任务 id / 日历事件 id（三套 id 本身不冲突） |
| `messageId` | String? | 消息 id；手动安排为 `null` |
| `originalText` | String | `InboxMessage.detail` |
| `sourceApp` / `sourceGroup` / `senderName` | 通过 `origin` 提供 | `MessageOrigin`（不拆成三个字符串，避免丢 `type` 与"未知"语义） |
| `receivedAt` | DateTime? | `InboxMessage.receivedAt` |
| `messageState` | MessageState | 由 `isPending` / `isConverted` / `isArchived` 推导（三态） |
| `arrangementType` | ArrangementType? | `EventType` 映射（study → personal）；任务 → task |
| `arrangementTitle` | String? | `TaskItem.title` / `CalendarEvent.title` |
| `dueAt` | DateTime? | `TaskItem.dueAt`；日历事件的「日期 + startLabel」 |
| `durationMinutes` | int? | `TaskItem.durationMinutes`；日历事件「end − start」 |
| `isCompleted` | bool | `TaskItem.isCompleted` |
| `arrangementState` | ArrangementState | `convertedToTask` / 任务与事件的存在性 |
| `deletedAt` | DateTime? | 新增能力（旧模型没有回收站） |

### 2.2 为"零丢失"补的字段（兼容字段，后续批次删）

| 字段 | 为什么必须有 | 计划删除批次 |
|---|---|---|
| `startAt` | 任务区分「计划开始」与「截止」（V2.6 决策 53）；缺了它拖动会把截止时间改错 | 长期保留（不是临时字段） |
| `dueHasTime` | 「只到日」的任务要显示「全天」，缺了会伪造 00:00 | 长期保留 |
| `note` / `location` | 详情面板要显示，日历事件的 `location` 无替代 | 长期保留 |
| `isAiSuggested` | 学习计划块的虚线边框 | B6 |
| `messageSummary` | 消息卡片靠它做短标题；直接拿原文首行会在窄屏截得很难看 | B3 重做卡片时定 |
| `legacyMessageStatus` | 旧六态（AI 提取中 / 识别失败 / 待确认 / 疑似重复 / 已生成任务 / 已归档）装不进三态，但 B1 不许改界面 | B3 |
| `legacyConvertedToTask` | 种子 `msg-003`「标了已转化但任务不存在」的唯一痕迹 | B3 |
| `legacyPriority` / `legacyCategory` | 旧任务的字段原值，投影要逐字带回 | B4 |
| `legacyCalendarType` | 仅用于保住三条「学习计划」的紫色渲染 | B6 |

> 这张表就是 B1 的「兼容限制」清单。**没有一个兼容字段参与新界面**，
> 它们只出现在投影里，且都在 `docs/v2.7_change_plan.md` 的删除计划内有归属。

---

## 三、状态迁移表（中央 Store 的实际行为）

### 3.1 三个状态轴

```
messageState ∈ { pending, processed, recycle }
arrangementState ∈ { none, active, deleted }
且：messageId == null 的记录（手动安排）永远是 processed + active
```

### 3.2 六种合法组合

| messageState | arrangementState | 含义 | 出现在哪 |
|---|---|---|---|
| pending | none | 待处理，尚未生成安排 | 消息 · 待处理 |
| processed | none | 只标了「转化为已处理」 | 消息 · 已处理 |
| processed | active | 已转清单，安排有效 | 消息 · 已处理 + 清单 + 概览 + 日历 |
| processed | deleted | 安排被删了，消息留着 | 消息 · 已处理（显示「关联安排已删除」） |
| recycle | none / active / deleted | 在回收站 | 只出现在回收站 |

### 3.3 动作 → 状态

| 动作 | API | messageState | arrangementState | 备注 |
|---|---|---|---|---|
| 转为清单 | `convert(messageId, …)` | pending → processed | none → active | **只接受 `pending · none`**，见 3.4 |
| 页面转化（兼容路径） | `addTask(task, messageId:)` | pending → processed（**同一次写入完成**） | none → active | 与 `convert` 同一套门禁；滞后 260ms 的只有展示标记 |
| 转化为已处理 | `markProcessed(messageId)` | pending → processed | 不动（必为 none） | 只接受 `pending · none`；`processed · none` 幂等 |
| 删除消息 | `moveToRecycle(messageId, now:)` | → recycle | **不动** | 安排仍 active |
| 恢复到清单 | `restoreFromRecycle(…)` | → processed | → active | 复用原 id |
| 永久删除 | `purgeMessage(messageId)` | 记录消失 | — | **若挂着 active 安排 → 只剥离消息字段**，安排转成手动安排 |
| 清单里删安排 | `removeArrangement(id)` | 有消息 → 保持 processed | → deleted | 无消息 → 整条移除 |
| 勾选完成 | `toggle(id)` | 不动 | 不动 | 只改 `isCompleted` |
| 拖时间 | `move(id, minutes)` | 不动 | 不动 | **已完成的也允许，且不改完成态** |
| 7 天清理 | `purgeExpired(now:, retentionDays: 7)` | 记录消失 | — | 启动时 + 进回收站时各一次（B2 接线） |

### 3.4 三个写入口的状态门禁（B1 验收补丁）

第一版只写了 `if (a.isActive) return a;`，把「安排已删除」当成了「从未生成过」——
删掉安排后再点一次转化就能复活，直接击穿「同一消息不重复生成」。
现有实现是下表，**顺序即优先级**，改代码时不要合并条件：

| 当前状态 | `convert` | `addTask(messageId:)` | `markProcessed` |
|---|---|---|---|
| 找不到该 messageId | `null` | `null` | `false` |
| `recycle · *` | `null`（只能先恢复） | `null` | `false` |
| `* · active` | 返回原记录，**字段一个不改** | 返回原安排，**字段一个不改** | `false` |
| `* · deleted` | `null`（先回回收站再恢复） | `null` | `false` |
| `processed · none` | `null` | `null` | `true`（幂等，不改字段） |
| `pending · none` | 建安排 → `processed · active` | 建安排 → `processed · active` | → `processed · none` |

第四条同类绕过路径也一起堵了：`applyMessage`（旧 `setAt`）不再无条件把记录
退回 `pending · none`。现在只要记录在回收站、或还挂着 `active` 安排，就返回
`false` 且不落任何修改——否则页面塞一个「待处理」的旧快照就能把删掉的安排复活。

---

## 四、种子迁移规则（三份旧数据 → 一份）

顺序：**消息 → 任务 → 日历独立事件**。顺序不是随手定的：
消息在前保证 `DemoInboxStore.items` 的投影顺序与旧种子完全一致；
任务按原种子顺序；日历反正会重排。

| 来源 | 迁移后 | 关键处理 |
|---|---|---|
| 10 条消息 | `messageId` 非空 | `msg-003`（标了已转化但无任务）→ `processed + deleted`；`msg-005`（已归档）→ `processed + none` |
| 9 条任务 | `messageId = null` | 保留 `isCompleted`（含 task-005 / task-009 两条已完成的）、`origin`、`note`、`priority`/`category` 原值 |
| 10 条日历事件 | `messageId = null` | 保留 `location`、`note`、`isAiSuggested`；3 条「学习计划」用 `legacyCalendarType` 保住原渲染 |

**明确不做的事**：不按 `origin` 反查消息去建立关联。
`task-001` 与 `msg-002` 来源字段一样，但那只是种子把同一件事演示到两边，
用户从未真的点过「转化」——硬连起来等于伪造操作记录。

---

## 五、十一条验收的对应测试

| # | 要求 | 用例（`test/arrangement_store_test.dart`） |
|---|---|---|
| 1 | 清单新增后中央 / 概览 / 日历看到同一条 | 「清单新增一条安排：中央 Store、概览、日历立即是同一个 id」 |
| 2 | 日历移动后清单与详情读到新时间 | 「日历挪了时间：清单与详情读到的就是新时间」 |
| 3 | 概览完成后清单与日历同步 | 「概览勾选完成：日历与清单同时变成已完成」 |
| 4 | 消息与安排同一个 messageId | 「转为清单后：消息与安排共用同一个 messageId」 |
| 5 | 重复转换不建第二条 | 「同一条消息重复转换：不建第二条，返回原安排」 |
| 6 | 转化为已处理不建安排 | 「「转化为已处理」不创建任何安排」 |
| 7 | 手动安排不进消息列表 | 「手动创建的安排不会出现在任何消息查询里」（并断言消息总数仍为 10） |
| 8 | 回收站不进已处理列表 | 「回收站里的记录不会出现在已处理列表」 |
| 9 | 删安排后消息仍已处理 | 「删掉安排之后：原消息仍在已处理，并标记关联安排已删除」 |
| 10 | 适配器没有第二份列表 | 「适配器不带自己的列表：中央一变两端立刻变，重置后回到同一批种子」 |
| 11 | 写操作都能追溯到中央 | 「所有写入口都落在中央 Store：六个操作之后两端读数始终一致」 |

### 额外加的三条（守门）

- **已完成可挪、不改完成态**：「已完成的安排照样能挪分钟，并且不会变回未完成」+「task-009『整理高数错题本』同样可以挪」
  —— 这两条直接对应你要修的「整理高数 / C 语言」：数据层已经不再拒绝。
- **copyWith 能清空**：截止 / 耗时 / 安排 / 回收站时间四种清空各断言一次。
- **回收站 7 天**：注入 8 天前的删除时间 → 清理 1 条，今天删的不动。

### 验收补丁新增的十三条（状态门禁）

| # | 要求 | 用例 |
|---|---|---|
| 12 | `processed + deleted` 不能重新激活 | 「processed + deleted 调用 convert 不会重新激活安排」 |
| 13 | `recycle + deleted` 不能重新激活 | 「recycle + deleted 调用 convert 不会重新激活安排」 |
| 14 | `recycle + active` 不生成第二条 | 「recycle + active 调用 convert 不会生成第二条安排」 |
| 15 | `addTask` 不能绕过门禁 | 「addTask(messageId:) 不能绕开 convert 的门禁」 |
| 16 | 已有 active 时 `addTask` 不覆盖字段 | 「addTask(messageId:) 遇到已有 active 安排：返回原安排，不覆盖任何字段」 |
| 17 | 已有 active 时 `convert` 只返回原安排 | 「已有 active 安排再次 convert：只返回原安排，字段原样」 |
| 18 | `markProcessed` 不改 active 语义 | 「markProcessed 不能改变 active 安排的消息状态语义」 |
| 19 | `markProcessed` 不碰回收站 | 「markProcessed 不能处理回收站消息，也不能碰已删除安排」 |
| 20 | `markProcessed` 只放行 `pending · none` 且幂等 | 「markProcessed 只放行 pending + none，且幂等」 |
| 21 | 只有 `restoreFromRecycle` 能恢复 | 「只有 restoreFromRecycle 能把回收站消息恢复成有效安排」 |
| 22 | 恢复后仍只有一条 active | 「恢复已删除的安排：复用同一条记录，恢复后仍只有一条 active」 |
| 23 | 任何状态下都不产生第二条记录 | 「同一个 messageId 在任何状态下都不会产生第二条记录」（十一步逐一数记录数） |
| 24 | 两段式中间态不会漏成僵尸 | 「页面两段式转化的中间态：进库即 processed + active，不是 pending + active」 |

---

## 六、当前仍存在的兼容限制（B1 结束时）

1. **清单只投影 `type == task`**。考试与个人安排仍在日历里、不在清单里，与 V2.6 一致。
   B4 重做清单页时改为直接读 `store.arrangements`，三类都会出现。
2. **消息卡片仍按旧六态显示标签与筛选**。三态 `messageState` 已经生效，但界面读的是
   `legacyMessageStatus`。B3 删掉旧标签与七个筛选后才真正切换。
3. **「转化为已处理」还叫「归档」**。语义已经是 `processed + none`，文案 B3 改。
4. **回收站只有数据层**。`moveToRecycle` / `restoreFromRecycle` / `purgeMessage` /
   `purgeExpired` 都能用，但没有界面；「我的 → 回收站」格子仍写「0 / 项目一没有回收站」。
5. **页面转化的展示标记仍是两段式**：`addTask(messageId:)` 一次性写入
   `processed + active`（数据层已经原子），只有 `legacyMessageStatus` 滞后 260ms，
   为的是保住「卡片先滑回原位、再移出列表」的动画。
   **不存在 `pending + active` 的中间态**——这一点在 B1 验收补丁里用测试钉住
   （`页面两段式转化的中间态`），因为一旦允许那个组合存在，动画被打断就会
   留下「有安排却仍算待处理」的僵尸记录。那 260ms 里的落库也不再看 widget
   是否存活（`inbox_page` 里先写数据、再判 `mounted`），切页/退后台都不会漏。
   B3 重做消息页时把展示标记并进同一次写入，这条限制随之消失。
6. **学习计划仍以紫色渲染**。`ArrangementType` 里已经没有它（归入 personal），
   但种子那三条靠 `legacyCalendarType` 保住原样。B6 删除。
7. **`DemoTaskStore.items` 不包含考试 / 个人安排**，所以概览的「近期安排」
   仍只收任务派生条目（与 V2.6 相同）。B5 改成读中央 Store 后三类都会进。
8. **`arrangementType` 目前无法在清单卡片上显示**（`TaskItem` 没有对应字段）。
   B4 让清单直接读 `Arrangement` 即可，不需要给 `TaskItem` 加字段。

---

## 六之二、B1 验收补丁（状态门禁）

验收时发现 `convert()` 只判断 `isActive`，导致 `processed · deleted` 与
`recycle · deleted` 的消息再次转化会被重新激活。修复范围：

| 位置 | 改动 |
|---|---|
| `convert()` | 五段顺序门禁（见 3.4），只有 `pending · none` 能建安排 |
| `addTask(messageId:)` | 同一套门禁；已有 active 时返回原安排**且不覆盖任何字段**；返回类型改 `TaskItem?` |
| `markProcessed()` | 只放行 `pending · none`，`processed · none` 幂等，其余 `false` |
| `applyMessage()` | 回收站记录、或还挂着 active 安排时，拒绝退回 `pending · none` |
| `inbox_page` | 处理 `addTask` 返回 `null`：提示「已有安排（或安排已删除），不能重复生成」，不写任何数据 |

新增 13 条用例（`test/arrangement_store_test.dart` 第八组），并用「临时退回旧逻辑」
验证过它们是**真红**而不是复述实现：旧代码下 4 条立刻失败
（`processed + deleted`、`recycle + deleted`、`recycle + active`、只有恢复才能建安排）。

---

## 七、验证记录

| 项 | 结果 |
|---|---|
| `flutter analyze lib test` | No issues found |
| `./tools/test.sh` | **364 条全绿**（335 旧 + 16 B1 + 13 门禁补丁） |
| 旧测试改动 | **0 条断言被修改**（只改 3 行页面代码 + 4 个适配器实现） |
| 门禁用例红绿验证 | 退回旧逻辑 → 4 条红；恢复后全绿 |
| APK / 构建产物 | 未进入本次提交 |
