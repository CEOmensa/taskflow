#!/bin/bash
#
# 安全导出设备文件（V2.8.1 R1 复验，安全要求 1–3）
# ---------------------------------------------------------------------------
# 这个脚本存在的唯一理由：**不许再把目标文件写成 0 字节**。
#
# 上一次复验里出过一次真事故：`adb push` 因为路径被 MSYS 改写而失败，
# 紧接着 `cat 缺失文件 > taskflow.db` 把 81 KB 的加密库截成了 0 字节。
# 所以这里立三条规矩，缺一条就不动目标文件：
#
#   1. 先确认源文件存在且大小 > 0；
#   2. 先写临时文件 temp.part，校验大小与 SHA-256；
#   3. 校验通过才 mv 成正式文件名。
#
# 用法：
#   ./10_safe_pull.sh <设备绝对路径> <宿主机目标路径>
#
# 退出码：0 成功；2 源文件不存在或为空；3 传输后校验不一致。
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'

ADB="${ADB:-/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe}"
SRC="$1"
DST="$2"

if [ -z "${SRC:-}" ] || [ -z "${DST:-}" ]; then
  echo "用法：$0 <设备绝对路径> <宿主机目标路径>" >&2
  exit 1
fi

# ---- 1. 源文件必须存在且非空（顺手把大小记下来做交叉核对）
REMOTE_SIZE="$("$ADB" shell "stat -c %s '$SRC' 2>/dev/null" | tr -d '\r')"
if [ -z "$REMOTE_SIZE" ] || [ "$REMOTE_SIZE" = "0" ]; then
  echo "拒绝导出：设备上不存在 $SRC 或大小为 0（读到 '${REMOTE_SIZE:-空}'）" >&2
  exit 2
fi

# ---- 2. 设备侧先算 SHA-256，宿主机拿到后必须一致
REMOTE_SHA="$("$ADB" shell "sha256sum '$SRC' 2>/dev/null | cut -d' ' -f1" | tr -d '\r')"

mkdir -p "$(dirname "$DST")"
TMP="$DST.part"
rm -f "$TMP"

# exec-out 直接拿字节流，不经过 adb shell 的换行转换
"$ADB" exec-out "cat '$SRC'" > "$TMP"

LOCAL_SIZE="$(stat -c %s "$TMP" 2>/dev/null || echo 0)"
if [ "$LOCAL_SIZE" != "$REMOTE_SIZE" ]; then
  echo "校验失败：大小不一致（设备 $REMOTE_SIZE，本地 $LOCAL_SIZE），已删除临时文件" >&2
  rm -f "$TMP"
  exit 3
fi

LOCAL_SHA="$(sha256sum "$TMP" | cut -d' ' -f1)"
if [ -n "$REMOTE_SHA" ] && [ "$LOCAL_SHA" != "$REMOTE_SHA" ]; then
  echo "校验失败：SHA-256 不一致（设备 $REMOTE_SHA，本地 $LOCAL_SHA）" >&2
  rm -f "$TMP"
  exit 3
fi

# ---- 3. 全部核对通过，才替换正式文件
mv -f "$TMP" "$DST"
echo "$(basename "$DST")	$LOCAL_SIZE	$LOCAL_SHA"
