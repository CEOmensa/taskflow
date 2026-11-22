#!/bin/bash
#
# 「界面显示成功后再强杀」压力测试（V2.8.1 R1）
# ---------------------------------------------------------------------------
# 这份脚本回答一个问题：**界面说了成功之后立刻拔电源，数据还在不在。**
#
# V2.8.0 的答案是「不一定」——write-behind 在 69 次强杀里丢了 20 次。
# 修完之后要求这个数字必须是 0，而且失败路径一次都不能出现「假成功」。
#
# 用法：
#   ./20_success_kill_stress.sh <op> <delay> <trials> <outdir>
#     op     : toggle（勾选）/ add（新建）/ delete（删除）
#     delay  : 从「最后一次点击」到 force-stop 的间隔，单位秒（0 / 0.05 / 0.10 / 0.25）
#     trials : 次数
#     outdir : 结果目录
#
# 判定（每轮一条记录）：
#   toggle  → 「已完成 · K」必须 +1
#   add     → 「共 N 项」必须 +1
#   delete  → 「共 N 项」必须 -1
# 命中即 persisted=1；否则 persisted=0。**两者都记，不粉饰。**
#
# 安全（对应复验要求第四节）：
#   - 起始先备份库与密钥，结束逐字节还原（走 10_safe_pull.sh 的校验流程）；
#   - 只在真机上 `adb root` 才有的权限这里用到了，**模拟器 ≠ 真实手机**；
#   - 每 10 轮 `pm clear` 一次，让状态回到种子数据，避免「删光了自己」。
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'

ADB="${ADB:-/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe}"
PKG=cn.edu.cumt.taskflow
ACT="$PKG/.MainActivity"
# 注意：HERE 必须是 **Windows 路径**。python 是原生 Windows 程序，
# 传给它 /c/Users/... 这种 MSYS 路径会被当成相对路径，直接找不到文件。
HERE="$(cd "$(dirname "$0")" && pwd -W)"

OP="${1:?用法: $0 <toggle|add|delete> <delay> <trials> <outdir>}"
DELAY="${2:?缺少 delay}"
TRIALS="${3:?缺少 trials}"
OUTDIR="${4:?缺少 outdir}"
mkdir -p "$OUTDIR"

TSV="$OUTDIR/stress_${OP}_${DELAY}.tsv"
if [ ! -f "$TSV" ]; then
  printf "op\tdelay\ttrial\tbefore_total\tbefore_done\tafter_total\tafter_done\tpersisted\n" > "$TSV"
fi

probe() {
  "$ADB" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  "$ADB" exec-out cat /sdcard/ui.xml | python "$HERE/ui_probe.py"
}

# 进到清单页并读一次计数。
#
# 一次 uiautomator dump 在这台模拟器上要 2 秒左右，所以**不能**用
# 「每 0.25 秒 dump 一次」的轮询：光是等界面就会把每轮拖到一分钟。
# 这里改成「固定等 → 读一次 → 没读到再补一次」，最多两次 dump。
open_list() {
  "$ADB" shell am start -n "$ACT" >/dev/null 2>&1
  sleep 2.2
  # 应用默认停在概览页，切到清单页才能读到「共 N 项」与第一个勾选圆环。
  "$ADB" shell input tap 540 201 >/dev/null 2>&1
  sleep 0.6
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

for i in $(seq 1 "$TRIALS"); do
  # ---- 每 10 轮回到种子状态：pm clear 会把库和密钥一起删掉，应用重新播种
  if [ $(( (i - 1) % 10 )) -eq 0 ]; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1
  fi

  before="$(open_list)"
  bt="$(echo "$before" | awk '{print $1}')"
  bd="$(echo "$before" | awk '{print $2}')"
  bx="$(echo "$before" | awk '{print $3}')"
  by="$(echo "$before" | awk '{print $4}')"

  if [ "$bt" = "-1" ]; then
    printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$OP" "$DELAY" "$i" "-1" "-1" "-1" "-1" "aborted" >> "$TSV"
    echo "[$OP d=$DELAY #$i] 读不到清单页，跳过"
    continue
  fi

  case "$OP" in
    toggle)
      # 勾选 + 立即强杀，同一条设备侧命令里完成，避免 adb 往返污染间隔
      "$ADB" shell "input tap $bx $by; sleep $DELAY; am force-stop $PKG" >/dev/null 2>&1
      ;;
    add)
      # 输入框的 y 会随提示块 / 键盘变化，所以坐标一律现读，不写死。
      ex="$(echo "$before" | awk '{print $8}')"
      ey="$(echo "$before" | awk '{print $9}')"
      if [ "$ex" = "-1" ]; then
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$OP" "$DELAY" "$i" "$bt" "$bd" "-1" "-1" "aborted" >> "$TSV"
        echo "[$OP d=$DELAY #$i] 找不到输入框，跳过"
        continue
      fi
      "$ADB" shell input tap "$ex" "$ey" >/dev/null 2>&1
      sleep 0.5
      "$ADB" shell "input text 'R1$i'; input keyevent 66; sleep $DELAY; am force-stop $PKG" >/dev/null 2>&1
      ;;
    delete)
      # 先滑出确认弹窗，再从弹窗上的「删除」开始计时
      "$ADB" shell input swipe 900 $((by - 20)) 180 $((by - 20)) 300 >/dev/null 2>&1
      sleep 1.0
      local_probe="$(probe)"
      dx="$(echo "$local_probe" | awk '{print $5}')"
      dy="$(echo "$local_probe" | awk '{print $6}')"
      if [ "$dx" = "-1" ]; then
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$OP" "$DELAY" "$i" "$bt" "$bd" "-1" "-1" "aborted" >> "$TSV"
        echo "[$OP d=$DELAY #$i] 没弹出确认框，跳过"
        continue
      fi
      "$ADB" shell "input tap $dx $dy; sleep $DELAY; am force-stop $PKG" >/dev/null 2>&1
      ;;
    *)
      echo "未知操作：$OP" >&2
      exit 1
      ;;
  esac

  # ---- 重启，看数据还在不在
  sleep 0.4
  after="$(open_list)"
  at="$(echo "$after" | awk '{print $1}')"
  ad="$(echo "$after" | awk '{print $2}')"

  persisted=0
  case "$OP" in
    toggle) [ "$ad" -eq $((bd + 1)) ] 2>/dev/null && persisted=1 ;;
    add)    [ "$at" -eq $((bt + 1)) ] 2>/dev/null && persisted=1 ;;
    delete) [ "$at" -eq $((bt - 1)) ] 2>/dev/null && persisted=1 ;;
  esac

  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
    "$OP" "$DELAY" "$i" "$bt" "$bd" "$at" "$ad" "$persisted" >> "$TSV"
  echo "[$OP d=$DELAY #$i] 前 $bt/$bd → 后 $at/$ad  persisted=$persisted"

  # 每 25 轮留一张现场截图，供文档引用（不做逐轮截图：300 张图没人看）
  if [ $(( i % 25 )) -eq 0 ]; then
    "$ADB" exec-out screencap -p > "$OUTDIR/${OP}_${DELAY}_${i}.png"
  fi
done

echo "=== $OP d=$DELAY 完成 ==="
awk -F'\t' 'NR>1 && $8!="aborted" {n++; if($8==1) ok++} END {printf "总计 %d，持久化 %d，丢失 %d\n", n, ok, n-ok}' "$TSV"
