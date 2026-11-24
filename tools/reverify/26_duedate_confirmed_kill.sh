#!/bin/bash
#
# 路径②：改日期 / 时间，改成功的那一刻强杀（V2.9.1 补测）
# ---------------------------------------------------------------------------
# ## 上一轮为什么记成"未完成"
#
# 当时的结论是「详情页的时间选择是 Material 表盘控件，uiautomator 树里只有
# 一整块节点、点不出确定的新值」。**这个结论是错的**——重新 dump 之后发现，
# 日期选择器里每一天都是独立节点，content-desc 形如
#
#     24, Tuesday, November 24, 2026, Today
#
# 底部也有独立的「取消 / 确定」。也就是说这条路径完全可以自动化，
# 上一轮是没 dump 到那一层就下了结论。
#
# ## 判定链
#
# 1. 清单页「已逾期 · 2」= 基准（种子里的「班会」截止在昨天，算逾期）；
# 2. 进详情 → 编辑安排 → 点日期入口 → 日期选择器里选**明天** → 确定；
# 3. 面板上的日期变成「明天 16:00」——**界面已确认**；
# 4. 点「保存修改」→ 详情页显示「时间 明天 16:00」——**保存已确认**；
# 5. 此刻强杀；
# 6. 重启后核对两件事：
#    A. 清单页「已逾期」变成 1（那条不再逾期，是**持续可见的状态差异**）；
#    B. 往下滚动能找到「明天 16:00」（日期真的落库了，不是只改了内存）。
#
# 只满足一半、或任何一步读不到界面，一律 lost / setup_fail / unobserved，
# 未观察与准备失败都不计入通过。
#
# 用法：./26_duedate_confirmed_kill.sh <trials> [outdir] [start]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir] [start]}"
OUTDIR="${2:-$HERE/results_r1/v3}"
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_duedate.tsv"

# 进详情页：清单页第一张卡片就是「班会」（种子里的逾期项）。
open_detail() {
  open_list >/dev/null
  tap_label '班会' 1 || return 1
  sleep 1.8
  return 0
}

# `pm clear` 之后应用要重建数据库、重灌种子，首次启动比平时慢得多；
# open_list 里那一次 sleep 不够，读出来是 -1。这里重试到界面真的画出来。
open_list_ready() {
  local total="-1"
  for _try in 1 2 3; do
    total="$(open_list)"
    if [ "$total" != "-1" ]; then
      echo "$total"
      return 0
    fi
    sleep 1.8
  done
  echo "-1"
}

# 分组头「已逾期／已过期 · 2」同样要等它画出来再读。
#
# 注意文案是「已逾期／已过期」（带全角斜杠），不是「已逾期」——
# 上一版按「已逾期 · 」去匹配，永远读不到，于是整条路径被记成准备失败。
# 两种写法都试，防止以后文案再变。
read_overdue() {
  local n="-1"
  for _try in 1 2 3 4; do
    n="$(num_of '已逾期／已过期 · (\d+)')"
    [ "$n" = "-1" ] && n="$(num_of '已逾期 · (\d+)')"
    if [ "$n" != "-1" ]; then
      echo "$n"
      return 0
    fi
    sleep 0.8
  done
  echo "-1"
}

# 起始轮次：脚本按批次跑（单次调用超过 10 分钟会被工具杀掉），
# 但 tsv 里的 trial 列必须是**连续**的 1..N，否则重复编号会让
# 事后核对分不清"跑了几次"和"同一次跑了两遍"。
START="${3:-1}"
LAST=$((START + TRIALS - 1))
for i in $(seq "$START" "$LAST"); do
  # 每轮回到种子状态，基准「已逾期 · 2」才稳定。
  dev pm clear "$PKG" >/dev/null 2>&1

  TOTAL="$(open_list_ready)"
  if [ "$TOTAL" = "-1" ]; then
    push_tsv "$TSV" duedate "$i" "-1" "-1" "-1" setup_fail
    echo "[duedate #$i] 打不开清单页"
    continue
  fi

  OVER_BEFORE="$(read_overdue)"
  if [ "$OVER_BEFORE" = "-1" ]; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL" "-1" "-1" setup_fail
    echo "[duedate #$i] 读不到「已逾期」分组计数"
    continue
  fi

  if ! open_detail; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|逾期$OVER_BEFORE" "-1" "-1" setup_fail
    echo "[duedate #$i] 进不了「班会」详情"
    continue
  fi

  if ! tap_label '编辑安排' 1; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|逾期$OVER_BEFORE" "-1" "-1" setup_fail
    echo "[duedate #$i] 点不到「编辑安排」"
    continue
  fi
  sleep 1.6

  # 面板上的日期入口文案，形如「11月22日 周日 16:00」。
  # 动态取而不是写死：种子日期是相对「今天」算的，跨天就变。
  ORIG="$(dump | python "$HERE/ui_num.py" '(\d+月\d+日 周. \d+:\d+)')"
  if [ "$ORIG" = "-1" ]; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|逾期$OVER_BEFORE" "-1" "-1" setup_fail
    echo "[duedate #$i] 读不到面板上的原日期"
    continue
  fi

  if ! tap_label "$ORIG" 1; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "-1" "-1" setup_fail
    echo "[duedate #$i] 点不到日期入口"
    continue
  fi
  sleep 1.4

  # 日期选择器里选「明天」。格子的 content-desc 是「25, Wednesday, ...」，
  # 所以用「日, 英文星期」当前缀匹配，不会误点到别的日子。
  DAY="$(date -d '+1 day' +%-d)"
  WD="$(date -d '+1 day' +%A)"
  if ! tap_label "$DAY, $WD" 1; then
    tap_label '取消' 1 >/dev/null 2>&1
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "-1" "-1" setup_fail
    echo "[duedate #$i] 日期格里点不到「$DAY, $WD」"
    continue
  fi
  sleep 0.9

  if ! tap_label '确定' 1; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "-1" "-1" setup_fail
    echo "[duedate #$i] 点不到日期选择器的「确定」"
    continue
  fi
  sleep 1.5

  # 界面确认之一：面板上的日期已经变成「明天 16:00」。
  if [ "$(has_label '明天 16:00')" = "0" ]; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "面板未见新日期" "-1" unobserved
    echo "[duedate #$i] 选完日期后面板没变成「明天 16:00」"
    continue
  fi

  if ! tap_label '保存修改' 1; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "面板已确认" "-1" setup_fail
    echo "[duedate #$i] 点不到「保存修改」"
    continue
  fi
  sleep 2.2

  # 界面确认之二：详情页显示新的时间，说明这次改动已经生效。
  if [ "$(has_label '明天 16:00')" = "0" ]; then
    push_tsv "$TSV" duedate "$i" "共$TOTAL|原日期$ORIG" "面板已确认，详情页未更新" "-1" unobserved
    echo "[duedate #$i] 保存后详情页没显示新时间"
    continue
  fi

  # ---- 界面已确认保存成功，此刻强杀 ----
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.4

  open_list_ready >/dev/null
  OVER_AFTER="$(read_overdue)"

  # 往下滚找卡片上的新日期（它在「即将到期」组，首屏之下）。
  FOUND=0
  for _k in $(seq 1 4); do
    if [ "$(has_label '明天 16:00')" != "0" ]; then FOUND=1; break; fi
    swipe 540 1900 540 900 300
    sleep 0.7
  done

  RESULT="lost"
  if [ "$FOUND" = "1" ] && [ "$OVER_AFTER" = "$((OVER_BEFORE - 1))" ]; then
    RESULT="persisted"
  fi

  push_tsv "$TSV" duedate "$i" \
    "共$TOTAL|逾期$OVER_BEFORE|$ORIG" \
    "面板明天+详情明天" \
    "逾期$OVER_AFTER/滚动命中$FOUND" \
    "$RESULT"
  echo "[duedate #$i] 原 $ORIG（逾期 $OVER_BEFORE）→ 明天 16:00；重启后 逾期=$OVER_AFTER 命中=$FOUND  $RESULT"
done

echo "=== duedate 完成 ==="
summarize "$TSV"
