# V2.7 B6：日历数据源、类型体系与交互收口

> 本批次只动日历域及其直接依赖：数据查询口径、类型体系（删除第四类
> 「学习计划」）、卡片与详情、时间块拖动与冲突、三视图过渡、四端同步。
> **不碰**消息三条去路、回收站 7 天规则、安排唯一数据源、B5 已修复的
> `recycle + active` 口径。
>
> 一句话验收口径：**日历的正式安排只有一份来源（`confirmedArrangements`），
> AI 建议是状态不是类型；全应用只认考试 / 任务 / 个人安排三类；长按才拖、
> 有冲突先问再写、任何中断都回原位；三视图切换与翻页都有轻量过渡且不丢选中日。**
>
> 版本记录：
> - B5 收尾提交 `2269bae`（recycle + active 口径修复），本批次未回退它。
> - B6 代码完成后的提交见 `git log`（提交信息以「V2.7 B6」开头）。
>
> **真机与 APK 两项尚未完成**，见第九、十节；这两项是 B5 遗留 + B6 新增
> 的同一批真机工作，必须在下一轮补上，不能当作已完成。

---

## 一、修改文件清单

### 新增

| 文件 | 作用 |
|---|---|
| `lib/shared/models/arrangement_type.dart` | 三类枚举的唯一出处（`exam` / `task` / `personal`）。抽出来是为了打断 `arrangement.dart` ↔ `calendar_event.dart` 的循环 import：两个模型都要用它，谁 import 谁都会成环 |
| `lib/features/calendar/presentation/widgets/ai_suggestion_sheet.dart` | **由 `event_detail_sheet.dart` 重命名改写**。原来的「事件详情」面板在 B6 只服务一种场景：看未确认的 AI 建议（只读字段 + 「确认加入」）。正式安排改走统一详情页，所以名字也换掉，免得下次有人又往里加编辑按钮 |
| `test/calendar_view_switch_test.dart` | 第八节「视图切换」7 条（实际 10 条，三视图 × 双向 + 翻页 + 减少动画 + 连点 + 跨年闰年） |
| `test/calendar_adaptation_test.dart` | 第八节「适配」6 条（360dp / 412dp / 深色 / 1.35 倍字体 / 长文案 / 周视图窄列降级） |

### 改写

| 文件 | 变化 |
|---|---|
| `lib/shared/models/calendar_event.dart` | 删除 `enum EventType`（含 `study`）、`sourceTaskId`、`CalendarEvent.fromTask`、`hasNotEndedAt`、`copyWith`。`id` 现在**就是** `Arrangement.id`（不再有 `task-<id>` 前缀）；`type` 改为 `ArrangementType`；`isAiSuggested` 保留，表达「建议状态」 |
| `lib/shared/models/arrangement.dart` | 删除内部 `enum ArrangementType`（改为 import + `export` 转发，全仓 import 路径不用改）、删除 `legacyCalendarType` 字段与 `clearLegacyCalendarType()`、`copyWith` 里对应的参数。`toEvent()` 按类型分三支投影：任务（`startAt` 优先 → 截止 − 耗时 → 单点）、考试 / 个人安排（`dueAt` 即起点 + 时长）；`dueHasTime == false` → 全天；`arrangementType == null` → 返回 `null`，不猜 |
| `lib/features/calendar/data/demo_calendar_store.dart` | 重写为**只读投影适配器**：`confirmedEvents` / `aiSuggestionEvents` / `boardEvents` / `eventById` / `onDay` / `boardOnDay` / `countOf(ArrangementType)` / `removeOwnById` / `moveEvent`。删除 `events`、`addEvent`、`confirmStudyPlan` |
| `lib/features/calendar/data/demo_calendar_seed.dart` | 改为直接产出 `List<Arrangement>`。原来三个 `EventType.study` 紫色块按内容迁移成任务（详见 3.2） |
| `lib/shared/data/arrangement_store.dart` | 删除 `addEvent(CalendarEvent)`、`confirmStudyPlan()`；新增 `confirmSuggestion(String id, {ArrangementType? asType})`；`_seed` 直接吃 `CalendarSeedData.items(now)` |
| `lib/features/calendar/presentation/calendar_page.dart` | `with WidgetsBindingObserver`；类型筛选用 `Set<ArrangementType>`；`_dragEpoch` 取消令牌下发到每个时间块；`_moveEvent` 改「先算 → 再问 → 最后写」；视图区改 `AnimatedSwitcher` + 自定义 `layoutBuilder`；点正式安排进 `ArrangementDetailPage`，点 AI 建议开只读面板 |
| `lib/features/calendar/presentation/widgets/time_grid.dart` | `TimeBlock` 新增 `cancelToken`；`didUpdateWidget` 收到新令牌即复位（**不 setState**，见 4.4）；`_canDrag` 去掉 `!isCompleted`（已完成可拖）、加上 `!isAiSuggested` |
| `lib/features/calendar/presentation/widgets/timeline_board.dart` | 透传 `cancelToken`；`draggable: !event.isAiSuggested`；令牌变化时清 `_draggingId`；底部提示写清「长按可拖动；虚线是 AI 建议；跨日期请到详情里改」 |
| `lib/features/calendar/presentation/widgets/month_grid.dart` | `dotColorOf` 按三类取色；圆点上限 `take(4)` → `take(3)` |
| `lib/features/calendar/presentation/widgets/day_detail_sheet.dart` | 改为吃 `List<Arrangement>`，分组顺序三类，卡片复用 `ArrangementCard` |
| `lib/features/tasks/presentation/arrangement_detail_page.dart` | 新增「启动专注」，**仅 `type == task`** 时出现；页面按 id 从 Store 读，删除后显示状态页 |
| `lib/features/tasks/data/demo_task_store.dart` | 投影口径补上 `!isAiSuggested`（见 2.3） |
| `lib/features/profile/presentation/profile_page.dart` | 统计改 `countOf(ArrangementType.exam)` / `personal`，删 `studyCount`；文案改「日程共 X 项（考试 A · 个人安排 B）」 |
| `lib/features/quick_add/presentation/quick_add_fab.dart` | 新增日历安排改调 `ArrangementStore.createArrangement`，不再自己造 `CalendarEvent` |
| `lib/features/ai_assistant/mock/ai_mock_data.dart` | 默认读 `confirmedEvents`；`EventType.exam` → `ArrangementType.exam` |
| `lib/design_system/colors.dart` | 删除 Violet「学习计划」整组常量（`study*` / `onStudySoft*`）与 `AppPalette` 上的对应三个字段 |
| `lib/design_system/components/status_tag.dart` | 删除 `StatusTone.study` 及其取色分支 |

### 删除

| 文件 | 原因 |
|---|---|
| `lib/design_system/components/event_card.dart` | 旧「日历事件卡」，与 `ArrangementCard` 两套视觉语言。B6 正式安排统一走 `ArrangementCard` |

### 前后对比

```
B6 前：DemoCalendarStore.events ──(混合正式 + 建议)──> 月/周/日 + 列表 + 详情面板
        EventType{exam, task, personal, study}          ← 第四类靠 study 枚举值表达
        CalendarEvent.id = 'task-<id>'（与安排 id 不同源）

B6 后：ArrangementStore.confirmedArrangements ─> confirmedEvents ─> 正式区 / 列表 / 统计
        ArrangementStore.aiSuggestions        ─> aiSuggestionEvents ─> 虚线块（只读）
        （boardEvents 只是两者合并的**看板投影**，不参与计数与写回）
        ArrangementType{exam, task, personal}；「AI 建议」= 状态(isAiSuggested)
        CalendarEvent.id === Arrangement.id
```

---

## 二、正式安排与 AI 建议的数据查询说明

### 2.1 三个查询口径，各管一段

| 口径 | 定义位置 | 来源 | 谁可以用 | 谁不能用 |
|---|---|---|---|---|
| `ArrangementStore.confirmedArrangements` | `lib/shared/data/arrangement_store.dart` | `all` 里 `isActive && !isAiSuggested` | 清单、概览、日历正式区、统计 | — |
| `ArrangementStore.aiSuggestions` | 同上 | `all` 里 `isActive && isAiSuggested` | 日历建议区、AI 助手 | 清单、概览、统计 |
| `DemoCalendarStore.boardEvents` | `demo_calendar_store.dart` | 上面两者的合并投影 | **只给时间轴画块** | 计数、完成、拖动写回 |

`boardEvents` 是唯一的「混合投影」，命名与注释都写明它只服务看板：时间轴要在一个
格子里同时画出实线块和虚线块，否则「AI 建议排在几点」根本看不见。

### 2.2 刻意没有做的事

- **不按 `messageState` 过滤**。B5 复核时已确认：回收站只归档消息，安排是另一条轴。
  `confirmedArrangements` 里如果再加 `messageState != recycle`，就会出现「消息进回收站
  → 安排从概览消失，但清单和日历还在」的三处不一致。该条件已于 `2269bae` 撤回，
  B6 不再引入任何消息状态条件。
- **不再有 `events`**。一个没有说明的混合列表，调用方迟早把建议当正式安排去统计和拖动。
- **没有日期覆盖表、没有第二套完成状态**。拖动直接写 `ArrangementStore.move`，
  完成态只有 `Arrangement.isCompleted` 一处。

### 2.3 清单投影口径也跟着收了一次

`DemoTaskStore.items` 之前是 `isActive && type == task`——**漏了 `!isAiSuggested`**。
B6 之前种子里没有「类型 = 任务」的 AI 建议，漏写看不出来；这次把「学习计划」按内容
迁成任务后，`task-010` / `task-012` 仍是待确认建议，漏掉条件它们就会悄悄混进清单
和个人页统计（而用户一次「确认加入」都没点过）。现在补上了，并且有断言守着
（`arrangement_store_test` 里那条「种子任务 10 条，其中不含 AI 建议」）。

### 2.4 建议确认之后

`ArrangementStore.confirmSuggestion(id)` 只做一件事：把 `isAiSuggested` 置 false
（可选带 `asType` 纠正类型）。之后它自动出现在清单、概览、日历正式区——因为它本来就
是同一条记录，只是换了个状态位。没有「复制一份到正式表」这种动作，也就没有两边不一致。

---

## 三、学习计划遗留类型的清理说明

### 3.1 删掉的东西

| 被删对象 | 位置 | 说明 |
|---|---|---|
| `enum EventType`（含 `study`） | `calendar_event.dart` | 整个枚举删除，不是留个 `study` 常量。留着枚举就留着一支可以再长出来的第四类 |
| `legacyCalendarType` 字段 + `clearLegacyCalendarType()` | `arrangement.dart` | 这个字段只为「让旧事件在界面上伪装成第四类」而存在 |
| `ArrangementStore.confirmStudyPlan()` | `arrangement_store.dart` | 只服务旧类型的 API，替换为 `confirmSuggestion()` |
| `DemoCalendarStore.confirmStudyPlan()` / `addEvent()` / `events` | `demo_calendar_store.dart` | 适配器不再持有事件列表，也不再替谁生成事件 |
| `AppColors.study*` / `onStudySoft*` / `AppPalette.study` / `studyInk` / `studySoft` | `colors.dart` | 紫色是旧第四类的唯一视觉身份，整组删除 |
| `StatusTone.study` | `status_tag.dart` | 与上面那组颜色配套的标签色调，已无人使用 |
| `lib/design_system/components/event_card.dart` | — | 旧的「日历事件卡」，与 `ArrangementCard` 重复 |

界面上不再出现「学习计划 / 课程 / 作业 / 考试复习 / 实验报告 / 个人计划」作为
**类型标签**。注意：`TaskCategory` 里仍有「个人计划」这一**任务标签**——它属于清单的
分类体系，不是安排类型，`calendar_category_test` 里明确断言了这条边界。

### 3.2 历史种子按内容迁移

原来三条 `EventType.study` 紫色块：

| 原 | 现在 | `isAiSuggested` | 依据 |
|---|---|---|---|
| 高数第 4 章复习 | `task-010`「高数第 4 章复习」，任务 | **true** | 原来就是待确认的建议；内容是「要做完的一件事」 |
| 英语听力训练 | `task-011`「英语听力训练」，任务 | false | 原来已确认；同样是要做完的事 |
| 电路分析错题复盘 | `task-012`「电路分析错题复盘」，任务 | **true** | 原来就是待确认的建议 |

三条都判得出内容，所以没有用到「无法判断时迁为个人安排」这条兜底。
时间、时长、备注原样保留（20:00-21:30 / 07:30-08:00 / 15:00-16:30）。

副作用要说清：`task-011` 是**正式任务**，所以清单从 9 条变成 10 条。这不是 bug，
是「学习计划不再是类型、它本来就是要做的事」的直接结果；相关计数断言都已按新口径更新。

### 3.3 类型只剩三类之后

- 卡片、圆点、图例、筛选胶囊、统计全部按 `ArrangementType.values` 走，顺序固定
  「考试 → 任务 → 个人安排」，没有第四格。
- 颜色：考试橙 / 任务蓝 / 个人安排绿，取色只有一处 `MonthGrid.dotColorOf`。
- 「AI 建议」不再占一格筛选项。它现在是状态：块用虚线 + 「AI 建议 · 待确认」标签，
  仍写「任务 / 考试 / 个人安排」的真实类型。

---

## 四、日历拖动与冲突处理说明

### 4.1 长按流程（保留 V2.6 的形状，改的是取消与提交）

| 用户动作 | 结果 |
|---|---|
| 点一下 | 进统一 `ArrangementDetailPage`（AI 建议进只读面板），时间不变 |
| 不长按直接滑 | 交给外层：纵向滚动 / 横向翻页；时间不变 |
| 长按约 500ms | 触觉 + 轻微抖动（减少动画时改为放大），进入「拿起来」 |
| 按住移动 | 块跟手，块内实时显示**目标时刻**（已吸附 15 分钟、已夹在时间轴内） |
| 松手 | 计算目标 → 查冲突 → 无冲突直存 / 有冲突弹框 |
| 原地松手（或位移不到一个吸附刻度） | 不写 |

「显示的时刻」和「提交的时刻」是同一个值（`_targetStart`），不会出现「看到 9:20
松手变成 9:15」。

### 4.2 已完成与 AI 建议

- 已完成的安排**可以拖**：`_canDrag` 里已经没有 `!isCompleted`。拖完 `isCompleted`
  不变，也不新建安排——完成态与时间轴是两条互不干涉的轴。
- 未确认的 AI 建议**不可拖**（`draggable: !isAiSuggested` + `_canDrag` 双重保险，
  页面 `_moveEvent` 里还有第三道判断，会提示「确认加入后才能调整时间」）。

### 4.3 冲突：先问再写

旧实现是「先写库 → 再查冲突 → 用提示条告诉你撞了」，用户松手那一刻数据已经变了，
所谓提示只是事后通知，想反悔只能再拖一次。现在顺序反过来了：

1. 按原时长算出新的开始 / 结束（时长**绝不**因为拖动而改变）；
2. 冲突检查排除自己、排除全天、排除 AI 建议，只看**正式安排**；
3. 无冲突 → `moveEvent` 直接写；
4. 有冲突 → `ConfirmDialog`：`取消（恢复原时间）` / `仍然保存`；
5. 取消 → 一个字都不写（数据没动，块自然停在原位）；
6. 确认 → 才写，并提示「已移到 9:00，与「XX」时间重叠」。

不静默覆盖：被撞的那一条不会为了让路被挪走或删掉。

### 4.4 中断：必须回原位

取消令牌是一个自增 `int`（`_dragEpoch`），从页面下发到 `TimelineBoard` 再到每个
`TimeBlock`。令牌一变，块在 `didUpdateWidget` 里直接复位——**这里不能走 `setState`**，
`didUpdateWidget` 正处在一帧的构建过程中，`setState` 会抛「setState() called during
build」，而且旧的实现正是踩了这个坑，导致「切后台后块还歪在半空」。

| 中断来源 | 处理 |
|---|---|
| 指针被系统收走 | `onPointerCancel` → `_abort()` |
| 应用进入后台 / 来电 | `WidgetsBindingObserver.didChangeAppLifecycleState`（非 resumed）→ `_cancelDrag()` |
| 切页 / 切视图 / 翻页 | 事件回调里 `_cancelDrag()`（此时不在构建期，立刻 setState，不拖一帧） |
| 拖到无效区域 / 越界 | 目标时刻 `clamp` 在时间轴内，不会回绕到 00:00 |
| 跨日期 | 不支持拖动跨日；看板底部明写「跨日期请到安排详情里改」 |

`_cancelDrag()` 会判断 `SchedulerBinding.schedulerPhase`：只在 `persistentCallbacks`
（正在构建 / 布局）时才把 setState 推到帧末，其余情况立刻改。这一条是被测试逼出来的：
推一帧再改，画面里块会「先飘一下再弹回来」，而且测试里连 `pump` 两帧才收敛。

---

## 五、日 / 周 / 月三视图的过渡说明

- 视图区整体包在 `AnimatedSwitcher` 里，`key = '<视图名>-<当前页锚点>'`。
  锚点：月视图看 `_focusedMonth`，周 / 日视图看 `_selectedDate`。
  所以**换视图和翻页走的是同一套过渡**，不需要两处实现。
- 过渡 = 200ms 交叉淡入 + 3% 横向位移（`easeOutCubic` 进 / `easeInCubic` 出）。
  不整屏横推：日历一屏内容多，横推会让人找不到刚看的那一块。
- 自定义 `layoutBuilder`：默认实现会把新旧两块叠起来取**最大高度**，月网格（约 300dp）
  切到时间轴（1008dp）时下方列表会先被推下去再弹回来。现在 Stack 只按「新内容」定高，
  旧内容叠在上面淡出。
- 减少动画：`duration = Duration.zero`，过渡直接到位；状态变化（年月、选中日、筛选）
  照样更新，只是没有中间帧。
- 状态保持：切换视图不动 `_selectedDate` / `_focusedMonth` / `_visibleTypes`，
  切完年月、日期、筛选都还是原来那一份。

翻页规则（三视图共用一套阈值与方向判定，见 `calendar_swipe_*_test`）：
左滑进入未来、右滑回到过去；月视图保留日号（目标月没这一天取月末）、跨年进位、
闰年 2/29 正常；周视图固定 ±7 天（星期几天然保持）；日视图 ±1 天并同步日期头。

---

## 六、自动化测试结果

```
flutter test
00:33 +473: All tests passed!
```

B6 相关文件（全部通过）：

| 文件 | 条数 | 对应第八节 |
|---|---|---|
| `test/calendar_category_test.dart` | 20（类型体系 6 / 数据口径 7 / 日历界面 7） | 数据源、类型体系 |
| `test/calendar_block_drag_test.dart` | 21 | 时间块 10 条全部覆盖，另加点击/滑动误触、减少动画、边界夹取、抖动 |
| `test/calendar_view_switch_test.dart` | 10（新增） | 视图切换 7 条 |
| `test/calendar_adaptation_test.dart` | 6（新增） | 适配 6 条 |
| `test/calendar_swipe_month_test.dart` | 7 | 跨月 / 跨年 / 闰年 / 速度阈值 |
| `test/calendar_swipe_week_day_test.dart` | 19 | 周 / 日翻页、手势互不误触 |
| `test/arrangement_store_test.dart` | 29 | 唯一数据源、适配器无第二份列表 |
| `test/recycle_keeps_arrangement_test.dart` | 7 | recycle + active 三处同步（B5 回归） |
| `test/arrangement_entry_points_test.dart` | 4 | 三类都进统一详情页 |

第八节清单逐项对照：

- **数据源（6）**：正式事件来自 `confirmedArrangements` ✅ / 建议来自 `aiSuggestions` ✅ /
  recycle + active 继续显示 ✅ / 回收站不隐藏关联安排 ✅ / 未确认建议不进正式区 ✅ /
  同一 `arrangementId` 三处一致 ✅
- **类型体系（5）**：只显示三类 ✅ / 不再显示学习计划 ✅ / 不再用 `EventType.study` ✅ /
  历史种子迁移正确 ✅ / AI 建议不被当成第四类 ✅
- **时间块（10）**：不长按不能拖 ✅ / 长按抖动可连续拖 ✅ / 已完成可拖且完成态不变 ✅ /
  拖动时长不变 ✅ / 冲突取消不写 ✅ / 冲突确认才写 ✅ / 指针取消回原位 ✅ /
  切页切后台回原位 ✅ / 越界不回绕 00:00 ✅ / 跨日有明确提示 ✅
- **视图切换（7）**：三视图之间过渡 ✅ / 月与月 ✅ / 周与周 ✅ / 日与日 ✅ /
  减少动画有效 ✅ / 连点不漂移 ✅ / 跨年跨月闰年正确 ✅
- **适配（6）**：360dp ✅ / 412dp ✅ / 深色 ✅ / 1.35 倍字体 ✅ / 长标题长来源长备注 ✅ /
  周视图窄列降级 ✅

新增测试顺带抓到一个真问题：**360dp + 1.35 倍字体时，月视图顶栏「2026年11月」
那一行溢出 37px**。原因是月份用 `Text` 直接放在 `Row` 里，两个 48dp 箭头 + 放大后的
标题超过了 360dp。已改为 `Flexible + FittedBox(scaleDown)`：空间不够时整行**缩小**
而不是截成「2026年1…」——月份是页面的主锚点，缩一号比截断好认。

## 七、`flutter analyze` 结果

```
Analyzing taskflow...
No issues found! (ran in 4.0s)
```

---

## 八、真机测试设备与操作记录

**未完成。** 本轮没有可用真机 / 模拟器会话，`adb` 也没有连上任何设备。
第九节列出的 B5-01~B5-08 与 B6 日历走查必须在有设备时补做，
**不能因为「测试都过了」就当作已完成**。

---

## 九、截图 / 录屏

**未完成。** 待补清单（B5 遗留 + B6 新增，一次做完）：

- B5-01 浅色概览首屏 / B5-02 深色概览首屏 / B5-03 360dp + 1.35 倍字体 /
  B5-04 完成动画过程 / B5-05 撤销完成 / B5-06 概览空状态 /
  B5-07 概览进详情并返回 / B5-08 消息转安排后概览同步出现
- B6：月 / 周 / 日切换、三视图连续翻页、正式安排与 AI 建议同屏、
  长按拖动、冲突确认框、已完成安排拖动、深色主题、小屏 + 字体放大

---

## 十、APK

**未构建。** `pubspec.yaml` 仍是 `version: 2.6.0+20`；版本号统一在 B8 改为
`2.7.0+21`，届时一次出包并记录路径 / 签名类型 / SHA-256（流程见
`docs/release_signing.md`，脚本 `tools/build_apk.sh --internal`）。

本批次因此**没有**新的 APK 路径与哈希可填，原因写在上一段，不编造。

---

## 十一、已知限制

1. **不支持跨日期拖动**。看板底部有明确提示「跨日期请到安排详情里改」，
   没有做「拖到边缘自动翻页」——那需要另一套边界态与回退逻辑，
   B6 只承诺「不支持时说得清楚」，不承诺支持。
2. **AI 建议不能拖动改时间**。当前没有「调整建议时间」的需求，按「只允许查看」处理；
   要改先「确认加入」，再当正式安排拖。
3. **冲突只比正式安排**。与 AI 建议的虚线块重叠不弹框——建议还没被认下，
   拿它去拦用户的正式安排不合理。
4. **清单条数从 9 变 10**。`task-011`「英语听力训练」原先是已确认的学习计划，
   现在是被确认的任务；这是迁移的必然结果，不是重复计数。
5. **`docs/design_decisions.md` 与旧验收清单里仍有「四类 / 紫色」的历史表述**。
   代码与色板已清理，文档统一留到 B8 收口时一起改（避免这一批改动摊到十几个文档里）。
6. **真机 / APK 未做**，见第八、九十节。
