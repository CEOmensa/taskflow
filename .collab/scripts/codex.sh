#!/usr/bin/env bash
# Codex 侧调用封装：把 Codex CLI 当成可脚本化的"派单员"和"验收官"。
# 用法：
#   ./codex.sh plan   --goal .collab/goal.md --round 1        # 产出一轮任务单
#   ./codex.sh review --spec .collab/rounds/01/task.md \
#                     --range HEAD~1..HEAD --round 1          # 独立验收并给出裁决
#   ./codex.sh ask    "随便问一句"                            # 临时提问
#
# 依赖：本机已安装 Codex Desktop（自带 codex.exe），且 ~/.codex 已登录。

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROUNDS_DIR="$PROJECT_ROOT/.collab/rounds"

find_codex() {
  if [[ -n "${CODEX_EXE:-}" && -x "${CODEX_EXE}" ]]; then
    printf '%s' "$CODEX_EXE"; return
  fi
  local found=""
  # WindowsApps 目录不可列举，但已安装包的绝对路径可直接访问：
  # 先从 Codex 自己的配置里取它记录的 CLI 路径
  if [[ -f "$HOME/.codex/config.toml" ]]; then
    found="$(grep -o "CODEX_CLI_PATH = '[^']*'" "$HOME/.codex/config.toml" 2>/dev/null \
             | head -1 | sed "s/.*= '//; s/'$//" | sed 's|\\|/|g; s|^C:|/c|' || true)"
    [[ -x "$found" ]] || found=""
  fi
  # 再退回从命令行 / Appx 包里找
  if [[ -z "$found" ]]; then
    found="$(command -v codex.exe 2>/dev/null || command -v codex 2>/dev/null || true)"
  fi
  if [[ -z "$found" ]] && command -v powershell.exe >/dev/null 2>&1; then
    local loc
    loc="$(powershell.exe -NoProfile -Command "(Get-AppxPackage OpenAI.Codex).InstallLocation" 2>/dev/null | tr -d '\r')"
    if [[ -n "$loc" ]]; then
      loc="/c${loc#C:}/app/resources/codex.exe"
      [[ -x "$loc" ]] && found="$loc"
    fi
  fi
  [[ -n "$found" ]] || { echo "找不到 codex 可执行文件，请设置 CODEX_EXE 环境变量" >&2; exit 127; }
  printf '%s' "$found"
}

CODEX="$(find_codex)"

# 统一的运行封装：read-only 沙箱，保证 Codex 不会擅自改代码
run_codex() {
  local prompt="$1" out_file="$2" sandbox="${3:-read-only}"
  mkdir -p "$(dirname "$out_file")"
  "$CODEX" exec \
    --sandbox "$sandbox" \
    --skip-git-repo-check \
    --color never \
    -C "$PROJECT_ROOT" \
    -o "$out_file" \
    "$prompt" 2> >(grep -v "unrecognized configuration setting" >&2 || true)
}

cmd="${1:-}"; shift || true

case "$cmd" in
  ask)
    out="$ROUNDS_DIR/_ask.md"
    run_codex "${1:?需要一段提示词}" "$out"
    cat "$out"
    ;;

  plan)
    goal=""; round="1"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --goal)  goal="$2"; shift 2 ;;
        --round) round="$2"; shift 2 ;;
        *) echo "未知参数 $1" >&2; exit 2 ;;
      esac
    done
    [[ -f "$goal" ]] || { echo "找不到目标文件：$goal" >&2; exit 2; }
    out="$ROUNDS_DIR/$round/task.md"
    prompt="$(cat <<EOF
你是本项目的协调员与验收官。当前工作目录是一个 git 仓库。

【总目标】
$(cat "$goal")

【你这一轮要做的事】
1. 先读仓库现状：git log --oneline -15、git status --short，以及目标相关目录的关键文件。
2. 判断上一轮遗留了什么（如果有 .collab/rounds/*/review.md 就读最近一份）。
3. 产出第 $round 轮任务单，用下面的结构，**直接作为你的最终回复输出**（运行在只读沙箱，不要尝试写文件，外层脚本会把你的最终回复保存成 .collab/rounds/$round/task.md）：

# 第 $round 轮任务单
## 目标（一句话）
## 要改的文件与具体改动
## 不要碰的地方
## 验收标准（可执行、可判定）
## 测试要求（具体命令）

【约束】
- 任务单要小：单轮改动控制在能一次审完的规模，不夹带无关重构。
- 只写任务单，不要自己改业务代码。
- 写完后在最后一行输出：TASK_READY: .collab/rounds/$round/task.md
EOF
)"
    run_codex "$prompt" "$out"
    echo "--- 任务单已生成：$out ---"
    cat "$out"
    ;;

  review)
    spec=""; range=""; round=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --spec)  spec="$2"; shift 2 ;;
        --range) range="$2"; shift 2 ;;
        --round) round="$2"; shift 2 ;;
        *) echo "未知参数 $1" >&2; exit 2 ;;
      esac
    done
    [[ -f "$spec" ]] || { echo "找不到任务单：$spec" >&2; exit 2; }
    [[ -n "$range" ]] || range="HEAD"
    out="$ROUNDS_DIR/${round:-x}/review.md"
    prompt="$(cat <<EOF
你是独立验收官。不要修改任何文件，只做审查与裁决。

【本轮任务单】
$(cat "$spec")

【验收对象】
git 提交范围：$range
请用 git diff $range、git show --stat $range 查看真实改动，必要时读源码上下文。

【审查要求】
1. 逐条对照任务单的"验收标准"，判断是否真的达成（不要相信提交说明，只信代码）。
2. 检查测试是否真的能跑通、是否覆盖了声明的场景；如可执行，实际跑一遍任务单里的测试命令。
3. 找出未验证事项、被掩盖的问题、与任务单不符的改动、越界改动。
4. 结论必须明确，不允许"基本没问题"这类模糊表述。

【输出】
**直接作为最终回复输出下面结构**（运行在只读沙箱，不要尝试写文件，外层脚本会把你的最终回复保存成 .collab/rounds/${round:-x}/review.md）：

# 第 ${round:-x} 轮验收
## 结论
VERDICT: PASS 或 VERDICT: FAIL   （必须原样出现这一行）
## 逐条核对
## 发现的问题（按严重程度排序，每条给出文件:行号）
## 下一轮修改指令（FAIL 时必填，要能直接执行）
## 未验证事项

最后单独一行输出裁决结果，只能是 VERDICT: PASS 或 VERDICT: FAIL。
EOF
)"
    run_codex "$prompt" "$out"
    echo "--- 验收报告：$out ---"
    cat "$out"
    if grep -q "VERDICT: PASS" "$out"; then
      echo "=== 裁决：PASS ==="; exit 0
    else
      echo "=== 裁决：FAIL（或未给出明确裁决） ==="; exit 1
    fi
    ;;

  *)
    sed -n '2,20p' "${BASH_SOURCE[0]}"
    exit 2
    ;;
esac
