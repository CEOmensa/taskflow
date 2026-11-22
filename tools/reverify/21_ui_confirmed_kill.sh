#!/bin/bash
#
# 「界面确认显示成功后强杀」压力测试（V2.8.1 R1，修正版）
# ---------------------------------------------------------------------------
# 为什么要有这个脚本：
#   20_success_kill_stress.sh 的判定只看「前后的总数/完成数」，
#   只要前后相等就记 persisted=0（丢失）。但 write-through 之后，
#   如果 force-stop 发生在**提交完成之前**，界面根本还没显示成功，
#   这时数据没写进去是**正确行为**，不是丢写。
#   20_ 把这种情况误判成了丢写，导致 add 出现约 28% 的假失败。
#
# 本脚本的判定严格按需求原文：
#   「界面显示成功之后立即强杀，仍然 0 丢失」
#   → 强杀之前必须先在 uiautomator 树里看到目标变化；
#   → 看不到就等，等不到就记 unobserved（操作未完成，不计丢失）；
#   → 只有「界面已确认 + 重启后丢失」才算 confirmed_lost。
#
# 用法：
#   ./21_ui_confirmed_kill.sh <toggle|add|delete> <trials> [outdir] [max_poll]
#
# 输出列：
#   op trial before_total before_done seen_total seen_done after_total after_done result
#   result ∈ {persisted, lost, unobserved}
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'

ADB="${ADB:-/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe}"
PKG=cn.edu.cumt.taskflow
ACT="$PKG/.MainActivity"
HERE="$(cd "$(dirname "$0")" && pwd -W)"

OP="${1:?用法: $0 <toggle|add|delete> <trials> [outdir] [max_poll]}"
TRIALS="${2:?缺少 trials}"
OUTDIR="${3:-$HERE/results_r1}"
MAXPOLL="${4:-5}"
mkdir -p "$OUTDIR"

TSV="$OUTDIR/confirmed_${OP}.tsv"
if [ ! -f "$TSV" ]; then
  printf "op\ttrial\tbefore_total\tbefore_done\tseen_total\tseen_done\tafter_total\tafter_done\tresult\n" > "$TSV"
fi

probe() {
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  "$ADB" exec-out cat /sdcard/ui.xml | python "$HERE/ui_probe.py"
}

open_list() {
  "$ADB" shell am start -n "$ACT" >/dev/null 2>&1
  sleep 2.4
  "$ADB" shell input tap 540 201 >/dev/null 2>&1
  sleep 0.8
  local line
  line="$(probe)"
  if [ "$(echo "$line" | awk '{print $7}')" != "list" ]; then
    sleep 1.2
    "$ADB" shell input tap 540 201 >/dev/null 2>&1
    sleep 0.5
    line="$(probe)"
  fi
  echo "$line"
}

# target_met <total> <done> → 判断是否已达到本操作的期望值
target_met() {
  case "$OP" in
    toggle) [ "$2" -gt "$BD" ] 2>/dev/null ;;
    add)    [ "$1" -gt "$BT" ] 2>/dev/null ;;
    delete) [ "$1" -lt "$BT" ] 2>/dev/null ;;
    *) return 1 ;;
  esac
}

for i in $(seq 1 "$TRIALS"); do
  if [ $(( (i - 1) % 10 )) -eq 0 ]; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1
  fi

  before="$(open_list)"
  BT="$(echo "$before" | awk '{print $1}')"
  BD="$(echo "$before" | awk '{print $2}')"
  BX="$(echo "$before" | awk '{print $3}')"
  BY="$(echo "$before" | awk '{print $4}')"
  EX="$(echo "$before" | awk '{print $8}')"
  EY="$(echo "$before" | awk '{print $9}')"

  if [ "$BT" = "-1" ]; then
    printf "%s\t%s\t-1\t-1\t-1\t-1\t-1\t-1\tread_fail\n" "$OP" "$i" >> "$TSV"
    echo "[$OP #$i] 读不到清单页，跳过"
    continue
  fi

  # ---- 执行操作（不带 force-stop）----
  case "$OP" in
    toggle)
      "$ADB" shell input tap "$BX" "$BY" >/dev/null 2>&1
      ;;
    add)
      if [ "$EX" = "-1" ]; then
        printf "%s\t%s\t%s\t%s\t-1\t-1\t-1\t-1\tno_input\n" "$OP" "$i" "$BT" "$BD" >> "$TSV"
        echo "[$OP #$i] 找不到输入框，跳过"; continue
      fi
      "$ADB" shell input tap "$EX" "$EY" >/dev/null 2>&1
      sleep 0.5
      "$ADB" shell "input text 'K$i'; input keyevent 66" >/dev/null 2>&1
      ;;
    delete)
      "$ADB" shell input swipe 900 $((BY - 20)) 180 $((BY - 20)) 300 >/dev/null 2>&1
      sleep 1.0
      p="$(probe)"
      DX="$(echo "$p" | awk '{print $5}')"; DY="$(echo "$p" | awk '{print $6}')"
      if [ "$DX" = "-1" ]; then
        printf "%s\t%s\t%s\t%s\t-1\t-1\t-1\t-1\tno_dialog\n" "$OP" "$i" "$BT" "$BD" >> "$TSV"
        echo "[$OP #$i] 没弹出确认框，跳过"; continue
      fi
      "$ADB" shell input tap "$DX" "$DY" >/dev/null 2>&1
      ;;
  esac

  # ---- 轮询界面，直到看到目标变化（证明界面已经显示成功）----
  SEEN_T=-1; SEEN_D=-1
  for _k in $(seq 1 "$MAXPOLL"); do
    sleep 0.12
    line="$(probe)"
    t="$(echo "$line" | awk '{print $1}')"
    d="$(echo "$line" | awk '{print $2}')"
    [ "$t" = "-1" ] && continue
    if target_met "$t" "$d"; then SEEN_T="$t"; SEEN_D="$d"; break; fi
  done

  if [ "$SEEN_T" = "-1" ]; then
    printf "%s\t%s\t%s\t%s\t-1\t-1\t-1\t-1\tunobserved\n" "$OP" "$i" "$BT" "$BD" >> "$TSV"
    echo "[$OP #$i] 前 $BT/$BD → 界面始终未显示变化（操作未完成，不计丢失）"
    continue
  fi

  # ---- 界面已确认，此刻立即强杀 ----
  "$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.4
  after="$(open_list)"
  AT="$(echo "$after" | awk '{print $1}')"
  AD="$(echo "$after" | awk '{print $2}')"

  result="lost"
  case "$OP" in
    toggle) [ "$AD" -eq $((BD + 1)) ] 2>/dev/null && result="persisted" ;;
    add)    [ "$AT" -eq $((BT + 1)) ] 2>/dev/null && result="persisted" ;;
    delete) [ "$AT" -eq $((BT - 1)) ] 2>/dev/null && result="persisted" ;;
  esac

  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
    "$OP" "$i" "$BT" "$BD" "$SEEN_T" "$SEEN_D" "$AT" "$AD" "$result" >> "$TSV"
  echo "[$OP #$i] 前 $BT/$BD → 界面 $SEEN_T/$SEEN_D → 杀后 $AT/$AD  $result"
done

echo "=== $OP 完成 ==="
awk -F'\t' 'NR>1{
  if($9=="persisted") p++;
  else if($9=="lost") l++;
  else if($9=="unobserved") u++;
  else o++;
} END{printf "确认后保留 %d，确认后丢失 %d，未观察到变化 %d，其他 %d\n", p, l, u, o}' "$TSV"
