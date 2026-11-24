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
#
# 第一行保持三版以来的固定口径（保留/丢失/未观察/准备失败/其他），
# 后面按需追加「三页不一致」「未验证」两类——它们既不算通过、也不算丢失，
# 混进"其他"会让人算不清到底跑成了几条。
summarize() {
  awk -F'\t' 'NR>1{
    if ($6=="persisted") p++;
    else if ($6=="lost") l++;
    else if ($6=="unobserved") u++;
    else if ($6=="setup_fail") f++;
    else if ($6=="inconsistent") i++;
    else if ($6=="unverified") v++;
    else o++;
  } END{
    printf "确认后保留 %d，确认后丢失 %d，未观察到成功 %d，准备失败 %d，其他 %d\n", p+0, l+0, u+0, f+0, o+0;
    if (i+0 > 0) printf "（其中三页不一致 %d：安排还在，但清单/概览/日历对不上）\n", i+0;
    if (v+0 > 0) printf "（其中未验证 %d：该模式这一轮没跑到，不算通过也不算失败）\n", v+0;
  }' "$1"
  echo "（通过 = 保留；未观察、未验证与准备失败不计入通过）"
}

# ---------------------------------------------------------------------------
# 页面级读取（V2.9.1：消息 AI 接管补验）
# ---------------------------------------------------------------------------
#
# 一条 dump 只读不重读：`facts` 一次给出消息计数、清单总数与分组、
# 概览「接下来」、日历三类计数。判定里要同时看五处页面，
# 每处单独 num_of 会把单轮耗时翻三倍，而模拟器本来就不快。

# facts —— 输出 key=value 若干行；读不到的一律是 -1。
facts() {
  dump | python "$LIB_DIR/ui_facts.py"
}

# fact <key> —— 取单个值；页面没打开时得 -1。
fact() {
  facts | awk -F= -v k="$1" '$1==k{print $2}'
}

# 冷启动到工作台首屏。
#
# `pm clear` 之后首启要重建数据库、重灌种子，固定 sleep 4.5 秒不够——
# 上一轮就因此拿到一屏空白、把「找不到控件」记成准备失败。
# 这里等文字出现，最多等 12 轮 × 0.8 秒。
cold_start() {
  dev am start -S -n "$ACT" >/dev/null 2>&1
  local i
  for i in $(seq 1 12); do
    if [ "$(has_label '工作台')" != "0" ]; then
      return 0
    fi
    sleep 0.8
  done
  return 1
}

# goto_page <概览|清单|消息|日历|我的> —— 切页并**确认真的切过去了**
#
# 「概览 / 清单 / 消息」是**工作台内部**的顶部分段，只在工作台那个底部
# 目的地里存在；从日历页直接找「清单」是找不到的（tap 失败，页面不动，
# 而调用方以为切过去了）。所以先回底部「工作台」再点顶部分段。
#
# ## 为什么必须验证到达
#
# 本轮实测：从日历切回消息页时，第一下点「工作台」没生效，后面点
# 「消息」自然落空，脚本却继续往下跑，最后读到 `msg_pending=-1`、
# `待处理列表里还有身份吗 = 0`，于是判出"消息状态没保持"——**产品没坏，
# 是脚本没走对页面**。这类假失败比假通过好一点，但同样会误导验收。
#
# 所以每一步都用该页独有的文案确认到达，没到就重试整个切换。
goto_page() {
  local label="$1" marker i
  case "$label" in
    概览) marker='近期安排' ;;
    清单) marker='添加安排' ;;
    消息) marker='AI 接管' ;;
    日历) marker='月视图' ;;
    我的) marker='主题' ;;
    *) marker='' ;;
  esac
  for i in 1 2 3; do
    case "$label" in
      概览|清单|消息)
        tap_label '工作台' 1 >/dev/null 2>&1
        sleep 0.9
        tap_label "$label" 1 >/dev/null 2>&1
        ;;
      *)
        tap_label "$label" 1 >/dev/null 2>&1
        ;;
    esac
    sleep 1.4
    if [ -z "$marker" ]; then
      return 0
    fi
    if [ "$(has_label "$marker")" != "0" ]; then
      return 0
    fi
    sleep 0.6
  done
  return 1
}

# 在清单页向下滚，找某条标题。输出命中数（0 = 滚到底也没有）。
find_list_title() {
  local title="$1" hit
  for _t in $(seq 1 6); do
    hit="$(has_label "$title")"
    if [ "$hit" != "0" ]; then
      echo "$hit"
      return 0
    fi
    swipe 540 1800 540 900 350
    sleep 0.9
  done
  echo 0
}

# 把消息页滚回顶部，让「待处理 N 条 · 已处理 M 条」重新进入可视区。
#
# 这段汇总在列表上方，翻过卡片之后就滚出屏幕了；读不到它，
# 就分不清"待处理变成 2 条"和"这一页压根没打开"。
#
# 起点必须落在列表内容里（y=1200 起）：从 y=700 往上拖会被系统当成
# 下拉通知栏的手势，界面直接变成快捷面板，后续点击全部落空。
msg_top() {
  local i
  for i in 1 2 3 4; do
    if [ "$(has_label '条 · 已处理')" != "0" ]; then
      return 0
    fi
    swipe 540 1200 540 2000 300
    sleep 0.7
  done
  return 1
}

# card_of <文案> —— 包含该文案的那张安排卡片的完整文案（标题+类型+状态+时间）
card_of() {
  dump | python "$LIB_DIR/ui_card_of.py" "$1"
}

# 明天在日历里的日期前缀，形如「11月25日」（卡片上是「11月25日 周三 25」）。
tomorrow_prefix() {
  date -d '+1 day' '+%-m月%-d日'
}

# 进入「已处理」子页。
#
# 入口文案是「已处理 共 N 条」——不能只搜"已处理"：页头摘要
# 「待处理 3 条 · 已处理 7 条」里也有这三个字。
#
# 待处理消息一多，这个入口会被挤到屏幕外。uiautomator 对屏幕外的节点
# **照样给出坐标**，直接按那个坐标 tap 是点空的。所以要滚到它真的进入
# 可视区（y 在 200–2200 之间）再点。
#
# 从 25_ 脚本提到公用件：本轮又有两个脚本要进这个子页，抄第二遍就开始
# "一份改了另一份没改"。25_ 里保留同名函数会覆盖这里——两边实现一致，
# 但以后只改一边就会分叉，所以 25_ 也改成用这里的。
open_processed_within() {
  local rounds="${1:-10}" hit x y
  for _try in $(seq 1 "$rounds"); do
    hit="$(find_label '已处理 共' 1)"
    x="$(echo "$hit" | awk '{print $1}')"
    y="$(echo "$hit" | awk '{print $2}')"
    if [ "$x" != "-1" ] && [ "$y" -gt 200 ] 2>/dev/null && [ "$y" -lt 2200 ] 2>/dev/null; then
      tap_xy "$x" "$y"
      sleep 1.6
      return 0
    fi
    # 起点 y=1900，避开顶部通知栏手势区。
    swipe 540 1900 540 800 300
    sleep 0.9
  done
  return 1
}

# 在已处理子页里找身份，往下滚最多 10 次。输出命中数（0 = 没找到）。
#
# 原来是 4 次，只够翻 5 张卡；全自动一轮会往已处理里塞 8 条，
# 目标排在第 6 张以后就翻不到，于是判"身份不在已处理"——产品没问题，
# 是滚动不够深。8 张卡约 2800px，每次 500px，10 次留了足够余量。
find_in_processed() {
  local ident="$1" hit
  for _t in $(seq 1 10); do
    hit="$(has_label "$ident")"
    if [ "$hit" != "0" ]; then
      echo "$hit"
      return 0
    fi
    swipe 540 1800 540 700 280
    sleep 0.8
  done
  echo 0
}

# sheet_scroll_to <文案> —— 在**底部面板内部**往下滚，直到某个按钮进入可视区。
#
# 面板内容比屏幕长时，底部的按钮（「创建安排」）压根不在 uiautomator 树里，
# has_label 得 0 —— 于是调用方会以为"按钮不存在"。滚一下就有了。
# 区间选 2000 → 1100：起点在面板内容里，不会触发下拉关闭。
sheet_scroll_to() {
  local label="$1" i
  for i in 1 2 3 4; do
    if [ "$(has_label "$label")" != "0" ]; then
      return 0
    fi
    swipe 540 2000 540 1100 400
    sleep 0.9
  done
  [ "$(has_label "$label")" != "0" ]
}

# tap_after_scroll <文案> —— 在面板里「找到就立刻点」，中间不夹别的 dump。
#
# ## 为什么不能用 sheet_scroll_to + 稍后 tap_label
#
# 转换面板（`AppBottomSheet`）是 `isScrollControlled` 的模态底表，内容装在
# `SingleChildScrollView` 里。滚上去之后「创建安排」确实进了可视区，但只要
# 中间再插两次 dump（各 2–3 秒），面板就回到初始位置，按钮又滚出屏幕——
# 这时按旧坐标点下去落在「预计耗时」上，什么都没发生，脚本却以为点过了。
# 本轮先确认路径就是这样连吃两轮"未观察到成功"。
#
# 所以：dump 找到坐标 → 立刻 tap，其余什么都不做。
tap_after_scroll() {
  local label="$1" i hit x y n
  for i in 1 2 3 4 5; do
    hit="$(find_label "$label" 1 --clickable)"
    x="$(echo "$hit" | awk '{print $1}')"
    y="$(echo "$hit" | awk '{print $2}')"
    n="$(echo "$hit" | awk '{print $3}')"
    if [ "$x" != "-1" ] && [ "$n" != "0" ]; then
      tap_xy "$x" "$y"
      return 0
    fi
    swipe 540 2000 540 1100 400
    sleep 0.8
  done
  return 1
}
