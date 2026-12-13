#!/usr/bin/env bash
#
# TaskFlow 设备测试（隔离包）—— 只碰 cn.edu.cumt.taskflow.devtest
# ---------------------------------------------------------------------------
# 为什么要有这个脚本：
#   2026-12-03 那次数据丢失，是因为直接跑了
#     flutter test integration_test/... -d emulator-5554
#   而 `flutter test` 的 --uninstall 默认是 true，收尾时把整个应用卸载了，
#   /data/data/<包> 连库带附件一起没了。
#
#   所以这里不用 `flutter test -d`。流程是：
#     构建 → **核对产物包名** → 安装 → 铺测试数据 → am start → 抓日志
#   全程不卸载，除非显式给 --uninstall-after。
#
# 三重防护（缺一不可）：
#   1. 包名：debug 构建带 .devtest 后缀，物理上不可能是正式包；
#   2. 脚本：装包前用 aapt2 核对产物 applicationId，不是 devtest 就中止；
#   3. 前后比对：记录正式包 pm path 与数据目录指纹，跑完再比，不一致就报错。
#
# 用法：
#   tools/device_test.sh <target.dart> [选项]
#     --serial <SN>        指定设备（默认 emulator-5554）
#     --uninstall-after    测试后卸载 **devtest** 包（默认不卸载）
#     --no-build           跳过构建，直接用现有 app-debug.apk
#     --allow-non-avd      允许在非模拟器上跑（默认拒绝）
#
# 产物：build/devtest/it_<时间戳>.log
# ---------------------------------------------------------------------------
set -euo pipefail
export MSYS2_ARG_CONV_EXCL='*'

PROD_PKG="cn.edu.cumt.taskflow"
TEST_PKG="cn.edu.cumt.taskflow.devtest"

cd "$(dirname "$0")/.."
ROOT="$PWD"

TARGET=""
SERIAL="emulator-5554"
UNINSTALL_AFTER=0
DO_BUILD=1
ALLOW_NON_AVD=0
NO_MODEL=0

while [ $# -gt 0 ]; do
  case "$1" in
    --serial) SERIAL="$2"; shift 2 ;;
    --uninstall-after) UNINSTALL_AFTER=1; shift ;;
    --no-build) DO_BUILD=0; shift ;;
    --allow-non-avd) ALLOW_NON_AVD=1; shift ;;
    --no-model) NO_MODEL=1; shift ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    *) TARGET="$1"; shift ;;
  esac
done

if [ -z "$TARGET" ]; then
  echo "缺少 target：tools/device_test.sh integration_test/xxx_test.dart" >&2
  exit 2
fi
[ -f "$TARGET" ] || { echo "target 不存在：$TARGET" >&2; exit 2; }

# ---- 工具链 ---------------------------------------------------------------
SDK_DIR=""
if [ -f android/local.properties ]; then
  SDK_DIR=$(grep -E '^sdk\.dir=' android/local.properties | head -1 | cut -d= -f2- | tr -d '\r')
fi
[ -n "$SDK_DIR" ] || SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
[ -d "$SDK_DIR" ] || { echo "找不到 Android SDK（android/local.properties 或 ANDROID_HOME）" >&2; exit 1; }
export ANDROID_HOME="$SDK_DIR" ANDROID_SDK_ROOT="$SDK_DIR"

ADB="$SDK_DIR/platform-tools/adb.exe"
[ -x "$ADB" ] || ADB="$SDK_DIR/platform-tools/adb"
FLUTTER="${FLUTTER:-flutter}"
command -v "$FLUTTER" >/dev/null 2>&1 || FLUTTER="$HOME/dev/toolchain/flutter/bin/flutter"
# Gradle 需要 java。这台机器上 JDK 不在 PATH 里，构建会直接报
# "Please set the JAVA_HOME variable"，而且发生在 flutter build 内部，
# 看不出是环境问题。给一个本地兜底，找不到才让 flutter 自己报错。
if [ -z "${JAVA_HOME:-}" ] && [ -x "$HOME/dev/toolchain/jdk17/bin/java" ]; then
  export JAVA_HOME="$HOME/dev/toolchain/jdk17"
fi
if [ -n "${JAVA_HOME:-}" ]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi
BT=$(ls -1 "$SDK_DIR/build-tools" 2>/dev/null | sort -V | tail -1)
AAPT2="$SDK_DIR/build-tools/$BT/aapt2.exe"
[ -x "$AAPT2" ] || AAPT2="$SDK_DIR/build-tools/$BT/aapt2"

mkdir -p build/devtest
STAMP=$(date +%Y%m%d_%H%M%S)
LOG="build/devtest/it_${STAMP}.log"

# ---- 1. 设备核对 ----------------------------------------------------------
echo "== 1. 设备核对 =="
DEVS=$("$ADB" devices | awk 'NR>1 && $2=="device" {print $1}')
if ! echo "$DEVS" | grep -qx "$SERIAL"; then
  echo "❌ 目标设备 $SERIAL 不在线。当前在线：$(echo "$DEVS" | tr '\n' ' ')" >&2
  exit 1
fi
IS_QEMU=$("$ADB" -s "$SERIAL" shell getprop ro.kernel.qemu 2>/dev/null | tr -d '\r')
AVD_NAME=$("$ADB" -s "$SERIAL" shell getprop ro.boot.qemu.avd_name 2>/dev/null | tr -d '\r')
SDK_INT=$("$ADB" -s "$SERIAL" shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r')
ABI=$("$ADB" -s "$SERIAL" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r')
MODEL=$("$ADB" -s "$SERIAL" shell getprop ro.product.model 2>/dev/null | tr -d '\r')

if [ "$IS_QEMU" != "1" ] && [ "$ALLOW_NON_AVD" != "1" ]; then
  echo "❌ $SERIAL 不是模拟器（ro.kernel.qemu=$IS_QEMU）。真机需要显式 --allow-non-avd。" >&2
  exit 1
fi

echo "   序列号：$SERIAL"
echo "   类型  ：$( [ "$IS_QEMU" = "1" ] && echo "模拟器 ${AVD_NAME:-<未命名>}" || echo "物理设备 $MODEL" )"
echo "   系统  ：API $SDK_INT / $ABI"

# ---- 2. 正式包基线指纹（跑完要再比一次） ----------------------------------
echo "== 2. 记录正式包基线（只读，不改动） =="
# 必须精确匹配：`pm list packages <参数>` 是**子串**匹配，
# 传 cn.edu.cumt.taskflow 会把 cn.edu.cumt.taskflow.devtest 也列出来，
# 基线就会把测试包当成正式包，前后比对等于没比。
PROD_PRESENT=$("$ADB" -s "$SERIAL" shell "pm list packages" 2>/dev/null | tr -d '\r' | grep -x "package:$PROD_PKG" || true)
if [ -n "$PROD_PRESENT" ]; then
  PROD_PATH=$("$ADB" -s "$SERIAL" shell pm path "$PROD_PKG" 2>/dev/null | tr -d '\r' | head -1)
  PROD_DIR_META=$("$ADB" -s "$SERIAL" shell "ls -ld /data/data/$PROD_PKG 2>/dev/null" | tr -d '\r')
  echo "   已安装：$PROD_PATH"
  echo "   目录  ：$PROD_DIR_META"
else
  PROD_PATH="<未安装>"; PROD_DIR_META="<无目录>"
  echo "   正式包未安装（这本身也是一种基线）"
fi

# ---- 3. 构建 --------------------------------------------------------------
APK="build/app/outputs/flutter-apk/app-debug.apk"
if [ "$DO_BUILD" = "1" ]; then
  echo "== 3. 构建 debug 测试包（app id 必须带 .devtest） =="
  echo "   flutter build apk --debug --target=$TARGET"
  echo "   --dart-define=APP_ID=$TEST_PKG"
  "$FLUTTER" build apk --debug \
    --target="$TARGET" \
    --dart-define="APP_ID=$TEST_PKG" \
    --android-project-arg disable-abi-filtering=true \
    --android-project-arg llm.abis=x86_64 2>&1 | tail -4
else
  echo "== 3. 跳过构建（--no-build） =="
fi
[ -f "$APK" ] || { echo "❌ 产物不存在：$APK" >&2; exit 1; }

# ---- 4. 核对产物包名（硬闸门） --------------------------------------------
echo "== 4. 核对产物 applicationId =="
APK_ID=$("$AAPT2" dump badging "$APK" 2>/dev/null | grep -m1 "^package:" | sed -E "s/^package: name='([^']+)'.*/\1/")
echo "   APK 实际包名：$APK_ID"
if [ "$APK_ID" != "$TEST_PKG" ]; then
  echo "❌ 中止：产物包名不是 $TEST_PKG。" >&2
  echo "   如果它等于 $PROD_PKG，装上去会覆盖正式包，直接违反隔离要求。" >&2
  exit 1
fi
APK_SHA=$(sha256sum "$APK" | awk '{print toupper($1)}')
APK_BYTES=$(wc -c < "$APK" | tr -d ' ')
echo "   字节：$APK_BYTES"
echo "   SHA-256：$APK_SHA"

# ---- 5. 安装（只装 devtest） ----------------------------------------------
echo "== 5. 安装 =="
"$ADB" -s "$SERIAL" install -r "$APK" 2>&1 | tail -2

# adb root 会重启 adbd，Windows 上 daemon 偶尔整个掉线（表现为
# "cannot connect to daemon at tcp:5037"）。掉线就让脚本直接失败，
# 而不是带着半截状态继续往下走——但先尝试自己救一次。
ensure_adb() {
  local i
  for i in 1 2 3 4 5; do
    if "$ADB" -s "$SERIAL" shell true >/dev/null 2>&1; then
      return 0
    fi
    echo "   adb 掉线，重启 daemon（第 $i 次）..."
    "$ADB" kill-server >/dev/null 2>&1 || true
    sleep 2
    "$ADB" start-server >/dev/null 2>&1 || true
    sleep 2
  done
  echo "❌ adb 反复掉线，中止（不做任何后续操作）" >&2
  return 1
}
"$ADB" root >/dev/null 2>&1 || true
ensure_adb
"$ADB" -s "$SERIAL" wait-for-device
sleep 2
ensure_adb

UID_N=$("$ADB" -s "$SERIAL" shell "cmd package list packages -U" | tr -d '\r' \
  | awk -v p="package:$TEST_PKG" '$1==p {sub("uid:","",$2); print $2}')
if [ -z "$UID_N" ]; then
  echo "❌ 装完之后查不到 $TEST_PKG 的 uid，中止" >&2
  exit 1
fi
echo "   $TEST_PKG uid=$UID_N"

# ---- 6. 铺测试数据（只写 devtest 私有目录） --------------------------------
echo "== 6. 铺测试模型（写 /data/data/$TEST_PKG/files/ai_local） =="
ensure_adb
ASSET_DIR="build/devtest/assets"
mkdir -p "$ASSET_DIR"

if [ "$NO_MODEL" = "1" ]; then
  echo "   --no-model：本轮不铺模型，并清掉 devtest 目录里已有的模型"
  echo "   （只为验证「未导入」状态；只删 $TEST_PKG 自己的文件）"
  "$ADB" -s "$SERIAL" shell "am force-stop $TEST_PKG || true"
  "$ADB" -s "$SERIAL" shell "rm -rf /data/data/$TEST_PKG/files/ai_local"
  "$ADB" -s "$SERIAL" shell "ls -l /data/data/$TEST_PKG/files/ 2>&1 | head -5"
else
MODEL_SRC="D:/ai-models/Qwen3.5-0.8B-Q4_K_M.gguf"
[ -f "$MODEL_SRC" ] || { echo "❌ 找不到模型原件 $MODEL_SRC" >&2; exit 1; }
MODEL_BYTES=$(wc -c < "$MODEL_SRC" | tr -d ' ')
MODEL_SHA=$(sha256sum "$MODEL_SRC" | awk '{print toupper($1)}')

if [ ! -f "$ASSET_DIR/model.gguf" ] || [ "$(wc -c < "$ASSET_DIR/model.gguf" | tr -d ' ')" != "$MODEL_BYTES" ]; then
  echo "   复制模型到宿主暂存区（$MODEL_BYTES 字节）..."
  cp "$MODEL_SRC" "$ASSET_DIR/model.gguf"
fi
cat > "$ASSET_DIR/ai_local_model.json" <<EOF
{"fileName":"model.gguf","displayName":"qwen35-0.8b.gguf","bytes":$MODEL_BYTES,"importedAt":"$(date -u +%Y-%m-%dT%H:%M:%S.000)","architecture":"qwen35","modelName":"Qwen3.5 0.8B","contextLength":262144}
EOF
echo "   模型 SHA-256：$MODEL_SHA"

"$ADB" -s "$SERIAL" shell "am force-stop $TEST_PKG || true"
"$ADB" -s "$SERIAL" shell "mkdir -p /data/data/$TEST_PKG/files/ai_local && chmod 700 /data/data/$TEST_PKG/files"
"$ADB" -s "$SERIAL" push "$ASSET_DIR/ai_local_model.json" "/data/data/$TEST_PKG/files/ai_local/ai_local_model.json" >/dev/null
if [ "$("$ADB" -s "$SERIAL" shell "stat -c %s /data/data/$TEST_PKG/files/ai_local/model.gguf 2>/dev/null" | tr -d '\r')" != "$MODEL_BYTES" ]; then
  echo "   推送模型（532 MB，需要一会儿）..."
  "$ADB" -s "$SERIAL" push "$ASSET_DIR/model.gguf" "/data/data/$TEST_PKG/files/ai_local/model.gguf" >/dev/null
fi
"$ADB" -s "$SERIAL" shell "chown -R $UID_N:$UID_N /data/data/$TEST_PKG && restorecon -R /data/data/$TEST_PKG >/dev/null 2>&1"
"$ADB" -s "$SERIAL" shell "ls -l /data/data/$TEST_PKG/files/ai_local/"
fi

# ---- 7. 启动并抓日志 ------------------------------------------------------
echo "== 7. 启动（am start，不经过 flutter test，不会触发卸载） =="
ensure_adb
"$ADB" -s "$SERIAL" logcat -c
"$ADB" -s "$SERIAL" shell "am start -n $TEST_PKG/cn.edu.cumt.taskflow.MainActivity" >/dev/null
echo "   日志：$LOG"
"$ADB" -s "$SERIAL" logcat -v time > "$LOG" 2>&1 &
LOGCAT_PID=$!

# logcat 自己永远不退出，所以要有人替它收工：integration_test 跑完会打印
# `+N: All tests passed` 或 `Some tests failed`，看到这两句就停。
# 不加这段，脚本会一直挂着，收尾的正式包核对也不会执行（要人肉 Ctrl-C）。
WAITED=0
while [ "$WAITED" -lt 360 ]; do
  if grep -qE "All tests passed|Some tests failed" "$LOG" 2>/dev/null; then
    # 给收尾日志（清理、文件写入）留几秒落盘时间
    sleep 5
    break
  fi
  sleep 10
  WAITED=$((WAITED + 1))
done
if [ "$WAITED" -ge 360 ]; then
  echo "⚠️ 等了 60 分钟没看到测试结果，按超时收工（结论记「无有效结论」）" >&2
fi
kill "$LOGCAT_PID" 2>/dev/null || true
wait "$LOGCAT_PID" 2>/dev/null || true
echo "   抓日志结束，共 $(wc -l < "$LOG" | tr -d ' ') 行"

# 收尾检查放在 trap 里，这样中途打断也能核对正式包没被动过。
check_prod_untouched() {
  echo
  echo "== 收尾核对：正式包是否被动过 =="
  # `|| true` 是必需的：脚本是 `set -euo pipefail`，正式包未安装时
  # `pm path` 返回非 0，管道也会非 0，命令替换的失败会让整个脚本在这里
  # 直接退出（trap 里也照退），导致"收尾核对"只打出标题就没了下文、
  # 退出码变成 1（2026-12-05 实测）。
  NOW_PATH=$("$ADB" -s "$SERIAL" shell pm path "$PROD_PKG" 2>/dev/null | tr -d '\r' | head -1 || true)
  [ -n "$NOW_PATH" ] || NOW_PATH="<未安装>"
  NOW_DIR=$("$ADB" -s "$SERIAL" shell "ls -ld /data/data/$PROD_PKG 2>/dev/null" | tr -d '\r' || true)
  [ -n "$NOW_DIR" ] || NOW_DIR="<无目录>"
  echo "   安装路径：$NOW_PATH"
  echo "   数据目录：$NOW_DIR"
  if [ "$NOW_PATH" != "$PROD_PATH" ] || [ "$NOW_DIR" != "$PROD_DIR_META" ]; then
    echo "❌ 正式包状态与基线不一致！基线：$PROD_PATH / $PROD_DIR_META" >&2
  else
    echo "✅ 正式包与基线一致，未被触碰"
  fi
  if [ "$UNINSTALL_AFTER" = "1" ]; then
    echo "== 按 --uninstall-after 卸载测试包 =="
    "$ADB" -s "$SERIAL" uninstall "$TEST_PKG" 2>&1 | tail -1
    echo "   （只卸载 $TEST_PKG）"
  else
    echo "== 测试包保留在设备上（未卸载） =="
  fi
}
trap check_prod_untouched EXIT
