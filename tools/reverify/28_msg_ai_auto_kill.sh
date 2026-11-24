#!/bin/bash
#
# 消息路径：AI 接管「全自动」→ 生成安排，成功的那一刻强杀（V2.9.1 补验）
# ---------------------------------------------------------------------------
# ## 上一轮这里测错了东西
#
# 上一轮 `27_aitakeover_confirmed_kill.sh` 打开的是**日历**里的「高数第 4 章
# 复习」，点「确认加入」。那验证的是「已有日历建议变成正式安排」：起点在日历、
# 数据来自 `CalendarSeedData`，**完全没有经过消息**。
#
# 用户指令要求的是「从消息出发，由接管功能生成或确认安排」。两件事，
# 所以本轮把上一轮的记录改名为「日历 AI 建议确认」，另写本脚本补这一条。
#
# ## 这条路径怎么判
#
# 起点：演示种子里固定的 8 条待处理消息。`AI 接管 · 全自动` 只把置信度
# ≥ 80% 的转换成安排（种子里是 6 条），拿不准的仍留在待处理。
#
# 身份：`社团部长：明天下午五点前把活动策划发我`（分类器判任务 92%，
# 标题去掉「社团部长：」前缀后是 `明天下午五点前把活动策划发我`）。
# 操作前它必须在待处理列表里；重启后必须**不在**待处理、**在**已处理子页。
#
# 通过（persisted）需要同时成立：
#   1. 确实有消息被转换：K = 待处理减少数 ≥ 1；
#   2. 清单总数增量**恰好等于** K —— 一条消息生两条安排就会大于 K；
#   3. 标题在清单里能找到，卡片整串里类型是「任务」、时间是「明天 17:00」；
#   4. 强杀重启后：清单总数、消息计数、标题、卡片整串全部不变；
#   5. 身份那条消息：待处理里没有、已处理子页里有；
#   6. 三页符合各自的显示规则：
#      概览「接下来」== 清单「即将到期 + 未来」；
#      日历三类之和 **≤** 清单总数（不是等于，见下）；
#      日历明天底表里能找到这张安排，且时间仍是「明天 17:00」。
#
# ## 日历为什么是「≤」不是「==」
#
# 第一版写成相等，实测立刻红：清单 23 项、日历 4+14+3=21。
# 差的 2 项是**没有日期/时间的安排**——清单照收，日历按日期排布，放不上去。
# 这是显示规则，不是不一致。写成相等反而会把正确实现判成错。
#
# ## 强杀时机
#
# 「界面已显示成功」= 消息页待处理数真的少了 **且** 清单总数真的多了。
# 两个都读到之后才 `am force-stop`，不是点完按钮就杀。
#
# 任何一条不成立记 lost；第 6 条单独记 inconsistent（安排还在，只是三页
# 对不上）；没有消息被转换记 unobserved；界面读不到记 setup_fail。
#
# 用法：./28_msg_ai_auto_kill.sh <trials> [outdir] [start]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
# shellcheck source=lib_reverify.sh
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir] [start]}"
OUTDIR="${2:-$HERE/results_r1/v4}"
# 起始轮次：单次调用超过 10 分钟会被工具杀掉，所以分批跑；
# 但 tsv 的 trial 列必须是连续的 1..N，否则事后分不清"跑了几次"和"同一次跑了两遍"。
START="${3:-1}"
LAST=$((START + TRIALS - 1))

mkdir -p "$OUTDIR" || exit 1
TSV="$OUTDIR/msg_ai_auto.tsv"

IDENT='社团部长：明天下午五点前把活动策划发我'
TITLE='明天下午五点前把活动策划发我'

# tsv 六列固定：path trial before seen after result。
# `after` 列在失败行里写**判定原因**（例如「清单 17→24，与转换 6 条不匹配」），
# 事后不用翻日志就能看出为什么判红；成功行里写最终状态。
# （上一版把原因塞进 before 列，读表时"操作前状态"那一格全是中文句子。）
BASE="-"
record() { push_tsv "$TSV" msg_ai_auto "$1" "$2" "$3" "$4" "$5"; }
get() { echo "$1" | awk -F= -v k="$2" '$1==k{print $2}'; }

echo "=== 消息 AI 接管 · 全自动 · 强杀复验 ==="
echo "轮次 $START..$LAST，结果表 $TSV"

for i in $(seq "$START" "$LAST"); do
  BASE="-"
  echo "[auto #$i] ---- 重置种子并冷启动"
  dev pm clear "$PKG" >/dev/null 2>&1
  if ! cold_start; then
    record "$i" "-" "-" "冷启动后没出现工作台" setup_fail
    echo "[auto #$i] 准备失败：冷启动失败"
    continue
  fi

  # ---- 操作前：消息计数 + 身份存在性 ----
  if ! goto_page '消息'; then
    record "$i" "-" "-" "切不到消息页" setup_fail
    echo "[auto #$i] 准备失败：切不到消息页"
    continue
  fi
  msg_top
  F="$(facts)"
  P0="$(get "$F" msg_pending)"
  D0="$(get "$F" msg_processed)"
  if [ "$P0" -lt 0 ] 2>/dev/null || [ "$D0" -lt 0 ] 2>/dev/null; then
    record "$i" "-" "p=$P0 d=$D0" "消息页汇总读不到（待处理/已处理）" setup_fail
    echo "[auto #$i] 准备失败：消息页汇总读不到"
    continue
  fi
  ID_PRE="$(has_label "$IDENT")"
  if [ "$ID_PRE" = "0" ]; then
    record "$i" "p=$P0 d=$D0" "身份命中=0" "身份消息不在待处理列表" setup_fail
    echo "[auto #$i] 准备失败：找不到身份消息"
    continue
  fi

  # ---- 操作前：清单基数 ----
  if ! goto_page '清单'; then
    record "$i" "p=$P0 d=$D0" "-" "切不到清单页" setup_fail
    echo "[auto #$i] 准备失败：切不到清单页"
    continue
  fi
  N0="$(fact list_total)"
  if [ "$N0" -lt 0 ] 2>/dev/null; then
    record "$i" "p=$P0 d=$D0" "共-1项" "清单页读不到「共 N 项」" setup_fail
    echo "[auto #$i] 准备失败：清单页读不到总数"
    continue
  fi
  BASE="待处理$P0 已处理$D0 共$N0项"
  echo "[auto #$i] 基线：$BASE"

  # ---- 操作：开启 AI 接管 · 全自动 ----
  if ! goto_page '消息'; then
    record "$i" "$BASE" "-" "切不回消息页" setup_fail
    echo "[auto #$i] 准备失败：切不回消息页"
    continue
  fi
  msg_top
  if ! tap_label 'AI 接管' 1; then
    record "$i" "$BASE" "-" "点不到 AI 接管入口" setup_fail
    echo "[auto #$i] 准备失败：消息页没有 AI 接管入口"
    continue
  fi
  sleep 1.8
  if ! tap_label '全自动' 1; then
    record "$i" "$BASE" "-" "面板里点不到「全自动」" setup_fail
    echo "[auto #$i] 准备失败：面板里没有「全自动」"
    continue
  fi
  sleep 0.7
  if ! tap_label '启动 AI 接管' 1; then
    record "$i" "$BASE" "-" "点不到「启动 AI 接管」" setup_fail
    echo "[auto #$i] 准备失败：点不到启动按钮"
    continue
  fi

  # 成功信号：界面上的待处理数真的少了。等它变，最多 8 轮。
  P1="$P0"
  D1="$D0"
  for _k in $(seq 1 8); do
    sleep 0.8
    F="$(facts)"
    P1="$(get "$F" msg_pending)"
    D1="$(get "$F" msg_processed)"
    [ "$P1" = "-1" ] && continue
    [ "$P1" != "$P0" ] && break
  done
  K=$((P0 - P1))
  echo "[auto #$i] 接管后：待处理 $P1 / 已处理 $D1 （转换 $K 条）"

  if [ "$K" -lt 1 ] 2>/dev/null; then
    record "$i" "$BASE" "待处理$P1 已处理$D1" "界面上没有消息被转换（未观察到成功）" unobserved
    echo "[auto #$i] 未观察到成功：待处理数没有减少"
    continue
  fi

  # ---- 清单：总数增量必须恰好等于 K，卡片字段对得上 ----
  if ! goto_page '清单'; then
    record "$i" "$BASE" "待处理$P1 转换$K" "切不到清单页" setup_fail
    echo "[auto #$i] 准备失败：切不到清单页"
    continue
  fi
  F2="$(facts)"
  N1="$(get "$F2" list_total)"
  SOON2="$(get "$F2" list_soon)"
  FUT2="$(get "$F2" list_future)"
  HIT1="$(find_list_title "$TITLE")"
  CARD1="$(card_of "$TITLE")"
  SEEN="待处理$P1 已处理$D1 转换$K 共$N1项"
  echo "[auto #$i] 清单页：共 $N1 项（基线 $N0 + $K），标题命中 $HIT1"
  echo "[auto #$i] 卡片：$CARD1"

  if [ "$N1" != "$((N0 + K))" ] 2>/dev/null; then
    record "$i" "$BASE" "$SEEN" "清单 $N0→$N1，与转换 $K 条不匹配" lost
    echo "[auto #$i] 丢失：清单增量不等于转换数"
    continue
  fi
  if [ "$HIT1" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "清单里找不到「$TITLE」" lost
    echo "[auto #$i] 丢失：标题没进清单"
    continue
  fi
  case "$CARD1" in
    *"$TITLE"*"任务"*"明天 17:00"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "卡片字段不符：$CARD1" lost
      echo "[auto #$i] 丢失：卡片类型或时间不对"
      continue
      ;;
  esac

  # ---- 界面已显示成功，强杀 ----
  echo "[auto #$i] 界面已显示成功（待处理 $P0→$P1，清单 $N0→$N1），强杀"
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.6
  if ! cold_start; then
    record "$i" "$BASE" "$SEEN" "强杀后起不来" setup_fail
    echo "[auto #$i] 准备失败：强杀后起不来"
    continue
  fi

  # ---- 重启后：清单 ----
  if ! goto_page '清单'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到清单页" setup_fail
    echo "[auto #$i] 准备失败：重启后切不到清单页"
    continue
  fi
  F3="$(facts)"
  N2="$(get "$F3" list_total)"
  SOON2="$(get "$F3" list_soon)"
  FUT2="$(get "$F3" list_future)"
  HIT2="$(find_list_title "$TITLE")"
  CARD2="$(card_of "$TITLE")"
  echo "[auto #$i] 重启后清单：共 $N2 项，标题命中 $HIT2"
  echo "[auto #$i] 重启后卡片：$CARD2"

  if [ "$N2" != "$N1" ] || [ "$HIT2" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "重启后清单 $N1→$N2，标题命中 $HIT2" lost
    echo "[auto #$i] 丢失：重启后清单对不上"
    continue
  fi
  case "$CARD2" in
    *"$TITLE"*"任务"*"明天 17:00"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "重启后卡片字段变了：$CARD2" lost
      echo "[auto #$i] 丢失：重启后卡片字段变了"
      continue
      ;;
  esac

  # ---- 重启后：概览「接下来」应等于清单「即将到期 + 未来」 ----
  if ! goto_page '概览'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到概览页" setup_fail
    echo "[auto #$i] 准备失败：切不到概览页"
    continue
  fi
  OV="$(fact ov_next)"
  echo "[auto #$i] 概览：接下来 $OV（清单 即将到期 $SOON2 + 未来 $FUT2）"

  # ---- 重启后：日历 ----
  if ! goto_page '日历'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到日历页" setup_fail
    echo "[auto #$i] 准备失败：切不到日历页"
    continue
  fi
  FC="$(facts)"
  CE="$(get "$FC" cal_exam)"
  CT="$(get "$FC" cal_task)"
  CP="$(get "$FC" cal_personal)"
  TP="$(tomorrow_prefix)"
  tap_label "$TP" 1 >/dev/null 2>&1
  sleep 1.7
  # 点某一天会弹出一张**模态**底表（Scrim 盖在上面，底部导航点不到）。
  # 必须先确认它真的弹出来了：没弹出来时「找不到安排」是脚本没点开，
  # 而不是产品没显示；而且不关掉它，后面切页会全部落空——本轮就因此
  # 连吃两次"准备失败：重启后切不到消息页"。
  PANEL="$(has_label 'Scrim')"
  DAYHIT="$(has_label "$TITLE")"
  DAYCARD="$(card_of "$TITLE")"
  DAYTOT="$(fact cal_day_total)"
  echo "[auto #$i] 日历：图例 考试 $CE 任务 $CT 个人 $CP；明天($TP) 底表弹开=$PANEL 共 $DAYTOT 项 命中=$DAYHIT"
  echo "[auto #$i] 日历卡片：$DAYCARD"
  dev input keyevent 4 >/dev/null 2>&1
  sleep 1.0

  # ---- 重启后：消息 ----
  if ! goto_page '消息'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到消息页" setup_fail
    echo "[auto #$i] 准备失败：重启后切不到消息页"
    continue
  fi
  msg_top
  F4="$(facts)"
  P2="$(get "$F4" msg_pending)"
  D2="$(get "$F4" msg_processed)"
  STILL_PENDING="$(has_label "$IDENT")"
  echo "[auto #$i] 重启后消息：待处理 $P2 / 已处理 $D2，原消息仍在待处理列表 $STILL_PENDING 处"

  if [ "$P2" != "$P1" ] || [ "$D2" != "$D1" ] || [ "$STILL_PENDING" != "0" ]; then
    record "$i" "$BASE" "$SEEN" "重启后消息 待处理$P2/已处理$D2，原消息仍在待处理 $STILL_PENDING 处" lost
    echo "[auto #$i] 丢失：消息状态没保持"
    continue
  fi

  # ---- 身份必须落在已处理子页 ----
  if ! open_processed_within 10; then
    record "$i" "$BASE" "$SEEN" "进不了已处理子页" setup_fail
    echo "[auto #$i] 准备失败：已处理子页打不开"
    continue
  fi
  # 已处理卡片显示的是**转换后的标题**（去掉了「社团部长：」这类发送人前缀），
  # 而待处理卡片显示的是原消息正文。所以两边用的字符串不同：
  # 待处理搜 IDENT，已处理搜 TITLE。用同一个去搜，会得到"待处理没了、
  # 已处理也找不到"的假失败——本轮就踩了这一下。
  IN_PROCESSED="$(find_in_processed "$TITLE")"
  PROC_CARD="$(card_of "$TITLE")"
  echo "[auto #$i] 已处理子页命中标题 $IN_PROCESSED：$PROC_CARD"
  if [ "$IN_PROCESSED" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "待处理没了、已处理里也找不到这条" lost
    echo "[auto #$i] 丢失：身份不在已处理"
    continue
  fi
  case "$PROC_CARD" in
    *"已转为清单"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "已处理卡片状态不是「已转为清单」：$PROC_CARD" lost
      echo "[auto #$i] 丢失：已处理卡片状态不对"
      continue
      ;;
  esac

  # ---- 三页显示规则 ----
  OK_TRIPLE=1
  REASON=""
  if [ "$SOON2" -ge 0 ] 2>/dev/null && [ "$FUT2" -ge 0 ] 2>/dev/null && [ "$OV" -ge 0 ] 2>/dev/null; then
    if [ "$OV" != "$((SOON2 + FUT2))" ]; then
      OK_TRIPLE=0
      REASON="概览接下来 $OV ≠ 清单即将到期+未来 $((SOON2 + FUT2))"
    fi
  else
    OK_TRIPLE=0
    REASON="概览或清单分组读不到"
  fi
  if [ "$CE" -ge 0 ] 2>/dev/null && [ "$CT" -ge 0 ] 2>/dev/null && [ "$CP" -ge 0 ] 2>/dev/null; then
    if [ "$((CE + CT + CP))" -gt "$N2" ] 2>/dev/null; then
      OK_TRIPLE=0
      REASON="${REASON:+$REASON；}日历三类之和 $((CE + CT + CP)) 超过清单 $N2"
    fi
  else
    OK_TRIPLE=0
    REASON="${REASON:+$REASON；}日历三类计数读不到"
  fi
  if [ "$PANEL" = "0" ]; then
    OK_TRIPLE=0
    REASON="${REASON:+$REASON；}日历点不开明天的当天底表"
  elif [ "$DAYHIT" = "0" ]; then
    OK_TRIPLE=0
    REASON="${REASON:+$REASON；}日历明天底表里找不到这张安排"
  elif ! printf '%s' "$DAYCARD" | grep -q '明天 17:00'; then
    OK_TRIPLE=0
    REASON="${REASON:+$REASON；}日历里这条的时间不是「明天 17:00」"
  fi

  if [ "$OK_TRIPLE" = "1" ]; then
    record "$i" "$BASE" "$SEEN" "重启后 共$N2项 待处理$P2 已处理$D2，身份在已处理，三页一致" persisted
    echo "[auto #$i] 通过：同一条消息进了已处理、恰好一条安排、三页一致"
  else
    record "$i" "$BASE" "$SEEN" "$REASON" inconsistent
    echo "[auto #$i] 三页不一致：$REASON"
  fi
done

echo "=== auto 完成 ==="
summarize "$TSV"
