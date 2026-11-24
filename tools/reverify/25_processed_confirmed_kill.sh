#!/bin/bash
#
# 路径④：消息 →「转化为已处理」，转成功的那一刻强杀（V2.9 R1 补测 · 第二版）
# ---------------------------------------------------------------------------
# ## 上一版为什么不算数
#
# 上一版取「按钮上下 240px 范围内最长的三条文本」当候选，重启后**命中任意一条**
# 就判 persisted。三个漏洞叠在一起：
#
#   1. 那个窗口必然捎带相邻卡片和分组头，候选里可能混进**别人的**消息；
#   2. 只要"三条里有一条在页面上"，就判通过 —— 等于用别人的身份给自己作证；
#   3. 已处理在主页面只是一个入口，不在同一页，全页搜到的很可能是**还在待处理**
#      的那条自己。
#
# 那 5 次记录因此只能标注"身份判定不足"，不作为通过。
#
# ## 这一版怎么判
#
# **身份**：`ui_card.py bodytext` 按操作按钮切出首条卡片的边界，再剥掉
# 「来源 · 群名 · 发送人 · 时间」前缀，只留**消息正文**。
#   为什么必须剥前缀：待处理卡片是「来源 时间 正文」，已处理子页是
#   「正文 来源 时间 状态」，顺序不同，整段文案跨页根本对不上。
#
# **判定**：两个条件**同时**成立才算 persisted
#   A. 重启后主页面（待处理列表）里，这段正文**一条都不该有**；
#   B. 点进「已处理」子页，这段正文**必须在**。
# 任何一步读不到、或只满足一个，记 lost / setup_fail / unobserved。
# 未观察与准备失败都不计入通过。
#
# ## 负例
#
#   ./25_processed_confirmed_kill.sh 0 <outdir> --negative
#
# 不做任何操作，直接拿一条**确实还在待处理**的消息正文当身份，走同一套判定。
# 此时已处理子页里是有其他消息的（"相邻候选出现"成立），脚本必须判 lost。
# 判成 persisted 说明判定又松了，以退出码 2 报警；子页为空则退出码 3。
#
# 用法：./25_processed_confirmed_kill.sh <trials> [outdir] [start|--negative]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
source "$HERE/lib_reverify.sh"

TRIALS="${1:-0}"
OUTDIR="${2:-$HERE/results_r1/v3}"
NEGATIVE=0
for arg in "$@"; do
  [ "$arg" = "--negative" ] && NEGATIVE=1
done
mkdir -p "$OUTDIR"
TSV="$OUTDIR/confirmed_processed.tsv"

# 正文的最短长度。太短（"收到""好的"）在多条消息里会重复，当唯一身份没意义，
# 宁可记准备失败，也不要一个看起来漂亮的假通过。
MIN_IDENTITY=8

# 打开消息页并复位到顶部，返回待处理条数（读不到 -1）。
open_inbox_pending() {
  # `-S` = 先强停再启动。为什么不用"按返回退出子页"：
  # 应用在主页面时按一次返回会**直接退出应用**，后面点「工作台 / 消息」
  # 全落在桌面上，整轮记成准备失败。-S 冷启动一定回到首页，
  # 顺带把滚动位置和通知栏都复位了。
  dev am start -S -n "$ACT" >/dev/null 2>&1
  sleep 2.8
  tap_label '工作台' 1 >/dev/null 2>&1 && sleep 0.9
  tap_label '消息' 1 >/dev/null 2>&1
  sleep 1.8
  num_of '待处理\s*共\s*(\d+)\s*条'
}

# 进入已处理子页。入口文案是「已处理 共 N 条」——
# 不能只搜"已处理"：页头摘要「待处理 3 条 · 已处理 7 条」里也有这三个字。
#
# 待处理消息一多，这个入口会被挤到屏幕外。uiautomator 对屏幕外的节点**照样
# 给出坐标**，直接按那个坐标 tap 是点空的。所以要滚动到它真的进入可视区
# （y 在 200–2200 之间）再点。
open_processed() {
  local hit x y n
  for _try in $(seq 1 10); do
    hit="$(find_label '已处理 共' 1)"
    x="$(echo "$hit" | awk '{print $1}')"
    y="$(echo "$hit" | awk '{print $2}')"
    if [ "$x" != "-1" ] && [ "$y" -gt 200 ] 2>/dev/null && [ "$y" -lt 2200 ] 2>/dev/null; then
      tap_xy "$x" "$y"
      sleep 1.6
      return 0
    fi
    # 在列表中下部上滑（起点 y=1900，避开顶部通知栏手势区）
    swipe 540 1900 540 800 300
    sleep 0.9
  done
  return 1
}

# 在已处理子页里找身份，往下滚最多 4 次。输出命中数（0 = 没找到）。
find_in_processed() {
  local ident="$1" hit
  for _t in $(seq 1 4); do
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

# judge <待处理区命中数> <已处理子页命中数> → persisted / lost
#
# 抽成函数是为了让负例走**完全相同**的判定，而不是另写一套"看起来严"的逻辑。
judge() {
  if [ "$1" = "0" ] && [ "$2" != "0" ] && [ "$2" != "-1" ]; then
    echo persisted
  else
    echo lost
  fi
}

# ---- 负例：不做任何操作，验证判定不会放行"还在待处理"的身份 ----
if [ "$NEGATIVE" = "1" ]; then
  P0="$(open_inbox_pending)"
  if [ "$P0" = "-1" ] || [ "$P0" = "0" ]; then
    echo "[negative] 准备失败：没有待处理消息（P0=$P0）"
    exit 1
  fi

  IDENT="$(dump | python "$HERE/ui_card.py" bodytext 1)"
  if [ "$IDENT" = "-1" ] || [ ${#IDENT} -lt $MIN_IDENTITY ]; then
    echo "[negative] 准备失败：取不到首条待处理消息的正文"
    exit 1
  fi

  P_HIT="$(has_label "$IDENT")"

  if ! open_processed; then
    echo "[negative] 准备失败：进不了已处理子页"
    exit 1
  fi
  D_HIT="$(find_in_processed "$IDENT")"
  D_CNT="$(dump | grep -o '已转化为已处理' | wc -l | tr -d ' ')"

  RESULT="$(judge "$P_HIT" "$D_HIT")"

  echo "[negative] 身份(正文) = $IDENT"
  echo "[negative] 主页面命中=$P_HIT  已处理子页命中=$D_HIT  子页状态标记数=$D_CNT"
  echo "[negative] 判定 = $RESULT"

  if [ "$RESULT" != "lost" ]; then
    echo "[negative] 失败：一条还在待处理的消息被判成 persisted，判定又松了"
    exit 2
  fi
  if [ "$P_HIT" = "0" ]; then
    echo "[negative] 失败：身份在主页面也没找到，负例退化成空指针"
    exit 3
  fi
  if [ "$D_CNT" = "0" ]; then
    echo "[negative] 失败：已处理子页为空，'相邻候选出现'这个前提不成立，负例证明不了什么"
    exit 3
  fi
  echo "[negative] 通过：相邻消息在子页可见（$D_CNT 个状态标记），身份不在其中，判定正确判 lost"
  exit 0
fi

# 起始轮次：脚本按批次跑（单次调用超过 10 分钟会被工具杀掉），
# 但 tsv 里的 trial 列必须是**连续**的 1..N。$3 同时被 --negative 占用，
# 所以先判断它是不是纯数字。
START=1
case "${3:-}" in ''|*[!0-9]*) ;; *) START="$3" ;; esac
LAST=$((START + TRIALS - 1))
for i in $(seq "$START" "$LAST"); do
  # 每轮从干净状态开始：种子只有 3 条待处理，不重置的话第 4 轮就没有
  # "首条待处理"可用，只能记准备失败——那种空白不能算成通过。
  dev pm clear "$PKG" >/dev/null 2>&1

  P0="$(open_inbox_pending)"
  if [ "$P0" = "-1" ] || [ "$P0" = "0" ]; then
    push_tsv "$TSV" processed "$i" "-1" "-1" "-1" setup_fail
    echo "[processed #$i] 打不开消息页或没有待处理消息（P0=$P0）"
    continue
  fi

  IDENT="$(dump | python "$HERE/ui_card.py" bodytext 1)"
  if [ "$IDENT" = "-1" ] || [ ${#IDENT} -lt $MIN_IDENTITY ]; then
    push_tsv "$TSV" processed "$i" "待处理$P0" "-1" "-1" setup_fail
    echo "[processed #$i] 取不到首条消息正文（长度 ${#IDENT}）"
    continue
  fi

  # 前置：身份此刻必须在主页面看得到，否则它根本不是"待处理首条"。
  PRE="$(has_label "$IDENT")"
  if [ "$PRE" = "0" ]; then
    push_tsv "$TSV" processed "$i" "待处理$P0" "-1" "前置未命中" setup_fail
    echo "[processed #$i] 身份在主页面找不到，准备失败"
    continue
  fi

  if ! tap_label '转化为已处理' 1; then
    push_tsv "$TSV" processed "$i" "待处理$P0" "-1" "-1" setup_fail
    echo "[processed #$i] 点不到「转化为已处理」"
    continue
  fi

  # ---- 成功信号：待处理条数真的减 1（界面上持续可见的状态）----
  SEEN=0
  P1="$P0"
  for _k in $(seq 1 5); do
    sleep 0.25
    P1="$(num_of '待处理\s*共\s*(\d+)\s*条')"
    if [ "$P1" != "-1" ] && [ "$P1" -lt "$P0" ] 2>/dev/null; then SEEN=1; break; fi
  done
  if [ "$SEEN" != "1" ]; then
    push_tsv "$TSV" processed "$i" "待处理$P0|${IDENT:0:20}" "待处理$P1" "-1" unobserved
    echo "[processed #$i] 待处理条数没变（界面没说成功）"
    continue
  fi

  # ---- 界面已确认成功，此刻强杀 ----
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.4

  open_inbox_pending >/dev/null

  # 核对 A：它不该再留在待处理列表里。
  P_HIT="$(has_label "$IDENT")"

  D_HIT=0
  if [ "$P_HIT" = "0" ]; then
    # 核对 B：它必须已经出现在已处理子页。
    if open_processed; then
      D_HIT="$(find_in_processed "$IDENT")"
    else
      D_HIT=-1
    fi
  fi

  RESULT="$(judge "$P_HIT" "$D_HIT")"

  push_tsv "$TSV" processed "$i" \
    "待处理$P0|${IDENT:0:20}" \
    "待处理$P1" \
    "主页面残留$P_HIT/子页命中$D_HIT" \
    "$RESULT"
  echo "[processed #$i] 待处理 $P0 → $P1；重启后 主页面残留=$P_HIT 子页命中=$D_HIT  $RESULT"

  # 下一轮开头会 pm clear，这里不必复位界面。
done

if [ "$TRIALS" -gt 0 ]; then
  echo "=== processed 完成 ==="
  summarize "$TSV"
fi
