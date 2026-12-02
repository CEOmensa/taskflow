#!/usr/bin/env bash
# 设备侧数字比较探针：编译 → 部署到 /data/local/tmp → 运行 → 删除。
#
# 用途：验证 `SpoolContent.same` 在**真实 Android 系统 org.json** 上的判定，
#       因为 JVM 单元测试用的 org.json 保留精度，复现不了这条缺陷。
#
# 用法：
#   tools/numeric_probe/run.sh              # 用当前 adb 默认设备
#   ADB_SERIAL=emulator-5554 tools/numeric_probe/run.sh
#
# 前置：`build/app/tmp/kotlin-classes/debug` 里有编译好的 SpoolContent
#       （`flutter build apk --debug` 或 `./android/gradlew :app:compileDebugKotlin` 产出）。
#
# 不碰什么：不安装/启动/停止应用，不读不写应用的任何目录，不改通知监听设置，
#           不触碰模拟器上保留的旧队列复现场景。只在 /data/local/tmp 放一个 dex，跑完删。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

ANDROID_SDK="${ANDROID_HOME:-$HOME/dev/toolchain/android-sdk}"
JDK="${JAVA_HOME:-$HOME/dev/toolchain/jdk17}"
# adb 与它的 -s 参数必须分开成两个 argv：拼成一个字符串再引号包起来，
# 整个 "adb -s emulator-5554" 会被当成一个可执行文件名，报 command not found。
ADB=("$ANDROID_SDK/platform-tools/adb")
if [ -n "${ADB_SERIAL:-}" ]; then
  ADB+=("-s" "$ADB_SERIAL")
fi

STATE="$("${ADB[@]}" get-state 2>/dev/null || true)"
if [ "$STATE" != "device" ]; then
  echo "没有可用的 adb 设备（ADB_SERIAL=${ADB_SERIAL:-<默认>}，state=${STATE:-none}）" >&2
  echo "先跑 $ANDROID_SDK/platform-tools/adb devices 确认；多设备时用 ADB_SERIAL=<serial> 指定。" >&2
  exit 2
fi

CLASSES="$ROOT/build/app/tmp/kotlin-classes/debug"
TARGET="$CLASSES/cn/edu/cumt/taskflow"
OUT="$ROOT/build/numeric_probe"
DEX_NAME="taskflow_numeric_probe.dex"

if [ ! -f "$TARGET/SpoolContent.class" ]; then
  echo "找不到 $TARGET/SpoolContent.class" >&2
  echo "先编译一次：cd android && ./gradlew :app:compileDebugKotlin" >&2
  exit 2
fi

BUILD_TOOLS="$(ls -d "$ANDROID_SDK"/build-tools/* | sort -V | tail -1)"
PLATFORM_JAR="$(ls -d "$ANDROID_SDK"/platforms/android-*/android.jar | sort -V | tail -1)"
KOTLIN_STDLIB="$(find "$HOME/.gradle/caches" -name 'kotlin-stdlib-2*.jar' \
  ! -name '*sources*' 2>/dev/null | sort -V | tail -1)"

if [ -z "$KOTLIN_STDLIB" ]; then
  echo "找不到 kotlin-stdlib jar（探针需要它来解析 Intrinsics/Charsets）" >&2
  exit 2
fi

rm -rf "$OUT"
mkdir -p "$OUT"

# javac / d8 是 Windows 程序：Git Bash 的 /c/... 路径它们不认，统一转成 C:/...
win() { cygpath -m "$1" 2>/dev/null || printf '%s' "$1"; }
W_PLATFORM_JAR="$(win "$PLATFORM_JAR")"
W_CLASSES="$(win "$CLASSES")"
W_OUT="$(win "$OUT")"
W_STDLIB="$(win "$KOTLIN_STDLIB")"
W_SOURCE="$(win "$ROOT/tools/numeric_probe/NumericProbe.java")"


echo "== 编译探针 =="
"$JDK/bin/javac" -encoding UTF-8 -source 17 -target 17 \
  -cp "$W_PLATFORM_JAR;$W_CLASSES" -d "$W_OUT" \
  "$W_SOURCE"

echo "== 打成 dex（含 SpoolContent 与 kotlin-stdlib）=="
D8="$BUILD_TOOLS/d8"
[ -f "$D8" ] || D8="$BUILD_TOOLS/d8.bat"
PROGRAM=()
for f in "$OUT"/*.class "$TARGET"/SpoolContent*.class; do PROGRAM+=("$(win "$f")"); done
# d8 用 JAVA_HOME 找 java；它把提示写在 stdout，所以先把输出收进日志，
# 只有失败时才打出来，免得把 Kotlin 版本告警刷满屏。
export JAVA_HOME="$JDK"
if ! "$D8" --min-api 24 --lib "$W_PLATFORM_JAR" --output "$W_OUT" \
    "${PROGRAM[@]}" "$W_STDLIB" >"$OUT/d8.log" 2>&1; then
  tail -20 "$OUT/d8.log" >&2
  exit 2
fi

echo "== 部署到 /data/local/tmp 并运行 =="
echo "设备：$("${ADB[@]}" get-serialno)（Android $("${ADB[@]}" shell getprop ro.build.version.release | tr -d '\r') / API $("${ADB[@]}" shell getprop ro.build.version.sdk | tr -d '\r')）"
export MSYS_NO_PATHCONV=1
"${ADB[@]}" push "$(win "$OUT/classes.dex")" "/data/local/tmp/$DEX_NAME" >/dev/null
set +e
"${ADB[@]}" shell "CLASSPATH=/data/local/tmp/$DEX_NAME app_process /system/bin NumericProbe"
STATUS=$?
set -e
"${ADB[@]}" shell "rm -f /data/local/tmp/$DEX_NAME"

if [ "$STATUS" -ne 0 ]; then
  echo "探针失败（exit=$STATUS）" >&2
fi
exit "$STATUS"
