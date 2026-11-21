# V2.7 B7：AI 接管

> 本批次只新增「AI 接管」这一件事，并顺手改掉 AI 助手里「学习计划」的旧说法。
> **不碰**回收站 7 天规则、消息三条去路、清单三类安排、概览统一数据源、
> 日历正式区与建议区分离、`recycle + active` 的四端同步口径。
>
> 一句话验收口径：**「我的」和「消息」两个入口控制的是同一个全局开关；
> AI 处理的结果只能是考试 / 任务 / 个人安排三类；AI 建议与 AI 草稿都是「待确认
> 状态」，不是第四类、更不是新的消息状态；所有写入仍然只经过
> `ArrangementStore.convert()` 一道门。**
>
> 版本记录：
> - 上一个提交 `177894f`（B6 补测），本批次未回退它。
> - B7 的提交信息以「V2.7 B7」开头，见 `git log`。
>
> **真机走查当时仍未完成**（APK 已在 B8 补出），见第九节。真机走查是 B5 / B6 遗留 +
> B7 新增的同一批工作，不能因为「测试都过了」当作已完成；B8 在模拟器上补做了
> 其中能做的部分，物理真机仍欠着。

---

## 一、修改文件清单

### 新增

| 文件 | 作用 |
|---|---|
| `lib/features/ai_takeover/domain/arrangement_classifier.dart` | 本地规则分类器：词表 → 类型 + 置信度 + 名称 + 时间 + 耗时 + 判定理由。纯函数，无状态、无网络 |
| `lib/features/ai_takeover/data/ai_takeover_store.dart` | **全局 AI 接管状态**：`enabled` / `mode` / 按 `messageId` 索引的草稿表。两个入口共用这一个单例 |
| `lib/features/ai_takeover/presentation/ai_takeover_sheet.dart` | 说明面板：状态 + 开关 + 七条能力说明 + 两个模式选项 + 两句诚实声明。两处入口打开的是**同一个**面板 |
| `lib/features/ai_takeover/presentation/widgets/ai_takeover_card.dart` | 「我的」页面的 AI 接管卡片。纯展示，不持有状态 |
| `test/ai_takeover_classifier_test.dart` | 分类识别 8 条 + 名称 / 时间 / 耗时 / 空输入 4 条（12 条） |
| `test/ai_takeover_settings_test.dart` | 设置同步 4 条 + 诚实边界 2 条 + 适配与说明 5 条（11 条） |
| `test/ai_takeover_auto_test.dart` | 全自动 7 条 + 界面 1 条（8 条） |
| `test/ai_takeover_confirm_test.dart` | 先确认 10 条 + 草稿隔离与「不新增状态」2 条（12 条） |
| `test/ai_takeover_gate_test.dart` | 数据门禁 7 条 |
| `test/ai_message_source_test.dart` | 消息来源 3 条（模拟新消息 ×2 + 手动导入） |

### 改写

| 文件 | 变化 |
|---|---|
| `lib/features/profile/presentation/profile_page.dart` | 「清理演示数据」文案去掉「学习计划」，改成「消息、考试、任务、个人安排、AI 接管设置与完成状态」；重置时补 `_aiTakeover.reset()`；在 AI 模型卡与数据管理宫格之间插入 `AiTakeoverCard`；「AI 自动化」副标题从「自动建任务…（后续版本）」改为「自动建安排已可用（演示规则）· 自动排期未实现」 |
| `lib/features/inbox/presentation/inbox_page.dart` | 搜索行下方新增两个东西：`AI 接管`状态行（`Key('inbox-ai-takeover')`，点开同一个说明面板）与「模拟新消息」按钮（`Key('inbox-simulate')`）；新增 `_aiTakeover` 监听；`_simulateMessage()` 写入后按结果给不同提示 |
| `lib/features/inbox/presentation/import_message_page.dart` | **从「只给一句提示」改成真的写库**：内容 + 来源应用 + 可选群名 / 发送人 → `pending` 消息 → 插到待处理最前 → 接管开着就立刻跑一遍识别 |
| `lib/features/inbox/data/demo_inbox_store.dart` | 新增 `addMessage(InboxMessage)`：id 空或已存在返回 `false`，否则插到下标 0。**不触发 AI**，识别时机由调用方决定 |
| `lib/features/inbox/mock/inbox_mock_data.dart` | 新增 `simulatedTemplates`（5 条）与 `simulated(now, seq)`：id = `sim-<微秒>-<seq>`，`seq` 兼作模板下标，所以固定时钟下连点两次也是两条不同消息 |
| `lib/features/inbox/presentation/widgets/message_detail_sheet.dart` | 新增 `draft` 参数与 `_AiDraftBlock`（`Key('message-ai-draft')`）；`MessageDetailAction` 增加 `confirmDraft` / `discardDraft` |
| `lib/features/inbox/presentation/inbox_message_actions.dart` | `openDetail` 先 `ensureDraft` 再带草稿进面板；`confirmDraft` 与 `convert` 走同一套转换面板；新增 `discardDraft()`（只删草稿，消息仍待处理）；转换成功后 `clearDraft` |
| `lib/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart` | 新增可选 `AiDraft preset`：AI 只多传一个预填，表单仍是同一套；顶部出现「下面是 AI 接管预填的内容，请核对」 |
| `lib/features/ai_assistant/presentation/ai_assistant_page.dart` | `_confirmPlan` 改为 `Future<void>` 并调 `openQuickAdd(..., sheetTitle: '把建议设为安排')`；不再自己构造 `TaskItem`、不再写死 `TaskCategory.personal` |
| `lib/design_system/components/ai_response_card.dart` | 「学习计划建议」→「AI 安排建议」；「待确认」→「待确认安排」；「确认加入 / 已加入任务」→「确认并设置安排 / 已加入清单」；底部说明改为「确认后会打开统一安排设置：选择考试 / 任务 / 个人安排…」 |
| `lib/features/ai_assistant/mock/ai_mock_data.dart` | 回复文案改成「待确认的安排建议，不是第四种类型」 |
| `test/recycle_bin_test.dart` | 「我的」页新增卡片把回收站格子推到首屏外，补 `scrollUntilVisible` |
| `test/time_and_sync_test.dart` | 原「消息页不含任何 AI 字样」已被新入口打破，改为逐条点名 7 个旧的 AI 过程态文案（待识别 / 待确认消息 / AI 提取中 / AI 已识别 / AI 已转化 …） |

### 前后对比

```
B7 前：消息 → 用户手动选「转为清单」或「转化为已处理」，AI 只在助手页给建议卡

B7 后：消息 ─┬─> 用户手动处理（三条去路不变）
             └─> AI 接管（本地规则）
                    ├─ 先确认：草稿（内存 Map）──用户确认──> convert()
                    └─ 全自动：高置信度 ──直接──> convert()

写入仍然只有一条路：ArrangementStore.convert()。AI 没有自己的写入口。
```

---

## 二、AI 接管状态 Store 说明

### 2.1 为什么必须是单例

用户指令第二节写明：两个入口控制同一个功能，两页共用实例、实时同步、**不许各存一份**。

所以状态只存在 `AiTakeoverStore.instance` 一处：

- 「我的」页面的 `AiTakeoverCard` 只接收 `enabled` / `mode` 两个值，自身无状态；
- 「消息」页面的入口行只读 `_aiTakeover.enabled / mode`；
- 说明面板 `AiTakeoverSheet` 直接读写这个单例，自己不存任何开关；
- 两个页面各自 `addListener` 刷新。**同步靠的是同一份数据 + 各自监听，不是靠互相通知。**

如果两边各存一个 `bool`，结果一定是「我的里开着、消息里显示关着」——这类不一致
用户一眼就能看见，而且没法解释。

### 2.2 字段与方法

| 成员 | 类型 | 说明 |
|---|---|---|
| `enabled` | `bool` | 默认 `false`。只在会话内有效 |
| `mode` | `AiTakeoverMode` | `automatic` / `confirm`，默认 `confirm` |
| `statusLabel` / `summaryLabel` | `String` | `已开启`/`已关闭`、`已开启 · 先确认`。三处界面共用同一个措辞 |
| `enable({mode})` | `({int drafted, int converted})` | 开启（可选顺便定模式）；开启那一刻就把现有待处理消息过一遍，返回这一趟的结果 |
| `disable()` | `void` | 关闭并**清空全部草稿**——开关关着却还挂着「AI 的判断」是自相矛盾 |
| `setMode(mode)` | `void` | 只改模式；若已开启则立刻重跑一遍（先确认 → 全自动时，已有草稿的高置信度消息会当场转换） |
| `runPending({now})` | `({int drafted, int converted})` | 处理所有待处理消息。调用时机：开启、切模式、手动导入、模拟新消息。**不在 build 里调**，它会写数据源 |
| `ensureDraft(message, {now})` | `AiDraft?` | 详情页兜底补一份草稿；只在「接管开启 + 消息真的 `pending · none`」时生成 |
| `draftOf` / `hasDraftFor` / `draftCount` | — | 草稿查询 |
| `clearDraft(messageId)` | `bool` | 只删草稿，**不动消息本身** |
| `reset()` | `void` | 恢复「关闭 + 先确认 + 空草稿」。调用方：清理演示数据、测试 |
| `sessionNotice` / `demoBoundary` | `static const String` | 两句固定的诚实声明，三处界面引用同一常量，避免措辞走样 |

### 2.3 持久化：**没有**

没有任何 `SharedPreferences` / 文件 / 数据库写入。重启后必然是「关闭 · 先确认」。
界面上三处都写明了这件事，措辞统一取自 `AiTakeoverStore.sessionNotice`：

> 当前设置只在本次运行会话内有效，重启应用后恢复为「关闭 · 先确认」。

`test/ai_takeover_settings_test.dart` 里有一条用例专门守这句（重启后默认关闭 + 先确认），
另有一条守「界面不得出现『设置已保存』这类说法」。

---

## 三、两种模式的状态迁移说明

### 3.1 参与的对象只有三个

| 对象 | 存在哪里 | 谁能改 |
|---|---|---|
| 消息记录 | `ArrangementStore`（`messageState` / `arrangementState`） | 只有 `ArrangementStore` 的写方法 |
| AI 草稿 | `AiTakeoverStore._drafts`（内存 Map，按 `messageId`） | `AiTakeoverStore` |
| 正式安排 | 与消息**同一条记录**（`arrangementState = active`） | `ArrangementStore.convert()` 等 |

草稿不是第四种对象，它挂在消息上；转换之后消息自己变成安排，没有「再复制一份」的动作。

### 3.2 迁移表

| 起点 | 触发 | 消息 | 草稿 | 清单 / 概览 / 日历 |
|---|---|---|---|---|
| 关闭 | 打开面板点「启动 AI 接管」 | 不动 | 每条待处理生成一份 | 不变（先确认） |
| 关闭 | 启动时模式 = 全自动 | 高置信度 → `processed · active`；低置信度不动 | 高置信度不留；低置信度留一份 | 高置信度那几条同时出现在三处 |
| 开启 · 先确认 | 来了新消息（导入 / 模拟） | `pending · none` | 新增一份 | 不变 |
| 开启 · 先确认 | 用户「确认并设置安排」→ 提交 | → `processed · active` | 删除 | 三处同时出现 |
| 开启 · 先确认 | 用户「不采用」 | 仍 `pending · none` | 删除 | 不变 |
| 开启 · 先确认 | 切到全自动 | 高置信度 → `processed · active` | 高置信度删除 | 变动的那几条同时出现 |
| 开启 · 全自动 | 来了新消息，高置信度 | → `processed · active` | 不留 | 三处同时出现 |
| 开启 · 全自动 | 来了新消息，低置信度 / 多类冲突 | 仍 `pending · none` | 留一份，详情里说明原因 | 不变 |
| 开启 · 全自动 | 切回先确认 | 不动 | 现有待处理都补草稿 | 不变（已转换的不回退） |
| 任意 | 关闭 | 不动 | 全部清空 | 不变 |
| 任意 | 清理演示数据 | 回种子 | 清空 | 回种子 |

三条硬约束：

1. **切换模式不会重置消息**。`setMode` 只改 `_mode` 并重跑一遍 `runPending()`；
   `runPending` 对消息的唯一写操作是「全自动 + 高置信度 → `convert()`」。
   不会把已处理的消息退回待处理，也不会清空搜索词或列表状态。
2. **关掉 AI 不会删任何消息**。`disable()` 只清草稿。
3. **AI 不会自动删除消息**。全流程没有一处调用删除 / 回收站接口
   （`test/ai_takeover_auto_test.dart` 里有一条专门守这个）。

### 3.3 `runPending()` 的执行顺序

1. 接管没开 → 直接返回 `(0, 0)`，一个字都不写；
2. 先算出当前所有待处理消息的 id 集合，把**已经不再待处理**的草稿删掉
   （消息被手动转过 / 被删 / 进了回收站）；
3. 逐条 `pendingMessages`：
   - 回收站里的跳过（B2 规则：先恢复到清单，再谈转换）；
   - 分类 → 计数 `drafted++`；
   - 全自动且高置信度 → `convert()`，成功则删掉这条草稿、`converted++`；
     被门禁挡下则保留草稿（理论上不会发生，因为这里的输入一定是 `pending · none`）；
4. 有任何变化才 `notifyListeners()`。

---

## 四、三类分类规则说明

### 4.1 判定只做一件事：数原文里的关键词

| 类别 | 关键词 |
|---|---|
| 考试 `exam` | 考试、期中、期末、测验、模拟考、体测、体能测试、答辩、考核 |
| 任务 `task` | 作业、提交、上交、完成、报告、截止、老师、学校要求、社团、部门、派发、班级、组织要求 |
| 个人安排 `personal` | 约饭、出去玩、校园行走、聚会、讲座、宣讲、活动、竞赛、比赛、报名、见面 |

只读**原文**（`originalText`），摘要只在原文为空时兜底。

### 4.2 置信度与判定

| 情况 | `type` | 置信度 | 全自动模式下的结果 |
|---|---|---|---|
| 只命中一类、命中 ≥2 个说法 | 该类 | 0.92 | 直接转成安排 |
| 只命中一类、只命中 1 个说法 | 该类 | 0.85 | 直接转成安排 |
| 同时命中两类及以上 | **null** | 0.45 | **不转换**，留在待处理，详情写明冲突在哪 |
| 一个都没命中 | **null** | 0.2 | **不转换**，留在待处理 |

门槛常量 `ArrangementClassifier.highConfidence = 0.8`，`isHighConfidence` 同时要求
`type != null`——**判不出类型就永远不算高置信度**，不可能被自动写进清单。

### 4.3 刻意不做的事

- **不看来源**。应用名、群名、发送人一律不参与判断。用户在「社团部长群」里完全
  可能收到一条约饭消息，拿群名猜类型是替用户做决定。
- **不静默选择**。多类命中不按「考试 > 任务 > 个人安排」的优先级硬选一个。
  猜错会把一条待办变成不进清单的私事，用户再也找不到它。
- **不兜底成「任务」**。零命中就是零命中，`type` 留空。
- **不编造时间**。时间全部来自既有的 `DueParser`（与手动转换同一套规则、同一套
  证据），认不出来就留空并给出原因（`timeNote`）。
- **不补默认耗时**。原文没写就返回 `null`，不塞 60 分钟——一个凭空的数字会直接
  决定日历上时间块的长度，用户会以为是自己填的。

### 4.4 名称与耗时

- 名称：取摘要，去掉 `【教务通知】` 这类前缀，再去掉「某某：」前缀
  （冒号前不超过 8 个字才当说话人，否则 `19:30 到期` 会被切坏）。
- 耗时：`两小时` / `一个半小时` / `90 分钟` / `半小时` 四种形态；
  结果限制在 1–720 分钟，超出视为读不出来。

### 4.5 低置信度在全自动模式下怎么落地

用户指令第六节要求：全自动模式下低置信度**不转换、留在待处理、不生成 active、
详情显示 AI 无法确定的原因、并给三种操作**。落地方式：

- 消息仍是 `pending · none`，一级列表里还是那张待处理卡；
- 详情面板顶部出现 `_AiDraftBlock`，类型标签显示「无法判断类型」，
  下面一行是 `reason`（例如「同时命中「社团」（任务）与「活动」（个人安排），
  无法只归一类，需要你手动选择。」）；
- 同一个面板里原有的三个动作照旧可用：`转为清单` / `转化为已处理` / `删除`。

没有引入「待识别 / 待确认」这种新的一级状态或筛选项。

---

## 五、草稿生命周期说明

### 5.1 草稿是什么

`AiDraft` 是一条**只存在于内存的待确认内容**：

| 字段 | 含义 |
|---|---|
| `messageId` | 挂在哪条消息上（Map 的 key，天然保证「同一消息只有一份」） |
| `type` | 识别出的类型；`null` = 判不了 |
| `confidence` / `confidenceLabel` | 0–1 与「92%」两种形态 |
| `title` | 预填名称 |
| `reason` | 判定说明（给用户看的那句话） |
| `dueAt` / `dueHasTime` | 识别到的时间；`hasTime == false` 表示只到日 |
| `durationMinutes` | 识别到的耗时，可为 null |
| `timeEvidence` / `timeNote` | 「凭什么填了这个时间」/「为什么没填」 |

### 5.2 生命周期

| 时机 | 草稿 |
|---|---|
| 开启接管 / 切换模式 / 手动导入 / 模拟新消息 | 给每条待处理消息生成一份 |
| 打开消息详情（接管开着、消息 `pending · none`） | `ensureDraft` 补一份；已有则复用，不重新生成（避免用户改过的内容被覆盖） |
| 确认并转换成功 | 删除（消息已进已处理，草稿没有意义了） |
| 用户点「不采用」 | 删除，消息仍是待处理 |
| 消息被手动转成安排 / 被删除 / 进回收站 | 下一次 `runPending()` 时清掉 |
| 关闭 AI 接管 | 全部清空 |
| 清理演示数据 | 全部清空 |
| 退出应用 | 全部消失（内存） |

### 5.3 草稿不碰任何状态位

这一条是本批次最容易走歪的地方，所以用测试钉住了：

- `MessageState.values.length == 3`（`pending` / `processed` / `recycle`），没有第四态；
- 草稿生成后 `message.messageState` 仍是 `pending`、`arrangementState` 仍是 `none`；
- 草稿不进 `confirmedArrangements` / `pendingMessages` 之外的任何查询——
  清单、概览、日历正式区、日历建议区都没有它；
- 界面上没有「待 AI / AI 提取中 / AI 已识别 / 待确认消息 / AI 已转化」这些字样。

---

## 六、消息到安排的关联说明

### 6.1 不新增记录，只改同一条

`ArrangementStore.convert(messageId, …)` 的输入是 **messageId**，输出是同一条
`Arrangement` 记录换了状态：

```
pending · none  ──convert()──>  processed · active
```

`messageId` 与 `arrangementId` 是同一行记录上的两个字段（消息域用 `messageId`
索引，安排域用 `id`），所以「消息 → 安排」的对应关系不需要额外的关联表，
也就不可能出现「消息指向 A、安排指向 B」的错位。

### 6.2 门禁（复用的，不是新写的）

AI 走的就是 B1 / B3 那个 `convert()`，判断顺序原样继承：

| 当前状态 | 返回 | 后果 |
|---|---|---|
| 找不到该 messageId | `null` | 不写 |
| `recycle · *` | `null` | 回收站消息 AI 一律不碰，必须先恢复到清单 |
| `* · active` | 原安排 | **幂等**：不覆盖标题 / 类型 / 时间 / 耗时，不建第二条 |
| `* · deleted` | `null` | 安排已删除，只能先回收站再恢复 |
| `processed · none` | `null` | 已「转化为已处理」，不允许再转 |
| `pending · none` | 新安排 | 唯一合法入口 |

另外两条：

- 已有 `active` 时，详情面板显示「这条消息已经转为清单「XX」，不能重复生成」——
  **不是**把 AI 的判断覆盖上去。
- AI 不提供任何删除能力：全流程不调用 `deleteMessage` / 移到回收站 / 永久删除。

### 6.3 四端同步

转换成功后，四个位置读的是**同一行记录**，所以不需要额外同步动作：

| 位置 | 查到它的路径 |
|---|---|
| 消息页「已处理」二级列表 | `processedMessages` |
| 清单 | `confirmedArrangements`（`isActive && !isAiSuggested`） |
| 概览「近期安排」 | 同上 |
| 日历正式区 | `confirmedEvents` ← 同上 |
| 安排详情 | 按 `id` 读；来源原文与关联消息按 `messageId` 读 |

AI 生成的那条不额外打 `isAiSuggested`——它在被写入的那一刻就已经是正式安排了
（`confirmSuggestion` 那条路径是给「日历上虚线建议块」用的，两者不要混）。

---

## 七、自动化测试结果

```
flutter test
00:36 +527: All tests passed!
```

（B6 结束时是 474 条，本批次净增 53 条。）

| 文件 | 条数 | 对应用户指令第十二节 |
|---|---|---|
| `test/ai_takeover_settings_test.dart` | 11 | 设置同步 4 + 诚实边界 2 + 适配和说明 5 |
| `test/ai_takeover_classifier_test.dart` | 12 | 分类识别 8 + 名称 / 时间 / 耗时 / 空输入 4 |
| `test/ai_takeover_auto_test.dart` | 8 | 全自动 7 + 界面 1 |
| `test/ai_takeover_confirm_test.dart` | 12 | 先确认 10 + 草稿隔离 2 |
| `test/ai_takeover_gate_test.dart` | 7 | 数据门禁 7 |
| `test/ai_message_source_test.dart` | 3 | 第四节「消息来源」 |

### 逐项对照

**设置同步（4/4）**
1. 我的页面开启 → 消息页面立即显示已开启 ✅
2. 消息页面关闭 → 我的页面立即显示已关闭 ✅
3. 两处模式选择保持同步 ✅
4. 重启后默认关闭 + 先确认，且界面写明「只在本次会话有效」（不声称已持久化）✅

**分类识别（8/8）**
1. 考试关键词 → 考试 ✅
2. 体测 / 体能测试 → 考试 ✅
3. 作业 / 提交 / 报告 → 任务 ✅
4. 社团 / 老师 / 学校派发的工作 → 任务 ✅
5. 讲座 / 宣讲 / 聚会 / 约饭 → 个人安排 ✅
6. 个人参加的竞赛 / 比赛 → 个人安排 ✅
7. 同时命中两类 → 低置信度，不静默选择 ✅
8. 一个关键词都没有 → 不编造类型 ✅
（另有 4 条：名称去前缀 / 只到日不补时刻 / 耗时读不出留空 / 空输入不异常）

**全自动（7/7）**
1. 高置信度自动转为清单 ✅
2. 低置信度仍留在待处理并说明原因 ✅
3. 自动转换后进入已处理二级列表 ✅
4. 清单、概览、日历同步出现 ✅
5. 来源与原文保持一致 ✅
6. 同一消息不会重复生成安排 ✅
7. 不会自动删除或永久删除消息 ✅

**先确认（10/10）**
1. 生成草稿但不改变消息状态 ✅
2. 草稿不进入清单 ✅
3. 草稿不进入概览 ✅
4. 草稿不进入日历正式区，也不是虚线建议块 ✅
5. 详情能看到草稿与依据（类型 / 置信度 / 时间依据 / 名称 / 耗时 / 原文 / 来源）✅
6. 可以改三类标签，确认后按新类型落库 ✅
7. 可以改时间、耗时与备注 ✅
8. 取消草稿后消息仍为待处理 ✅
9. 确认后变成 `processed · active` ✅
10. 四端同步（消息 / 清单 / 概览 / 日历）✅

**数据门禁（7/7）**
1. 已有 active 安排：不覆盖标题 / 类型 / 时间 / 耗时 ✅
2. `processed · deleted` 不能直接转换 ✅
3. `recycle · active` 不能直接转换 ✅
4. `recycle · deleted` 不能直接转换 ✅
5. `processed · none` 不能直接转换 ✅
6. 手动安排不进消息域，也不会被 AI 拿去当消息 ✅
7. 回收站里的消息不会被 AI 自动处理 ✅

**适配和说明（7/7，实测 7 条）**
1. 说明面板逐条写明能做什么，并说清是本地演示规则 ✅
2. 消息页入口不伪装成筛选 Chip，也不改消息状态 ✅
3. 深色主题下卡片与面板正常 ✅
4. 360dp 小屏下卡片与面板不溢出 ✅
5. 1.35 倍字体下不裁字、不溢出 ✅
6. 说明面板可以滚动 ✅
7. 长原文 + 长来源时消息详情面板不溢出 ✅

**用户指令要求的 43 条：全部覆盖。** 另外 10 条是补充：草稿唯一性 /
草稿不新增消息状态 / 名称前缀 / 时间只到日 / 耗时留空 / 空输入 / 手动导入
/ 模拟新消息 ×2 / 全自动界面提示。

### 三条在写测试时被逼出来的实现修正

1. **`AiDraft` 缺 `hasType`**。详情面板要按「有没有类型」切标签色调，
   一开始直接写 `draft.type != null`，后来补了 getter——不是为了好看，
   是因为同一判断在三个 widget 里出现，早晚写岔。
2. **草稿必须能「补」**。接管是后开的、或草稿被 `runPending` 清过一次之后，
   用户点开一条待处理消息时应当仍能看到 AI 判断，所以加了
   `ensureDraft()`；但它只在 `pending · none` 时动手，否则详情页会给一条
   已转化的消息凭空长出一块「AI 建议」。
3. **面板里的按钮会点空**。`AppBottomSheet` 内部是 `SingleChildScrollView`，
   内容一长，底部按钮落在 800×600 视口之外；`tester.tap` 在那种情况下只
   产生一条 warning 而不报错，用例会「假通过」或莫名其妙失败。测试里统一
   先 `scrollUntilVisible` 再点（手动导入页的「收进待处理」是同一个坑）。

---

## 八、`flutter analyze` 结果

```
Analyzing taskflow...
No issues found! (ran in 3.7s)
```

（过程中修掉一条 `unused_import`：`ai_takeover_auto_test.dart` 里的
`package:flutter/material.dart` 已无用，删除。）

---

## 九、模拟器 / 真机走查记录

**未完成。** 本轮仍没有可用的真机 / 模拟器会话（`flutter devices` 在当前环境
无法枚举设备），因此 B5 / B6 / B7 三批的真机走查**一起欠着**。

待走查清单（一次做完，按批次归档到 `docs/screenshots/`）：

- **B5 遗留（8 项）**：浅色概览首屏 / 深色概览首屏 / 360dp + 1.35 倍字体 /
  完成动画过程 / 撤销完成 / 概览空状态 / 概览进详情并返回 /
  消息转安排后概览同步出现
- **B6 遗留**：月 / 周 / 日三视图切换、连续翻页、正式安排与 AI 建议同屏、
  长按拖动、冲突确认框、已完成安排拖动、深色、小屏 + 字体放大
- **B7 新增**：
  1. 「我的」页 AI 接管卡片（关闭态 / 开启态各一张）
  2. 说明面板全屏（含七条说明与两个模式）
  3. 「消息」页 AI 接管入口行（未开启 / 已开启）
  4. 「模拟新消息」按钮 → 先确认模式下的草稿
  5. 「模拟新消息」按钮 → 全自动模式下当场生成的安排（并在清单 / 概览 / 日历各看一次）
  6. 消息详情里的 AI 草稿块（高置信度与「无法判断类型」各一张）
  7. 确认草稿 → 统一安排设置（类型已预选、时间已预填）
  8. 关闭 AI 接管后草稿消失、消息仍在待处理
  9. 深色主题、360dp、1.35 倍字体三张适配图
  10. 一段 20 秒录屏：从「消息」页开启接管 → 模拟新消息 → 确认 → 清单里看到

---

## 十、仍未接入真实通知监听

明确声明，以下三件事**都没有做**，也不在本批次范围内：

1. **没有通知监听**。没有 `NotificationListenerService`、没有
   `flutter_local_notifications`、没有申请任何通知权限。
2. **不读取其他应用的数据**。微信 / QQ 的消息一条都拿不到。
3. **不联网、没有模型**。分类全部来自 `ArrangementClassifier` 的本地关键词表；
   `AiTakeoverStore.demoBoundary` 这句原文被三处界面共用：

   > 当前使用本地演示规则：不读取微信 / QQ 等应用的真实通知，不申请通知权限，
   > 不联网，也不会把预设规则说成模型推理。

所以「新消息」在这个版本里只有两个来源：**手动导入**（真的写库）与
**明确标注演示的「模拟新消息」按钮**。两者生成的记录都带完整来源
（应用 / 群名 / 发送人 / 接收时间），因此下游「来源展示」是真的，只有
「消息怎么进来的」这一段是演示。

---

## 十一、APK

**B7 执行当时未构建**（`pubspec.yaml` 还是 `2.6.0+20`，版本统一留给 B8）。
这一条按当时的实际情况保留，不改写成「已完成」。

B8 已补上出包，实际产物：

| 项 | 值 |
|---|---|
| 路径 | `dist/TaskFlow-v2.7.0-internal.apk`（归档 `历史版本/V2.7.0.apk`） |
| 大小 | 54,308,046 字节（51.8 MB） |
| 版本 | `versionName 2.7.0` / `versionCode 21` |
| 签名 | `CN=Android Debug`，APK Signature v2（内部测试，不对外） |
| SHA-256 | `1DA1F71CF3F4120F20B987C11B702C94455BEBC3EB09558A8A0D3F9BC2E3E755` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET / 无通知监听** |

完整的核对过程（badging、权限、覆盖升级、安装）见
[`v2.7_final_delivery.md`](v2.7_final_delivery.md) 第十一、十二节。

---

## 附：已知限制

1. **设置不持久化**。重启回到「关闭 · 先确认」，这是本批次刻意的范围，
   不是遗漏；界面上已写明。
2. **分类器是关键词表**。同义说法覆盖不全（例如只说「周四一起去看看」既没
   命中「约饭」也没命中「活动」→ 判不了）。这是「宁可判不了、也不猜」的直接
   代价，符合用户指令第五节。
3. **多类冲突一律交给人**。没有做「主句 / 从句权重」这类消歧，规则一复杂就
   没法解释给用户听。
4. **一条消息最多一条安排**。同一消息里既有考试又有作业时，只保留 AI 判出的
   那一条；要拆成两条需要用户手动处理一次再新建，本批次没做「一拆多」。
5. **AI 不处理回收站消息**。必须先在回收站里「恢复到清单」，之后才可能被
   AI 接管处理（这是 B2 规则，不是新限制）。
6. **手动导入页不做正文解析预览**。粘贴后直接入库，识别结果在详情里看；
   先预览再入库需要另一套「未保存草稿」的界面，留到后续。
7. **真机走查与 APK 未做**，见第九、十一节。
