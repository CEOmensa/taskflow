#!/bin/bash
#
# 路径③：消息 →「转为清单」，转成功的那一刻强杀（V2.9 R1 补测）
# ---------------------------------------------------------------------------
# 为什么这条是新的风险点：
#   它是**跨实体**写入——一份事务里既改消息的状态（pending → converted），
#   又新建一条安排。如果只有一半落了库，重启后就会出现「消息说已转成清单，
#   清单里却没有」或者反过来的幽灵记录。比单纯丢一条更麻烦：用户会去回收站
#   找，也找不到。
#
# 判定：
#   1. 操作前：清单「共 N 项」= BT，消息页能看到「转为清单」按钮；
#   2. 操作后：出现提示条「已加入清单：「X」」——X 就是新建那条的标题，
#      **身份由此获得**，不靠猜；
#   3. 强杀重启后：清单「共 N 项」= BT+1，且清单里能找到 X。
#
# 用法：./24_message_confirmed_kill.sh <trials> [outdir]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir]}"
OUTDIR="${2:-$HERE/results_r1/v2}"
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_msg2list.tsv"

open_inbox() {
  "$ADB" shell am start -n "$ACT" >/dev/null 2>&1
  sleep 2.4
  if tap_label '工作台' 1; then sleep 0.9; fi
  tap_label '消息' 1
  sleep 1.4
  # 「转为清单」是消息卡片独有的按钮，用它确认真的停在消息页
  has_label '转为清单'
}

for i in $(seq 1 "$TRIALS"); do
  if [ $(( (i - 1) % 10 )) -eq 0 ]; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1
  fi

  BT="$(open_list)"
  if [ "$BT" = "-1" ]; then
    push_tsv "$TSV" msg2list "$i" "-1" "-1" "-1" setup_fail
    echo "[msg2list #$i] 读不到清单页"
    continue
  fi

  N="$(open_inbox)"
  if [ "$N" = "0" ]; then
    push_tsv "$TSV" msg2list "$i" "$BT" "-1" "-1" setup_fail
    echo "[msg2list #$i] 消息页上没有「转为清单」"
    continue
  fi

  # 「待处理 N 条 · 已处理 K 条」里的 N：转换成功后它会减 1，而且**不会消失**，
  # 比只活 2 秒的提示条适合做观测点。
  P0="$(num_of '待处理\s*(\d+)\s*条')"
  if [ "$P0" = "-1" ]; then
    push_tsv "$TSV" msg2list "$i" "$BT" "-1" "-1" setup_fail
    echo "[msg2list #$i] 读不到待处理条数"
    continue
  fi

  if ! tap_label '转为清单' 1; then
    push_tsv "$TSV" msg2list "$i" "$BT" "-1" "-1" setup_fail
    echo "[msg2list #$i] 点不到「转为清单」"
    continue
  fi

  # 中间还有一层「创建安排」面板。它的确认按钮在**面板底部**，而面板内容
  # 一屏放不下（类型、名称、日期、耗时、备注都在上面），按钮要往上滑才露出来。
  #
  # 这里踩过一次坑：面板明明开着，脚本却报"面板没出现"——因为它找的
  # 「创建安排」在视口之外，uiautomator 树里根本没有这个节点。
  CREATE_X=-1; CREATE_Y=-1
  PLAN=""
  sleep 0.9
  for _k in $(seq 1 3); do
    dump > /tmp/rv_sheet_$i.xml
    HIT="$(python "$HERE/ui_find.py" "@创建安排" < /tmp/rv_sheet_$i.xml)"
    CREATE_X="$(echo "$HIT" | awk '{print $1}')"
    CREATE_Y="$(echo "$HIT" | awk '{print $2}')"
    if [ "$CREATE_X" = "-1" ]; then
      "$ADB" shell input swipe 540 1700 540 1050 300 >/dev/null 2>&1
      sleep 0.6
      continue
    fi
    # 顺手把「安排名称」读出来：它就是即将创建的安排的标题，事后拿它核对身份
    PLAN="$(python "$HERE/ui_after.py" '安排名称' < /tmp/rv_sheet_$i.xml)"
    break
  done
  if [ "$CREATE_X" = "-1" ]; then
    push_tsv "$TSV" msg2list "$i" "共$BT" "-1" "-1" setup_fail
    echo "[msg2list #$i] 转换面板没出现，或底部「创建安排」滑不出来"
    continue
  fi
  if [ "$PLAN" = "-1" ]; then
    push_tsv "$TSV" msg2list "$i" "共$BT" "-1" "-1" setup_fail
    echo "[msg2list #$i] 读不到「安排名称」"
    continue
  fi

  # 成功信号：待处理条数真的减了（界面上能看见的、持续存在的状态变化）
  "$ADB" shell input tap "$CREATE_X" "$CREATE_Y" >/dev/null 2>&1
  SEEN=0
  P1="$P0"
  for _k in $(seq 1 4); do
    sleep 0.2
    P1="$(num_of '待处理\s*(\d+)\s*条')"
    if [ "$P1" != "-1" ] && [ "$P1" -lt "$P0" ] 2>/dev/null; then SEEN=1; break; fi
  done
  if [ "$SEEN" != "1" ]; then
    push_tsv "$TSV" msg2list "$i" "共$BT" "-1" "-1" unobserved
    echo "[msg2list #$i] 待处理条数没有变化（界面没说成功）"
    continue
  fi

  # ---- 界面已确认成功，此刻强杀 ----
  AT="$(kill_and_reopen)"
  HAS="$(has_label "$PLAN")"
  # 新建的安排通常没有截止时间，会落在「未设置截止时间」那一组——在首屏之下。
  # 找不到就往列表底下翻：只按首屏判断会把"标题在屏幕外"当成"数据丢了"。
  if [ "$HAS" = "0" ]; then
    for _k in $(seq 1 5); do
      "$ADB" shell input swipe 540 1800 540 700 300 >/dev/null 2>&1
      sleep 0.6
      HAS="$(has_label "$PLAN")"
      [ "$HAS" != "0" ] && break
    done
  fi

  result="lost"
  if [ "$AT" = "$((BT + 1))" ] && [ "$HAS" != "0" ]; then
    result="persisted"
  fi

  push_tsv "$TSV" msg2list "$i" "共$BT/待处理$P0" "待处理$P1+「$PLAN」" "$PLAN@共$AT" "$result"
  echo "[msg2list #$i] 前 共$BT/待处理$P0 → 待处理$P1，标题「$PLAN」→ 杀后 共$AT  $result"
done

echo "=== msg2list 完成 ==="
summarize "$TSV"
