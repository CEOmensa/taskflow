#!/bin/bash
#
# 永久删除的「界面确认后强杀」测试（V2.8.1 R1，高危路径）
# ---------------------------------------------------------------------------
# 为什么单独测这条：
#   永久删除是唯一「丢了不可恢复」的操作。勾选丢了能再勾一次，
#   永久删除丢了用户看到的是「删了但还在」或「确认了但数据没走」。
#
# 完整链路（全部实测确认过，坐标基于 1080×2400）：
#   消息页删一条消息 → 进回收站（1 条）→ 点卡片 → 详情里点「永久删除」
#   → 二次确认弹「永久删除这条消息？」→ 点「永久删除」→ 页面变「回收站是空的」
#
# 判定：
#   persisted  = 界面已显示「回收站是空的」→ 强杀 → 重启后仍是空的
#   lost       = 界面已显示「回收站是空的」→ 强杀 → 重启后那条又回来了
#   unobserved = 界面始终没变成空的（操作未完成，不计丢失）
#
# 用法：./22_purge_confirmed_kill.sh [trials] [outdir]
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'

ADB="${ADB:-/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe}"
PKG=cn.edu.cumt.taskflow
ACT="$PKG/.MainActivity"
HERE="$(cd "$(dirname "$0")" && pwd -W)"
UI="$HERE/.ui_purge.xml"

TRIALS="${1:-20}"
OUTDIR="${2:-$HERE/results_r1}"
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_purge.tsv"
if [ ! -f "$TSV" ]; then
  printf "op\ttrial\trecycle_before\tshown_empty\tafter_restart\tresult\n" > "$TSV"
fi

dumpui() {
  # 必须先删旧文件：dump 失败时 cat 会读到上一轮的 xml，导致断言基于过期界面。
  local k
  for k in 1 2 3; do
    "$ADB" shell rm -f /sdcard/ui.xml >/dev/null 2>&1
    "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    if "$ADB" shell "ls /sdcard/ui.xml" >/dev/null 2>&1; then
      "$ADB" exec-out cat /sdcard/ui.xml > "$UI" 2>/dev/null
      return 0
    fi
    sleep 0.6
  done
  return 1
}

texts() { python "$HERE/ui_texts.py" "$UI" 2>/dev/null; }

# 按精确文本找第一个（y 最小）可点元素中心坐标，输出 "x y"
find_first() {
  texts | awk -F'\t' -v t="$1" '$5==t{print $1" "$2}' | sort -k2 -n | head -1
}
# 按精确文本找最后一个（y 最大）
find_last() {
  texts | awk -F'\t' -v t="$1" '$5==t{print $1" "$2}' | sort -k2 -n | tail -1
}

restart_app() {
  "$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.6
  "$ADB" shell am start -n "$ACT" >/dev/null 2>&1
  sleep 2.6
}

# 在消息页删一条消息，让它进回收站
make_recycle() {
  local try xy cy
  # 整个链路重试两次：点「删除」后弹窗有可能没出来（动画/命中偏差），
  # 这时绝不能算成功——必须先看到「删除这条消息？」再点确认。
  for try in 1 2; do
    "$ADB" shell input tap 135 2253 >/dev/null 2>&1   # 工作台
    sleep 1.5
    "$ADB" shell input tap 863 201 >/dev/null 2>&1    # 消息子标签
    sleep 1.6
    dumpui || continue
    xy="$(find_first '删除')"                          # 列表卡片上的「删除」
    [ -z "$xy" ] && continue
    "$ADB" shell input tap $xy >/dev/null 2>&1
    sleep 2.0
    dumpui || continue
    # 弹窗必须真的出现，否则说明刚才点空了
    texts | grep -qF '删除这条消息？' || continue
    # 弹窗出现后列表按钮已从节点树移除，但仍以「取消」为锚点取同行按钮，最稳。
    cy="$(find_first '取消' | awk '{print $2}')"
    if [ -n "$cy" ]; then
      xy="$(texts | awk -F'\t' -v cy="$cy" '$5=="删除" && $2>cy-80 && $2<cy+80 {print $1" "$2}' | head -1)"
    else
      xy="$(find_first '删除')"
    fi
    [ -z "$xy" ] && continue
    "$ADB" shell input tap $xy >/dev/null 2>&1
    sleep 1.8
    return 0
  done
  return 1
}

# 进回收站页；顺带把「N 条」读出来返回（放全局 RECYCLE_N）
open_recycle() {
  RECYCLE_N=""
  "$ADB" shell input tap 945 2253 >/dev/null 2>&1   # 我的
  sleep 1.3
  local k xy line
  for k in 1 2 3 4; do
    dumpui || return 1
    line="$(texts | awk -F'\t' '$5 ~ /^回收站，/{print $1" "$2" "$5}' | head -1)"
    if [ -n "$line" ]; then
      xy="$(echo "$line" | awk '{print $1" "$2}')"
      RECYCLE_N="$(echo "$line" | sed 's/.*回收站，\([0-9]*\) 条.*/\1/' | tr -dc '0-9')"
      "$ADB" shell input tap $xy >/dev/null 2>&1
      sleep 1.6
      return 0
    fi
    "$ADB" shell input swipe 540 1500 540 900 300 >/dev/null 2>&1
    sleep 1.0
  done
  return 1
}

# 当前回收站页是否显示「回收站是空的」
is_empty() {
  dumpui || return 1
  texts | grep -qF '回收站是空的'
}

for i in $(seq 1 "$TRIALS"); do
  if [ $(( (i - 1) % 5 )) -eq 0 ]; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1
  fi

  restart_app
  if ! make_recycle; then
    printf "purge\t%s\t-1\t-1\t-1\tmake_recycle_fail\n" "$i" >> "$TSV"
    echo "[purge #$i] 造回收站数据失败，跳过"
    continue
  fi

  if ! open_recycle; then
    printf "purge\t%s\t-1\t-1\t-1\topen_recycle_fail\n" "$i" >> "$TSV"
    echo "[purge #$i] 打不开回收站，跳过"
    continue
  fi

  # 关键校验：回收站必须真的有数据，否则「本来就是空的」会被误判成「删成功了」。
  case "${RECYCLE_N:-}" in
    ''|0)
      printf "purge\t%s\t%s\t-1\t-1\tsetup_fail\n" "$i" "${RECYCLE_N:-none}" >> "$TSV"
      echo "[purge #$i] 造数据失败：回收站为 ${RECYCLE_N:-未知} 条，本轮无效"
      continue
      ;;
  esac

  # 存快照：后面重启会重新读回收站，把 RECYCLE_N 覆盖成 0。
  BEFORE_N="$RECYCLE_N"

  # 回收站应该正好 1 条：卡片在标题下方第一个位置
  dumpui
  CARD="$(find_first '永久删除')"   # 占位：卡片本身用固定坐标兜底
  "$ADB" shell input tap 540 506 >/dev/null 2>&1   # 第一张回收站卡片
  sleep 1.8

  # 详情弹层里的「永久删除」（y 最大，靠近底部）
  dumpui
  xy="$(find_last '永久删除')"
  if [ -z "$xy" ]; then
    printf "purge\t%s\t%s\t-1\t-1\tno_detail_btn\n" "$i" "$BEFORE_N" >> "$TSV"
    echo "[purge #$i] 详情里没找到永久删除按钮，跳过"
    continue
  fi
  "$ADB" shell input tap $xy >/dev/null 2>&1
  sleep 1.6

  # 二次确认弹窗里的「永久删除」
  dumpui
  xy="$(find_first '永久删除')"
  if [ -z "$xy" ]; then
    printf "purge\t%s\t%s\t-1\t-1\tno_confirm_btn\n" "$i" "$BEFORE_N" >> "$TSV"
    echo "[purge #$i] 二次确认框没出来，跳过"
    continue
  fi
  "$ADB" shell input tap $xy >/dev/null 2>&1

  # ---- 界面断言：必须看到「回收站是空的」才算界面已显示成功 ----
  SEEN=0
  for _k in 1 2 3 4; do
    sleep 0.15
    if is_empty; then SEEN=1; break; fi
  done

  if [ "$SEEN" = "0" ]; then
    printf "purge\t%s\t%s\t0\t-1\tunobserved\n" "$i" "$BEFORE_N" >> "$TSV"
    echo "[purge #$i] 回收站 $BEFORE_N 条 → 界面未变空（操作未完成，不计丢失）"
    continue
  fi

  # ---- 界面已确认，立即强杀 ----
  "$ADB" shell am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.5
  restart_app
  if open_recycle && is_empty; then
    AFTER="empty"; RESULT="persisted"
  else
    AFTER="still_there"; RESULT="lost"
  fi
  printf "purge\t%s\t%s\t1\t%s\t%s\n" "$i" "$BEFORE_N" "$AFTER" "$RESULT" >> "$TSV"
  echo "[purge #$i] 回收站 $BEFORE_N 条 → 界面已空 → 杀后 $AFTER  $RESULT"
done

echo "=== purge 完成 ==="
awk -F'\t' 'NR>1{
  if($6=="persisted") p++;
  else if($6=="lost") l++;
  else if($6=="unobserved") u++;
  else o++;
} END{printf "确认后保留 %d，确认后丢失 %d，未观察到 %d，其他 %d\n", p, l, u, o}' "$TSV"
