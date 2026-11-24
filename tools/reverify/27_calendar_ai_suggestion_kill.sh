#!/bin/bash
#
# 日历路径：确认一条 **AI 建议**，确认成功的那一刻强杀（V2.9.1 补测）
# ---------------------------------------------------------------------------
# ## 改名说明（2026-11-24，验收方指出）
#
# 这个脚本原来叫 `27_aitakeover_confirmed_kill.sh`，结果被记成了
# 「AI 接管路径已通过」。**记错了**：它打开的是**日历**里的「高数第 4 章
# 复习」，数据来自 `CalendarSeedData`，整条链路没有经过消息。
#
# 用户要求的「AI 接管」是从**消息**出发、由接管功能生成或确认安排，
# 那是另外两条脚本（`28_msg_ai_auto_kill.sh` 全自动、
# `29_msg_ai_confirm_kill.sh` 先确认）。这里能证明的只有：
# **日历里已有的 AI 建议，确认之后强杀不会丢**。
#
# 所以脚本与结果文件一并改名，记录也改称「日历 AI 建议确认」。
#
# ## 上一轮为什么记成"未完成"
#
# 当时的理由是「入口在日历页的建议卡（虚线事件），其位置随日期布局变化」。
# 位置确实会变，但**可以靠文案找**：种子里有两条未确认的 AI 建议，
# 其中「高数第 4 章复习」（今天 20:00–21:30）在日视图里滚一次就能看到。
# 所以这条路径也能自动化，上一轮是没试到底就下了结论。
#
# ## 判定链
#
# 1. 清单「共 N 项」= BT（基准）；
# 2. 日历 → 日视图 → 滚动找到「高数第 4 章复习」→ 点开面板；
# 3. 面板上有「AI 建议 · 待确认」——**先确认它确实是一条未确认的建议**，
#    否则"确认加入"可能是在确认别的东西；
# 4. 点「确认加入」（按钮是第二个同名节点，第一个是说明文案里的那两个字）；
# 5. 面板关闭 + 日历上出现该时间块——**界面已确认**；
# 6. 此刻强杀；
# 7. 重启后核对：清单「共 N 项」= BT + 1，且能找到「高数第 4 章复习」。
#
# 用法：./27_calendar_ai_suggestion_kill.sh <trials> [outdir] [start]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir] [start]}"
OUTDIR="${2:-$HERE/results_r1/v3}"
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_calendar_ai_suggestion.tsv"

AI_TITLE='高数第 4 章复习'

open_list_ready() {
  # `pm clear` 后应用要重建数据库、重灌种子，首次启动明显更慢。
  # 上一版写死 sleep 4.5 秒 —— 实测那一刻还停在「工作台」首屏，
  # 「清单」Tab 根本没渲染出来，于是 tap 落空、读到 -1。
  # 改成等文案出现，比猜秒数可靠。
  dev am start -S -n "$ACT" >/dev/null 2>&1
  wait_label '清单' 12 0.5 || true
  sleep 1.0
  tap_label '清单' 1 >/dev/null 2>&1
  sleep 1.6
  local total="-1"
  for _try in 1 2 3; do
    total="$(num_of '共\s*(\d+)\s*项')"
    if [ "$total" != "-1" ]; then
      echo "$total"
      return 0
    fi
    tap_label '清单' 1 >/dev/null 2>&1
    sleep 1.5
  done
  echo "-1"
}

# 日历 → 日视图 → 滚动找到 AI 建议块。
# 建议块在 20:00，日视图默认从 06:00 开始画，必须往下滚才看得到。
#
# 用「06:00」当"确实在日视图"的标志：月视图里没有时间刻度，
# 切失败时在这里立刻重试，而不是拿着月视图白滚六次。
open_ai_suggestion() {
  local on_day=0 t1 t2 tick
  for _try in 1 2 3; do
    tap_label '日历' 1 >/dev/null 2>&1 || echo "  [diag] 第$_try轮点不到「日历」"
    sleep 2.4
    t1="$(has_label '日视图')"
    tap_label '日视图' 1 >/dev/null 2>&1 || echo "  [diag] 第$_try轮点不到「日视图」(可见=$t1)"
    sleep 2.4
    tick="$(has_label '06:00')"
    echo "  [diag] 第$_try轮 日视图可见=$t1 06:00=$tick"
    if [ "$tick" != "0" ]; then
      on_day=1
      break
    fi
  done
  [ "$on_day" = "0" ] && return 1
  echo "  [diag] 已在日视图"

  local hit=0
  for _k in $(seq 1 8); do
    hit="$(has_label "$AI_TITLE")"
    echo "  [diag] 滚动第 $_k 次前命中=$hit"
    [ "$hit" != "0" ] && break
    swipe 540 1600 540 700 300
    sleep 0.9
  done
  [ "$hit" = "0" ] && return 1
  tap_label "$AI_TITLE" 1 || return 1
  sleep 2.0
  return 0
}

# 起始轮次：脚本按批次跑（单次调用超过 10 分钟会被工具杀掉），
# 但 tsv 里的 trial 列必须是**连续**的 1..N，否则 5 行会变成 1,1,2,1,2，
# 事后谁都说不清到底跑了几次。
START="${3:-1}"
LAST=$((START + TRIALS - 1))
for i in $(seq "$START" "$LAST"); do
  dev pm clear "$PKG" >/dev/null 2>&1

  BT="$(open_list_ready)"
  if [ "$BT" = "-1" ]; then
    push_tsv "$TSV" calendar_ai_suggestion "$i" "-1" "-1" "-1" setup_fail
    echo "[calendar #$i] 打不开清单页"
    continue
  fi

  if ! open_ai_suggestion; then
    push_tsv "$TSV" calendar_ai_suggestion "$i" "共$BT" "-1" "-1" setup_fail
    echo "[calendar #$i] 日视图里找不到 AI 建议块"
    continue
  fi

  # 身份前置：面板上必须明确写着「AI 建议 · 待确认」。
  # 少了这一步，可能是在确认一条早就生效的安排，测的就不是这条路了。
  if [ "$(has_label 'AI 建议 · 待确认')" = "0" ]; then
    push_tsv "$TSV" calendar_ai_suggestion "$i" "共$BT" "面板无待确认标记" "-1" setup_fail
    echo "[calendar #$i] 面板上没有「AI 建议 · 待确认」"
    continue
  fi

  # 「确认加入」在树里出现两次：说明长文「确认加入后它会出现在…」里的四个字，
  # 和底部真正的按钮。前者不可点。tap_label 现在优先在可点节点里找，
  # 所以索引 1 命中的就是按钮本身 —— 上一版靠"第二个同名节点"绕，
  # 一旦文案改一个字就会错位。
  if ! tap_label '确认加入' 1; then
    push_tsv "$TSV" calendar_ai_suggestion "$i" "共$BT" "待确认已识别" "-1" setup_fail
    echo "[calendar #$i] 点不到「确认加入」"
    continue
  fi
  sleep 2.0

  # 界面确认：面板关了，且这条建议以正式安排的形态出现在日历上。
  if [ "$(has_label 'AI 建议 · 待确认')" != "0" ] \
     || [ "$(has_label "$AI_TITLE")" = "0" ]; then
    push_tsv "$TSV" calendar_ai_suggestion "$i" "共$BT" "点了确认加入但界面未变" "-1" unobserved
    echo "[calendar #$i] 点完「确认加入」界面没有变化"
    continue
  fi

  # ---- 界面已确认成功，此刻强杀 ----
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.4

  AT="$(open_list_ready)"
  FOUND=0
  for _k in $(seq 1 4); do
    if [ "$(has_label "$AI_TITLE")" != "0" ]; then FOUND=1; break; fi
    swipe 540 1900 540 900 300
    sleep 0.7
  done

  RESULT="lost"
  if [ "$AT" = "$((BT + 1))" ] && [ "$FOUND" = "1" ]; then
    RESULT="persisted"
  fi

  push_tsv "$TSV" calendar_ai_suggestion "$i" \
    "共$BT|建议待确认" \
    "面板关闭且日历出现该块" \
    "共$AT/命中$FOUND" \
    "$RESULT"
  echo "[calendar #$i] 清单 $BT → $AT；重启后能翻到「$AI_TITLE」=$FOUND  $RESULT"
done

echo "=== 日历 AI 建议确认 完成 ==="
summarize "$TSV"
