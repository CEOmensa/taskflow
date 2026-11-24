#!/bin/bash
#
# 路径①：删除后**撤销**，撤销成功的那一刻强杀（V2.9 R1 补测）
# ---------------------------------------------------------------------------
# 为什么这条必须单独测：
#   撤销走的是 `restoreRemoved`，和「删除」是两条不同的写路径——它要把一条
#   已经从清单消失的记录**按原样重新插回去**（类型、截止时间、来源、分组位置）。
#   写库失败的后果不是"没删掉"，而是"卡片回来了、库里没有"：重启后又消失，
#   用户会认为撤销按钮是坏的。
#
# 判定（三段都是界面证据，缺一段就不算通过）：
#   1. 操作前：清单「共 N 项」= BT，能定位到第一张卡片，并拍下那一行的全部字段；
#   2. 操作后：点「撤销」之后，**那一行的全部字段**重新出现——不是只比总数；
#   3. 强杀重启后：同一批字段仍在，总数仍为 BT。
#
# 身份从哪来：不靠猜。删除确认弹窗自己会点名「「X」将从清单移除」，
# X 就是被删的那条；再把这一行的字段拍个快照，重启后逐条对。
#
# 用法：./23_undo_confirmed_kill.sh <trials> [outdir]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir]}"
OUTDIR="${2:-$HERE/results_r1/v2}"
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_undo.tsv"

probe() { dump | python "$HERE/ui_probe.py"; }

for i in $(seq 1 "$TRIALS"); do
  if [ $(( (i - 1) % 10 )) -eq 0 ]; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1
  fi

  BT="$(open_list)"
  if [ "$BT" = "-1" ]; then
    push_tsv "$TSV" undo "$i" "-1" "-1" "-1" setup_fail
    echo "[undo #$i] 读不到清单页"
    continue
  fi

  # 第一张卡片的勾选圈 y —— 用它做左滑落点（标题节点在卡片上沿，
  # 从那里划经常划不出确认框，实测如此）
  read -r _ _ _ SY _ _ _ _ _ <<< "$(probe)"
  if [ "$SY" = "-1" ]; then
    push_tsv "$TSV" undo "$i" "共$BT" "-1" "-1" setup_fail
    echo "[undo #$i] 找不到可勾选的卡片"
    continue
  fi

  # 删除前把这一行的字段拍下来（标题 / 类型 / 状态 / 截止时间）
  dump | python "$HERE/ui_band.py" "$SY" 130 > /tmp/rv_undo_before_$i.txt
  if [ ! -s /tmp/rv_undo_before_$i.txt ]; then
    push_tsv "$TSV" undo "$i" "共$BT" "-1" "-1" setup_fail
    echo "[undo #$i] 拍不到卡片字段"
    continue
  fi

  "$ADB" shell input swipe 900 "$SY" 180 "$SY" 300 >/dev/null 2>&1
  sleep 1.0

  # 弹窗起来之后，**一次 dump 同时**读出三件东西：弹窗在不在、被删记录叫什么、
  # 「删除」按钮在哪。分成三次读会白等 5 秒，而删掉之后提示条只活 3 秒——
  # 那 5 秒直接把"撤销"的窗口耗掉了。
  TITLE="-1"
  DEL_X=-1; DEL_Y=-1
  for _k in $(seq 1 4); do
    dump > /tmp/rv_dlg_$i.xml
    if grep -q '删除这条安排' /tmp/rv_dlg_$i.xml; then
      TITLE="$(python "$HERE/ui_num.py" '「(.+)」将从清单移除' < /tmp/rv_dlg_$i.xml)"
      HIT="$(python "$HERE/ui_find.py" "@删除" < /tmp/rv_dlg_$i.xml)"
      DEL_X="$(echo "$HIT" | awk '{print $1}')"
      DEL_Y="$(echo "$HIT" | awk '{print $2}')"
      [ "$TITLE" != "-1" ] && [ "$DEL_X" != "-1" ] && break
    fi
    sleep 0.3
  done

  if [ "$TITLE" = "-1" ] || [ "$DEL_X" = "-1" ]; then
    push_tsv "$TSV" undo "$i" "共$BT" "-1" "-1" setup_fail
    echo "[undo #$i] 左滑没弹出确认框，或读不到被删记录名/删除按钮"
    continue
  fi

  # 固定像素带会捎带隔壁卡片的文案（比如下一张的「标记为已完成」占位），
  # 那种东西本来就会随排序变化，不能算"字段丢了"。只保留**含本条标题**的那一行：
  # 卡片在 uiautomator 里是一个合并节点，标题/类型/状态/截止时间都在同一串里。
  grep -F "$TITLE" /tmp/rv_undo_before_$i.txt > /tmp/rv_undo_row_$i.txt || true
  if [ ! -s /tmp/rv_undo_row_$i.txt ]; then
    push_tsv "$TSV" undo "$i" "共$BT" "-1" "-1" setup_fail
    echo "[undo #$i] 卡片字段快照里没有 $TITLE"
    continue
  fi
  mv /tmp/rv_undo_row_$i.txt /tmp/rv_undo_before_$i.txt

  # 删掉之后提示条只活 3 秒，而一次 uiautomator dump 要 2 秒多——所以
  # 只能 dump 一次就把「已删除 + 撤销」两件事一起读出来。
  #
  # 这里踩过一个坑：最初用"标题从列表里消失"来判删除成功，结果永远判不出来——
  # 因为提示条自己写着「已删除「X」」，X 就在里面。改用应用自己那条
  # 「已删除」文案当信号，反而更准：它就是界面在说"删掉了"。
  DEL_SEEN=0
  UNDO_X=-1; UNDO_Y=-1
  "$ADB" shell input tap "$DEL_X" "$DEL_Y" >/dev/null 2>&1
  for _k in $(seq 1 4); do
    dump > /tmp/rv_undo_dump_$i.xml
    if grep -q '已删除' /tmp/rv_undo_dump_$i.xml; then
      DEL_SEEN=1
      HIT="$(python "$HERE/ui_find.py" "@撤销" < /tmp/rv_undo_dump_$i.xml)"
      UNDO_X="$(echo "$HIT" | awk '{print $1}')"
      UNDO_Y="$(echo "$HIT" | awk '{print $2}')"
      [ "$UNDO_X" != "-1" ] && break
    fi
    sleep 0.15
  done
  if [ "$DEL_SEEN" != "1" ]; then
    push_tsv "$TSV" undo "$i" "$TITLE@共$BT" "-1" "-1" setup_fail
    echo "[undo #$i] 界面没显示「已删除」，删除本身没成功"
    continue
  fi
  if [ "$UNDO_X" = "-1" ]; then
    push_tsv "$TSV" undo "$i" "$TITLE@共$BT" "-1" "-1" unobserved
    echo "[undo #$i] 提示条上没有「撤销」"
    continue
  fi

  # ---- 测量：点「撤销」----
  "$ADB" shell input tap "$UNDO_X" "$UNDO_Y" >/dev/null 2>&1

  # 成功信号：标题回来了
  SEEN=0
  for _k in $(seq 1 8); do
    sleep 0.35
    if [ "$(has_label "$TITLE")" != "0" ]; then SEEN=1; break; fi
  done
  if [ "$SEEN" != "1" ]; then
    push_tsv "$TSV" undo "$i" "$TITLE@共$BT" "-1" "-1" unobserved
    echo "[undo #$i] 撤销后标题没回来（界面始终没显示成功）"
    continue
  fi
  SC="$(num_of '共\s*(\d+)\s*项')"

  # ---- 界面已确认成功，此刻强杀 ----
  AT="$(kill_and_reopen)"

  # 字段级比对：删除前那一行的每一条文案，重启后都必须还在
  MISSING=0
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    if [ "$(has_label "$line")" = "0" ]; then
      MISSING=$((MISSING + 1))
    fi
  done < /tmp/rv_undo_before_$i.txt

  result="lost"
  if [ "$AT" = "$BT" ] && [ "$MISSING" = "0" ]; then
    result="persisted"
  fi

  push_tsv "$TSV" undo "$i" "$TITLE@共$BT" "恢复@共$SC" "共$AT 缺${MISSING}" "$result"
  echo "[undo #$i] 删「$TITLE」→ 撤销后 共$SC → 杀后 共$AT，缺字段 $MISSING  $result"
done

echo "=== undo 完成 ==="
summarize "$TSV"
