#!/bin/bash
#
# 消息路径：AI 接管「先确认」→ 用户确认 → 生成安排，成功的那一刻强杀
# （V2.9.1 补验）
# ---------------------------------------------------------------------------
# 和 `28_msg_ai_auto_kill.sh` 是一对：那条测全自动（AI 自己写库），
# 这条测「先确认」（AI 只给草稿，用户点「创建安排」才写库）。
#
# ## 这条比全自动多证明两件事
#
# 1. **先确认不写库**：开启接管并生成草稿之后，消息仍是待处理、清单不多不少。
#    草稿只在内存里，`AiTakeoverStore` 的注释是这么写的——这里用界面证明。
# 2. **草稿确实来自这条消息**：详情页的「AI 判断 · 待确认」块里，
#    置信度、名称、时间依据必须和这条消息对得上，而不是随便一条建议。
#
# ## 路径
#
#   消息页 → AI 接管（先确认）→ 启动
#        → 点开身份消息 → 详情页出现「AI 判断 · 待确认」
#        → 点「确认并设置安排」→ 安排设置面板（AI 预填）
#        → 点「创建安排」→ 提示「已加入清单：…」→ 强杀
#        → 重启核对：同一条消息在已处理、清单里恰好一条、字段与预填一致、
#          清单/概览/日历符合各自显示规则
#
# ## 与全自动的差别（判据上）
#
# 全自动一次转换 6 条，只能按 **K = 待处理减少数** 做聚合核对；
# 先确认一次只动一条，所以这里可以**精确到这一条**：清单只能 +1，
# 而且这张卡的标题、类型、时间必须和详情页里 AI 预填的一致。
#
# 用法：./29_msg_ai_confirm_kill.sh <trials> [outdir] [start]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -W)"
# shellcheck source=lib_reverify.sh
source "$HERE/lib_reverify.sh"

TRIALS="${1:?用法: $0 <trials> [outdir] [start]}"
OUTDIR="${2:-$HERE/results_r1/v4}"
START="${3:-1}"
LAST=$((START + TRIALS - 1))

mkdir -p "$OUTDIR" || exit 1
TSV="$OUTDIR/msg_ai_confirm.tsv"

IDENT='社团部长：明天下午五点前把活动策划发我'
TITLE='明天下午五点前把活动策划发我'

BASE="-"
record() { push_tsv "$TSV" msg_ai_confirm "$1" "$2" "$3" "$4" "$5"; }
get() { echo "$1" | awk -F= -v k="$2" '$1==k{print $2}'; }

echo "=== 消息 AI 接管 · 先确认 · 强杀复验 ==="
echo "轮次 $START..$LAST，结果表 $TSV"

for i in $(seq "$START" "$LAST"); do
  BASE="-"
  echo "[confirm #$i] ---- 重置种子并冷启动"
  dev pm clear "$PKG" >/dev/null 2>&1
  if ! cold_start; then
    record "$i" "-" "-" "冷启动后没出现工作台" setup_fail
    echo "[confirm #$i] 准备失败：冷启动失败"
    continue
  fi

  # ---- 操作前 ----
  if ! goto_page '消息'; then
    record "$i" "-" "-" "切不到消息页" setup_fail
    echo "[confirm #$i] 准备失败：切不到消息页"
    continue
  fi
  msg_top
  F="$(facts)"
  P0="$(get "$F" msg_pending)"
  D0="$(get "$F" msg_processed)"
  if [ "$P0" -lt 0 ] 2>/dev/null || [ "$D0" -lt 0 ] 2>/dev/null; then
    record "$i" "-" "p=$P0 d=$D0" "消息页汇总读不到" setup_fail
    echo "[confirm #$i] 准备失败：消息页汇总读不到"
    continue
  fi
  ID_PRE="$(has_label "$IDENT")"
  if [ "$ID_PRE" = "0" ]; then
    record "$i" "p=$P0 d=$D0" "身份命中=0" "身份消息不在待处理列表" setup_fail
    echo "[confirm #$i] 准备失败：找不到身份消息"
    continue
  fi
  if ! goto_page '清单'; then
    record "$i" "p=$P0 d=$D0" "-" "切不到清单页" setup_fail
    echo "[confirm #$i] 准备失败：切不到清单页"
    continue
  fi
  N0="$(fact list_total)"
  if [ "$N0" -lt 0 ] 2>/dev/null; then
    record "$i" "p=$P0 d=$D0" "共-1项" "清单页读不到「共 N 项」" setup_fail
    echo "[confirm #$i] 准备失败：清单页读不到总数"
    continue
  fi
  BASE="待处理$P0 已处理$D0 共$N0项"
  echo "[confirm #$i] 基线：$BASE"

  # ---- 开启「先确认」 ----
  if ! goto_page '消息'; then
    record "$i" "$BASE" "-" "切不回消息页" setup_fail
    echo "[confirm #$i] 准备失败：切不回消息页"
    continue
  fi
  msg_top
  if ! tap_label 'AI 接管' 1; then
    record "$i" "$BASE" "-" "点不到 AI 接管入口" setup_fail
    echo "[confirm #$i] 准备失败：消息页没有 AI 接管入口"
    continue
  fi
  sleep 1.8
  if ! tap_label '先确认' 1; then
    record "$i" "$BASE" "-" "面板里点不到「先确认」" setup_fail
    echo "[confirm #$i] 准备失败：面板里没有「先确认」"
    continue
  fi
  sleep 0.7
  if ! tap_label '启动 AI 接管' 1; then
    record "$i" "$BASE" "-" "点不到「启动 AI 接管」" setup_fail
    echo "[confirm #$i] 准备失败：点不到启动按钮"
    continue
  fi
  sleep 2.2

  # 关键断言：先确认模式下**什么都没写**。
  if ! goto_page '清单'; then
    record "$i" "$BASE" "-" "切不到清单页" setup_fail
    echo "[confirm #$i] 准备失败：切不到清单页"
    continue
  fi
  N_DRAFT="$(fact list_total)"
  if [ "$N_DRAFT" != "$N0" ]; then
    record "$i" "$BASE" "共$N_DRAFT项" "开启先确认后清单就从 $N0 变成 $N_DRAFT（草稿不该写库）" lost
    echo "[confirm #$i] 丢失：先确认模式写了库"
    continue
  fi
  echo "[confirm #$i] 开启先确认后清单仍是 $N_DRAFT 项（草稿未写库）"

  # ---- 打开身份消息，核对草稿来自这条消息 ----
  if ! goto_page '消息'; then
    record "$i" "$BASE" "共$N_DRAFT项" "切不回消息页" setup_fail
    echo "[confirm #$i] 准备失败：切不回消息页"
    continue
  fi
  msg_top
  if ! tap_label "$IDENT" 1; then
    record "$i" "$BASE" "共$N_DRAFT项" "点不开身份消息卡片" setup_fail
    echo "[confirm #$i] 准备失败：点不开身份消息"
    continue
  fi
  sleep 2.2
  DRAFT="$(has_label 'AI 判断 · 待确认')"
  CONF="$(has_label '置信度 92%')"
  DTIME="$(has_label '明天 17:00')"
  EVID="$(has_label '「明天下午五点」')"
  echo "[confirm #$i] 详情页：草稿块=$DRAFT 置信度92%=$CONF 时间明天17:00=$DTIME 时间依据=$EVID"
  if [ "$DRAFT" = "0" ]; then
    record "$i" "$BASE" "草稿块=0" "详情页没有「AI 判断 · 待确认」，草稿没生成" lost
    echo "[confirm #$i] 丢失：详情页没有草稿块"
    continue
  fi
  if [ "$CONF" = "0" ] || [ "$DTIME" = "0" ] || [ "$EVID" = "0" ]; then
    record "$i" "$BASE" "草稿块=$DRAFT 置信度=$CONF 时间=$DTIME 依据=$EVID" \
      "草稿内容与这条消息对不上（置信度/时间/依据缺项）" lost
    echo "[confirm #$i] 丢失：草稿内容对不上"
    continue
  fi

  # ---- 确认并创建 ----
  if ! tap_label '确认并设置安排' 1; then
    record "$i" "$BASE" "草稿块=1" "点不到「确认并设置安排」" setup_fail
    echo "[confirm #$i] 准备失败：点不到确认按钮"
    continue
  fi
  sleep 2.2
  # 「创建安排」在面板底部，要先滚下去。找到就**立刻点**，中间不插 dump：
  # 这个模态底表会在几秒内回到初始位置，旧坐标会点到「预计耗时」上。
  #
  # 预填内容的证据在后面两处：详情页的草稿块（置信度/名称/时间依据）和
  # 创建后清单卡片的整串文案。这里不再额外查（两次 dump 就足以把面板滚回去）。
  CREATED=0
  for _a in 1 2 3; do
    if ! tap_after_scroll '创建安排'; then
      break
    fi
    sleep 1.4
    # 面板关掉才算点中；还开着就再滚一次重点。
    if [ "$(has_label '安排名称')" = "0" ]; then
      CREATED=1
      break
    fi
    echo "[confirm #$i] 面板还开着，重试点「创建安排」（第 $_a 次）"
  done
  if [ "$CREATED" != "1" ]; then
    record "$i" "$BASE" "草稿块=1" "点不到「创建安排」（面板没关）" setup_fail
    echo "[confirm #$i] 准备失败：创建按钮点不下去"
    continue
  fi
  echo "[confirm #$i] 已点「创建安排」，面板已关闭"

  # 成功信号：界面上的待处理数真的少了。
  #
  # 这里必须先滑回列表顶部：面板是模态的，创建完关掉之后列表的滚动位置
  # 可能不在顶部，而「待处理 N 条 · 已处理 M 条」这一行在列表上方。
  # 读不到就只剩 -1，会被记成"未观察到成功"——产品其实写了库。
  #
  # `已加入清单：…` 是创建成功当场弹的提示，顺手记一下，作为辅助证据
  # （它只存在约 2 秒，抓不到不作为失败条件）。
  SNACK="$(has_label '已加入清单')"
  P1="$P0"
  D1="$D0"
  for _k in $(seq 1 8); do
    sleep 0.8
    F="$(facts)"
    P1="$(get "$F" msg_pending)"
    D1="$(get "$F" msg_processed)"
    if [ "$P1" = "-1" ]; then
      msg_top
      F="$(facts)"
      P1="$(get "$F" msg_pending)"
      D1="$(get "$F" msg_processed)"
    fi
    [ "$P1" = "-1" ] && continue
    [ "$P1" != "$P0" ] && break
  done
  echo "[confirm #$i] 创建后：待处理 $P1 / 已处理 $D1（成功提示 $SNACK）"
  if [ "$P1" != "$((P0 - 1))" ] 2>/dev/null; then
    record "$i" "$BASE" "待处理$P1 已处理$D1" "待处理数从 $P0 变成 $P1，不是少了 1 条（未观察到成功）" unobserved
    echo "[confirm #$i] 未观察到成功：待处理数没有恰好减 1"
    continue
  fi

  # ---- 清单必须恰好 +1，字段与预填一致 ----
  if ! goto_page '清单'; then
    record "$i" "$BASE" "待处理$P1" "切不到清单页" setup_fail
    echo "[confirm #$i] 准备失败：切不到清单页"
    continue
  fi
  F2="$(facts)"
  N1="$(get "$F2" list_total)"
  SOON2="$(get "$F2" list_soon)"
  FUT2="$(get "$F2" list_future)"
  HIT1="$(find_list_title "$TITLE")"
  CARD1="$(card_of "$TITLE")"
  SEEN="待处理$P1 已处理$D1 共$N1项"
  echo "[confirm #$i] 清单：共 $N1 项（基线 $N0 + 1），标题命中 $HIT1"
  echo "[confirm #$i] 卡片：$CARD1"
  if [ "$N1" != "$((N0 + 1))" ] 2>/dev/null; then
    record "$i" "$BASE" "$SEEN" "清单 $N0→$N1，不是恰好 +1" lost
    echo "[confirm #$i] 丢失：清单增量不是 1"
    continue
  fi
  if [ "$HIT1" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "清单里找不到「$TITLE」" lost
    echo "[confirm #$i] 丢失：标题没进清单"
    continue
  fi
  case "$CARD1" in
    *"$TITLE"*"任务"*"明天 17:00"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "卡片字段不符：$CARD1" lost
      echo "[confirm #$i] 丢失：卡片类型或时间不对"
      continue
      ;;
  esac

  # ---- 强杀 ----
  echo "[confirm #$i] 界面已显示成功（待处理 $P0→$P1，清单 $N0→$N1），强杀"
  dev am force-stop "$PKG" >/dev/null 2>&1
  sleep 0.6
  if ! cold_start; then
    record "$i" "$BASE" "$SEEN" "强杀后起不来" setup_fail
    echo "[confirm #$i] 准备失败：强杀后起不来"
    continue
  fi

  # ---- 重启后：清单 ----
  if ! goto_page '清单'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到清单页" setup_fail
    echo "[confirm #$i] 准备失败：重启后切不到清单页"
    continue
  fi
  F3="$(facts)"
  N2="$(get "$F3" list_total)"
  SOON2="$(get "$F3" list_soon)"
  FUT2="$(get "$F3" list_future)"
  HIT2="$(find_list_title "$TITLE")"
  CARD2="$(card_of "$TITLE")"
  echo "[confirm #$i] 重启后清单：共 $N2 项，标题命中 $HIT2"
  echo "[confirm #$i] 重启后卡片：$CARD2"
  if [ "$N2" != "$N1" ] || [ "$HIT2" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "重启后清单 $N1→$N2，标题命中 $HIT2" lost
    echo "[confirm #$i] 丢失：重启后清单对不上"
    continue
  fi
  case "$CARD2" in
    *"$TITLE"*"任务"*"明天 17:00"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "重启后卡片字段变了：$CARD2" lost
      echo "[confirm #$i] 丢失：重启后卡片字段变了"
      continue
      ;;
  esac

  # ---- 重启后：概览 ----
  if ! goto_page '概览'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到概览页" setup_fail
    echo "[confirm #$i] 准备失败：切不到概览页"
    continue
  fi
  OV="$(fact ov_next)"
  echo "[confirm #$i] 概览：接下来 $OV（清单 即将到期 $SOON2 + 未来 $FUT2）"

  # ---- 重启后：日历 ----
  if ! goto_page '日历'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到日历页" setup_fail
    echo "[confirm #$i] 准备失败：切不到日历页"
    continue
  fi
  FC="$(facts)"
  CE="$(get "$FC" cal_exam)"
  CT="$(get "$FC" cal_task)"
  CP="$(get "$FC" cal_personal)"
  TP="$(tomorrow_prefix)"
  tap_label "$TP" 1 >/dev/null 2>&1
  sleep 1.7
  PANEL="$(has_label 'Scrim')"
  DAYHIT="$(has_label "$TITLE")"
  DAYCARD="$(card_of "$TITLE")"
  DAYTOT="$(fact cal_day_total)"
  echo "[confirm #$i] 日历：图例 考试 $CE 任务 $CT 个人 $CP；明天($TP) 底表弹开=$PANEL 共 $DAYTOT 项 命中=$DAYHIT"
  echo "[confirm #$i] 日历卡片：$DAYCARD"
  dev input keyevent 4 >/dev/null 2>&1
  sleep 1.0

  # ---- 重启后：消息 ----
  if ! goto_page '消息'; then
    record "$i" "$BASE" "$SEEN" "重启后切不到消息页" setup_fail
    echo "[confirm #$i] 准备失败：重启后切不到消息页"
    continue
  fi
  msg_top
  F4="$(facts)"
  P2="$(get "$F4" msg_pending)"
  D2="$(get "$F4" msg_processed)"
  STILL_PENDING="$(has_label "$IDENT")"
  echo "[confirm #$i] 重启后消息：待处理 $P2 / 已处理 $D2，原消息仍在待处理 $STILL_PENDING 处"
  if [ "$P2" != "$P1" ] || [ "$D2" != "$D1" ] || [ "$STILL_PENDING" != "0" ]; then
    record "$i" "$BASE" "$SEEN" "重启后消息 待处理$P2/已处理$D2，原消息仍在待处理 $STILL_PENDING 处" lost
    echo "[confirm #$i] 丢失：消息状态没保持"
    continue
  fi

  if ! open_processed_within 10; then
    record "$i" "$BASE" "$SEEN" "进不了已处理子页" setup_fail
    echo "[confirm #$i] 准备失败：已处理子页打不开"
    continue
  fi
  # 已处理卡片显示的是**转换后的标题**（去掉了「社团部长：」这类发送人前缀），
  # 而待处理卡片显示的是原消息正文。所以两边用的字符串不同：
  # 待处理搜 IDENT，已处理搜 TITLE。用同一个去搜，会得到"待处理没了、
  # 已处理也找不到"的假失败——本轮就踩了这一下。
  IN_PROCESSED="$(find_in_processed "$TITLE")"
  PROC_CARD="$(card_of "$TITLE")"
  echo "[confirm #$i] 已处理子页命中标题 $IN_PROCESSED：$PROC_CARD"
  if [ "$IN_PROCESSED" = "0" ]; then
    record "$i" "$BASE" "$SEEN" "待处理没了、已处理里也找不到这条" lost
    echo "[confirm #$i] 丢失：身份不在已处理"
    continue
  fi
  case "$PROC_CARD" in
    *"已转为清单"*) ;;
    *)
      record "$i" "$BASE" "$SEEN" "已处理卡片状态不是「已转为清单」：$PROC_CARD" lost
      echo "[confirm #$i] 丢失：已处理卡片状态不对"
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
    echo "[confirm #$i] 通过：先确认不写库、确认后恰好一条、强杀后仍在、三页一致"
  else
    record "$i" "$BASE" "$SEEN" "$REASON" inconsistent
    echo "[confirm #$i] 三页不一致：$REASON"
  fi
done

echo "=== confirm 完成 ==="
summarize "$TSV"
