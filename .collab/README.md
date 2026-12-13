# WorkBuddy × Codex 协作协议

一条 git 仓库、两个 AI、一个裁判。WorkBuddy 干活，Codex 验收，你只看汇总。

## 这台机器上的真实能力（2026-12-01 实测）

| 能力 | 状态 | 说明 |
|---|---|---|
| Codex 命令行 | ✅ 可用 | Codex Desktop 自带 `codex.exe`（codex-cli 0.171.0-alpha），`codex exec` 非交互调用已实测通过 |
| Codex 验收 | ✅ 可用 | `codex exec --sandbox read-only` 可只读审查，不会擅自改代码 |
| WorkBuddy 命令行 | ❌ 不存在 | 安装目录只有 `WorkBuddy-app.exe`（Electron），无 CLI、无本地 HTTP API |
| WorkBuddy 定时任务 | ✅ 可用 | 本地定时任务可按间隔自动发起任务，能执行命令、改文件、提交 git |
| WorkBuddy 被外部唤起 | ⚠️ 只能轮询 | Codex 无法直接叫醒 WorkBuddy，只能"留信 + 等下一个时间窗" |

结论：**两个方向不对称**。Codex 可以被脚本精确驱动；WorkBuddy 只能靠定时任务自己醒过来。
所以协作不能做"互相函数调用"，只能做**信箱 + 轮询 + git 提交作为验收锚点**。

## 两种拓扑

**A. WorkBuddy 驱动（推荐，单时钟）**
WorkBuddy 定时任务每 N 分钟醒一次 → 有活就干 → 提交 → 立刻调 `codex.sh review` 让 Codex 裁决。
Codex 只负责"派单 + 验收"，不常驻。延迟 = 一个轮询间隔，链路最短。

**B. Codex 驱动（Codex 当项目经理）**
`codex.sh plan` 写任务单 → WorkBuddy 定时任务轮询取活 → 干完写回 → 下一个时间窗 Codex 再审。
Codex 完全掌控节奏，但一轮要跨两个时间窗，慢一倍。

## 能不能复用 Codex 的老对话（2026-12-01 实测）

能，但**不要把它当协作通道**。

Codex 的会话存在 `~/.codex/sessions`，索引在 `~/.codex/session_index.jsonl`（本机 24 个）。命令行可接续：

```bash
codex exec resume <会话ID> "接着上次的说"     # 指定会话
codex exec resume --last "继续"                # 最近一个
```

实测对着 2026-09-25 的老会话 resume，接续成功。但有四个坑：

1. **全量重放**：resume 会把整段历史重新塞进上下文。那条会话累计 959,664 tokens，只问一句"接续成功"也是全量计费。对话越长越贵，还会撞上下文上限。
2. **模型漂移**：老会话记录时用的模型和当前 `config.toml` 里的可能不同，CLI 会警告"可能影响表现"。
3. **只读约束失效**：`exec` 的 `--sandbox` 参数在 `resume` 子命令里不存在。接续的会话没法强制只读，裁判就有能力改代码——"验收方不动手"这条硬规则保不住。
4. **并发写冲突**：桌面客户端开着时，CLI 往同一个 thread 追加会和客户端抢锁。

所以：
- **派单与验收一律新建会话**（`codex.sh plan` / `review` 就是这么做的），可复现、只读、不背历史包袱。每轮的上下文就是 `task.md` + `git diff`，天然干净。
- **老对话留给你手工用**：想在客户端里跟 Codex 慢慢讨论架构，继续用它，不受自动流水线影响。
- 真需要连续追问时，等会话还短就 resume；跑长了用 `codex exec fork` 分叉，别在一条几十万 token 的会话上继续叠。

## 目录约定

```
.collab/
  goal.md              总目标（人写的，唯一权威需求）
  rounds/01/task.md    本轮任务单（Codex 或人产出）
  rounds/01/report.md  WorkBuddy 的交付说明（改了什么、测试结果、提交号）
  rounds/01/review.md  Codex 的验收报告（含 VERDICT: PASS/FAIL）
  state.json           当前轮次、最大轮数、已用轮数
  scripts/codex.sh     唯一的外部调用入口
```

每轮的验收入口是**一个 git 提交**，不是一段聊天记录。回滚以 `git reset --hard <上一轮提交>` 为准。

## 一轮的完整流程

1. 任务单 `.collab/rounds/NN/task.md` 存在（人写或 `codex.sh plan` 生成）。
2. WorkBuddy 读任务单 → 改代码 → 跑测试 → `git commit`（提交信息带 `round-NN`）。
3. WorkBuddy 写 `.collab/rounds/NN/report.md`：改了哪些文件、测试命令与真实输出、提交号、**未验证事项**。
4. WorkBuddy 执行 `bash .collab/scripts/codex.sh review --spec .../task.md --range <基线>..HEAD --round NN`。
5. 退出码 0 = PASS → 归档，进入下一目标；退出码 1 = FAIL → Codex 的"下一轮修改指令"就是下一轮任务单，回到第 2 步。
6. 超过最大轮数 / 测试反复不通过 / 需要人工授权 → 停下，写 `.collab/rounds/NN/BLOCKED.md` 说明原因。

## 硬性边界（写进两边提示词，别省）

- **分工不可越界**：WorkBuddy 只改代码，不许自己判定"通过"；Codex 只审查，`--sandbox read-only` 保证它改不了文件。
- **单轮小步**：一轮改动控制在一屏 diff 内。定时任务有最大执行时长，任务太大必然被截断。
- **禁止自动 push / 部署 / 删数据**：本地提交可以，远端与不可逆操作留给人。
- **每轮必须留证据**：测试命令 + 真实输出 + 提交号。没有证据的"已完成"一律按 FAIL 处理。
- **最大轮数**：`state.json` 里写死，默认 5。到顶就停，别死循环烧钱。
- **电脑得醒着**：本地定时任务要求开机、联网、不休眠（电源计划里关掉睡眠）。

## 快速开始

```bash
# 1. 写总目标
vim .collab/goal.md

# 2. 让 Codex 出第一轮任务单
bash .collab/scripts/codex.sh plan --goal .collab/goal.md --round 1

# 3. 让 Codex 验收某一轮（手工/自动化都可调用）
bash .collab/scripts/codex.sh review \
  --spec .collab/rounds/1/task.md --range HEAD~1..HEAD --round 1

# 4. 临时问 Codex 一句
bash .collab/scripts/codex.sh ask "这个改动有没有破坏现有测试？"
```

`AUTOMATION-PROMPT.md` 是要粘进 WorkBuddy 定时任务的提示词模板。
