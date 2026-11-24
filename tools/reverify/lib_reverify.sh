#!/bin/bash
#
# 复验脚本公用件（V2.9 R1 补测）
# ---------------------------------------------------------------------------
# 抽出来的原因：本轮要补的五条写路径分布在工作台清单、回收站、消息页、
# 详情页、日历页五处，每处都要「等界面真的变了再强杀」。这套判定必须
# 只有一份实现——抄五遍的话，迟早有一份把 `unobserved` 记成 `persisted`，
# 而 R1 复验已经栽过一次「脚本比产品宽容」的坑。
#
# 约定：
#   * 所有「成功信号」都必须是**界面上的文字**，不接受"总数没变就算成功"；
#   * 读不到界面一律返回 -1，调用方必须把 -1 记成准备失败，不能当通过；
#   * 每个脚本自己维护 tsv，列名固定为：
#       path trial before seen after result
#     其中 before/seen/after 是「身份 + 关键字段」的字符串快照，
#     不是单纯条数——只比条数无法区分「这条被改了」和「另一条被改了」。
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'

ADB="${ADB:-/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe}"
PKG=cn.edu.cumt.taskflow
ACT="$PKG/.MainActivity"

# 公用件自己的目录。
#
# 不能用 `dirname "$0"`：被 source 时 $0 是调用方的脚本（交互式调试时甚至是
# bash 自己），路径会指到 Git 的 bin 目录去，而 python 只会回一句
# "can't open file"，脚本照样往下跑、把失败记成"没弹确认框"。
LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -W)"

# dump 到唯一文件名。
#
# 不能用固定的 /sdcard/ui.xml：模拟器带快照启动时那个文件可能是**上一次**
# 会话留下的，读出来是上一个版本的界面文案。本轮就因此差点把「编辑任务」
# 页当成当前页，浪费了一轮排查。
#
# ## 每一步都套 timeout
#
# adb 在模拟器卡死/掉线时**不会自己返回**：`uiautomator dump` 会一直等下去，
# 整个复验脚本就停在那一行，看起来像"跑得很慢"，实际是永久挂起。
# 本轮在后台跑时就是这样卡在第 2 轮，两分钟没有任何输出。
# 超时后 dump 输出空串，下游 `ui_find.py` 得到 0 命中，
# 调用方会把它记成 setup_fail / unobserved —— 那是**如实**的结果，不是假通过。
# ensure_device —— 把「设备掉线」和「界面上没这段文案」区分开
#
# 本轮踩到的真实坑：模拟器报 `emulator-5554 offline` 时，
# `uiautomator dump` 什么都不产出，`dump()` 返回空串，
# 于是 `has_label` 一律得 0 —— 脚本据此判定「日视图里没有 06:00」，
# 然后记 setup_fail。诊断输出一行都没有，看起来像"找不到控件"，
# 实际是**读不到界面**。这两件事必须分开处理：
# 掉线就重连，重连不上就让调用方如实记失败。
ensure_device() {
  local st i
  st="$(timeout 10 "$ADB" get-state 2>/dev/null)"
  [ "$st" = "device" ] && return 0
  timeout 15 "$ADB" kill-server >/dev/null 2>&1
  sleep 1
  timeout 25 "$ADB" start-server >/dev/null 2>&1
  for i in $(seq 1 10); do
    st="$(timeout 10 "$ADB" get-state 2>/dev/null)"
    [ "$st" = "device" ] && return 0
    sleep 1
  done
  return 1
}

# dev <adb shell 参数...> —— 带一次自愈的 adb shell
#
# 只有**输出里出现掉线字样**才重试。`am start` 成功时也会打印
# `Starting: Intent ...`，所以不能拿"有输出"当失败信号。
dev() {
  local out
  out="$(timeout 40 "$ADB" shell "$@" 2>&1)"
  if printf '%s' "$out" | grep -qE 'device offline|device not found|no devices'; then
    ensure_device >/dev/null 2>&1
    out="$(timeout 40 "$ADB" shell "$@" 2>&1)"
  fi
  printf '%s' "$out"
}

# tap_xy / swipe —— 掉线时 `input tap` **退出码仍是 0**，错误只写在 stderr。
# 不检查输出就会把"根本没点"当成"点过了"，后面所有判定都建立在没发生的操作上。
tap_xy() {
  local out
  out="$(timeout 20 "$ADB" shell input tap "$1" "$2" 2>&1)"
  if [ -n "$out" ]; then
    ensure_device >/dev/null 2>&1
    timeout 20 "$ADB" shell input tap "$1" "$2" >/dev/null 2>&1
  fi
  return 0
}

swipe() {
  local out
  out="$(timeout 20 "$ADB" shell input swipe "$1" "$2" "$3" "$4" "$5" 2>&1)"
  if [ -n "$out" ]; then
    ensure_device >/dev/null 2>&1
    timeout 20 "$ADB" shell input swipe "$1" "$2" "$3" "$4" "$5" >/dev/null 2>&1
  fi
  return 0
}

ensure_device >/dev/null 2>&1

UISEQ=0
_dump_once() {
  UISEQ=$((UISEQ + 1))
  local f="/sdcard/rv_${$}_${UISEQ}.xml" out
  timeout 12 "$ADB" shell rm -f "$f" >/dev/null 2>&1
  timeout 20 "$ADB" shell uiautomator dump "$f" >/dev/null 2>&1
  out="$(timeout 12 "$ADB" exec-out cat "$f" 2>/dev/null)"
  timeout 12 "$ADB" shell rm -f "$f" >/dev/null 2>&1
  printf '%s' "$out"
}

dump() {
  local out
  out="$(_dump_once)"
  [ -n "$out" ] && { printf '%s' "$out"; return 0; }
  # 空 dump 优先当成"掉线"处理：重连后只重读一次，
  # 仍为空就交回空串，由调用方记 setup_fail —— 不无限重试，也不假装成功。
  ensure_device >/dev/null 2>&1
  sleep 1
  _dump_once
}

# find_label <文案> [第几个] [--clickable] → "x y 匹配数"
find_label() {
  dump | python "$LIB_DIR/ui_find.py" "$1" "${2:-1}" ${3:-}
}

# has_label <文案> → 命中数（0 表示界面上没有）
has_label() {
  local hit
  hit="$(find_label "$1" 1)"
  echo "${hit##* }"
}

# num_of <正则> —— 从所有文案里抽第一个匹配到的数字，抽不到返回 -1
num_of() {
  dump | python "$LIB_DIR/ui_num.py" "$1"
}

# tap_label <文案> [第几个] —— 点中则返回 0，点不到返回 1（调用方必须当失败处理）
#
# 先在**可点节点**里找，找不到再回退到全部节点。
# 回退是必要的：卡片正文这类目标在外层容器上可点，节点本身不标 clickable。
# 但顺序不能反过来——反了就会先命中同名的说明长文，点了等于没点。
tap_label() {
  local hit x y n
  hit="$(find_label "$1" "${2:-1}" --clickable)"
  x="$(echo "$hit" | awk '{print $1}')"
  y="$(echo "$hit" | awk '{print $2}')"
  n="$(echo "$hit" | awk '{print $3}')"
  if [ "$x" = "-1" ] || [ "$n" = "0" ]; then
    hit="$(find_label "$1" "${2:-1}")"
    x="$(echo "$hit" | awk '{print $1}')"
    y="$(echo "$hit" | awk '{print $2}')"
    n="$(echo "$hit" | awk '{print $3}')"
  fi
  if [ "$x" = "-1" ] || [ "$n" = "0" ]; then
    return 1
  fi
  tap_xy "$x" "$y"
  return 0
}

# 等到界面上出现某段文字；出现返回 0，超时返回 1。
# wait_label <文案> <最多轮数> [每轮秒数]
wait_label() {
  local label="$1" rounds="${2:-8}" step="${3:-0.4}" i
  for ((i = 1; i <= rounds; i++)); do
    if [ "$(has_label "$label")" != "0" ]; then
      return 0
    fi
    sleep "$step"
  done
  return 1
}

# 回到清单页（工作台 → 清单 Tab）。
open_list() {
  dev am start -n "$ACT" >/dev/null 2>&1
  sleep 2.4
  local hit x y
  hit="$(find_label '工作台' 1)"
  x="$(echo "$hit" | awk '{print $1}')"
  y="$(echo "$hit" | awk '{print $2}')"
  if [ "$x" != "-1" ]; then
    tap_xy "$x" "$y"
    sleep 0.9
  fi
  tap_label '清单' 1
  sleep 1.2
  # 「共 N 项」是清单页独有的计数，用它确认真的停在清单页。
  num_of '共\s*(\d+)\s*项'
}

# 强杀并重启回到清单页，返回重启后的「共 N 项」。
kill_and_reopen() {
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.4
  open_list
}

# push_tsv <文件> <七列内容...> —— 表头只在文件不存在时写一次
push_tsv() {
  local file="$1"
  shift
  if [ ! -f "$file" ]; then
    printf "path\ttrial\tbefore\tseen\tafter\tresult\n" > "$file"
  fi
  printf "%s\n" "$(IFS=$'\t'; echo "$*")" >> "$file"
}

# summarize <文件>
summarize() {
  awk -F'\t' 'NR>1{
    if ($6=="persisted") p++;
    else if ($6=="lost") l++;
    else if ($6=="unobserved") u++;
    else if ($6=="setup_fail") f++;
    else o++;
  } END{printf "确认后保留 %d，确认后丢失 %d，未观察到成功 %d，准备失败 %d，其他 %d\n", p+0, l+0, u+0, f+0, o+0}' "$1"
  echo "（通过 = 保留；未观察与准备失败不计入通过）"
}
