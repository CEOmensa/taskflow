#!/usr/bin/env bash
#
# TaskFlow APK 构建脚本
# ---------------------------------------------------------------------------
# 存在的意义：`flutter build apk --release` 在缺少 key.properties 时会被
# Gradle 直接拦下（见 android/app/build.gradle.kts）。这个脚本负责
# 判断该走哪种签名模式、把对应参数传进去，并在构建后核对证书指纹。
#
# 用法：
#   ./tools/build_apk.sh              # 自动判断：有 keystore 走正式，否则内部测试
#   ./tools/build_apk.sh --formal     # 强制正式签名（缺 keystore 直接失败）
#   ./tools/build_apk.sh --internal   # 强制内部测试签名（产物带 -internal 后缀）
#
# 产物写入 dist/：
#   TaskFlow-v<版本>-release.apk    正式签名
#   TaskFlow-v<版本>-internal.apk   内部测试签名（不可用于发布）
# ---------------------------------------------------------------------------
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"

MODE="auto"
for arg in "$@"; do
  case "$arg" in
    --formal) MODE="formal" ;;
    --internal) MODE="internal" ;;
    -h|--help)
      sed -n '2,20p' "$0"
      exit 0
      ;;
    *)
      echo "未知参数：$arg（可用 --formal / --internal）" >&2
      exit 2
      ;;
  esac
done

# ---- 版本号 ---------------------------------------------------------------
VERSION=$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/^version:[[:space:]]*//' | tr -d '[:space:]')
VERSION_NAME=${VERSION%%+*}
VERSION_CODE=${VERSION##*+}
if [ -z "$VERSION_NAME" ]; then
  echo "无法从 pubspec.yaml 读出版本号" >&2
  exit 1
fi

# ---- 签名模式 -------------------------------------------------------------
HAS_KEYSTORE=0
[ -f android/key.properties ] && HAS_KEYSTORE=1

if [ "$MODE" = "auto" ]; then
  if [ "$HAS_KEYSTORE" = "1" ]; then MODE="formal"; else MODE="internal"; fi
fi

if [ "$MODE" = "formal" ] && [ "$HAS_KEYSTORE" = "0" ]; then
  echo "❌ 要求正式签名，但 android/key.properties 不存在。" >&2
  echo "   参考 docs/release_signing.md 生成 keystore 后再试。" >&2
  exit 1
fi

if [ "$MODE" = "internal" ]; then
  # 用 flutter 的 --android-project-arg 直接透传 -P，比环境变量可靠：
  # ORG_GRADLE_PROJECT_* 在复用 Gradle daemon 时不一定能被重新读取。
  #
  # disable-abi-filtering 是必需的，不是可选优化：不加它，Flutter 插件会把
  # abiFilters 改写成 [arm64-v8a, armeabi-v7a, x86_64]，externalNativeBuild
  # 就会连 32 位也编一遍，而这台机器上 clang 编 armeabi-v7a 的 llama.cpp
  # unity 文件会直接崩（BUILD FAILED，无 C++ 报错）。本项目不发 32 位包。
  GRADLE_ARGS=(--android-project-arg allowDebugSigning=true
               --android-project-arg disable-abi-filtering=true)
  echo "==> 内部测试构建（debug 证书，产物不可发布）"
  OUT_NAME="TaskFlow-v${VERSION_NAME}-internal.apk"
else
  GRADLE_ARGS=(--android-project-arg disable-abi-filtering=true)
  echo "==> 正式构建（使用 android/key.properties 指定的证书）"
  OUT_NAME="TaskFlow-v${VERSION_NAME}-release.apk"
fi

# ---- 工具链定位（必须在构建前完成，flutter 依赖 ANDROID_HOME） ------------
SDK_DIR=""
if [ -f android/local.properties ]; then
  SDK_DIR=$(grep -E '^sdk\.dir=' android/local.properties | head -1 | cut -d= -f2- | tr -d '\r')
fi
[ -n "$SDK_DIR" ] || SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$SDK_DIR" ] || [ ! -d "$SDK_DIR" ]; then
  echo "❌ 找不到 Android SDK。请在 android/local.properties 里写 sdk.dir=...，或设置 ANDROID_HOME。" >&2
  exit 1
fi
export ANDROID_HOME="$SDK_DIR"
export ANDROID_SDK_ROOT="$SDK_DIR"

if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
  for cand in \
    "$HOME/dev/toolchain/jdk17" \
    "/c/Program Files/Android/Android Studio/jbr" \
    "/Applications/Android Studio.app/Contents/jbr/Contents/Home" \
    "$(dirname "$(dirname "$(readlink -f "$(command -v java 2>/dev/null || echo /nonexistent)")")" 2>/dev/null)"
  do
    if [ -n "$cand" ] && [ -x "$cand/bin/java" ]; then
      export JAVA_HOME="$cand"
      break
    fi
  done
fi
[ -n "${JAVA_HOME:-}" ] && export PATH="$JAVA_HOME/bin:$PATH"

# ---- 构建 -----------------------------------------------------------------
# 兼容 bash 3.2（macOS 自带）：空数组展开在 set -u 下会报未绑定变量。
flutter build apk --release ${GRADLE_ARGS[@]+"${GRADLE_ARGS[@]}"}

SRC="build/app/outputs/flutter-apk/app-release.apk"
if [ ! -f "$SRC" ]; then
  echo "构建产物不存在：$SRC" >&2
  exit 1
fi

mkdir -p dist
DEST="dist/$OUT_NAME"
cp "$SRC" "$DEST"

BUILD_TOOLS_DIR=""
if [ -d "$SDK_DIR/build-tools" ]; then
  BT_VERSION=$(ls -1 "$SDK_DIR/build-tools" | sort -V | tail -1)
  BUILD_TOOLS_DIR="$SDK_DIR/build-tools/$BT_VERSION"
fi

# ---- 产物信息 -------------------------------------------------------------
echo
echo "---- 产物 ------------------------------------------------------------"
# 用精确字节数而不是 ls -lh：README 与发布记录里写的是字节，
# 55M 这种取整值没法用来核对是不是同一个包（1.0.3 与 1.0.4 字节数恰好相同）。
BYTES=$(wc -c < "$DEST" | tr -d ' ')
echo "文件：  $DEST"
echo "大小：  $BYTES 字节（$(awk -v b="$BYTES" 'BEGIN{printf "%.1f", b/1048576}') MB）"
echo "版本：  $VERSION_NAME ($VERSION_CODE)"

if [ -n "$BUILD_TOOLS_DIR" ] && [ -f "$BUILD_TOOLS_DIR/aapt2.exe" ]; then
  AAPT2="$BUILD_TOOLS_DIR/aapt2.exe"
elif [ -n "$BUILD_TOOLS_DIR" ] && [ -f "$BUILD_TOOLS_DIR/aapt2" ]; then
  AAPT2="$BUILD_TOOLS_DIR/aapt2"
else
  AAPT2=""
fi
if [ -n "$AAPT2" ]; then
  # 分隔符用 | —— 包名和标签里可能出现 /，用 / 会把 sed 表达式截断。
  "$AAPT2" dump badging "$DEST" 2>/dev/null \
    | grep -E "^package:" \
    | head -1 \
    | sed -E "s|^package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'.*|包名：  \1\n版本码：\2\n版本名：\3|" \
    || true
fi

if [ -z "$JAVA_HOME" ] || [ -z "$BUILD_TOOLS_DIR" ]; then
  echo "⚠️  未找到 JDK 或 build-tools，跳过签名校验。"
else
  if [ -f "$BUILD_TOOLS_DIR/apksigner.bat" ]; then
    APKSIGNER="$BUILD_TOOLS_DIR/apksigner.bat"
  else
    APKSIGNER="$BUILD_TOOLS_DIR/apksigner"
  fi
  CERTS=$("$APKSIGNER" verify --print-certs "$DEST" 2>/dev/null || true)
  SUBJECT=$(echo "$CERTS" | grep -m1 "certificate DN" | sed -E 's/.*certificate DN: //')
  SHA=$(echo "$CERTS" | grep -m1 "certificate SHA-256 digest" | sed -E 's/.*digest: //')
  echo "签名：  ${SUBJECT:-未知}"
  echo "证书：  ${SHA:-未知}"
  echo
  if [ "$MODE" = "internal" ]; then
    case "$SUBJECT" in
      *"Android Debug"*) echo "✅ 与内部测试模式一致（debug 证书）" ;;
      *) echo "⚠️  声明为内部测试，但证书不是 debug 证书，请确认。" ;;
    esac
  else
    case "$SUBJECT" in
      *"Android Debug"*)
        echo "❌ 正式模式却检出 debug 证书，停止分发！" >&2
        exit 1
        ;;
      *) echo "✅ 与正式模式一致（非 debug 证书）" ;;
    esac
  fi
fi

echo
echo "SHA-256："
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$DEST" | awk '{print toupper($1)}'
else
  shasum -a 256 "$DEST" | awk '{print toupper($1)}'
fi

echo
cat <<EOF
安装：
  adb install -r $DEST
EOF

if [ "$MODE" = "internal" ]; then
  cat <<'EOF'

注意：这是内部测试包。换用正式签名后，用户必须先卸载再安装，
      因为 Android 不允许不同证书的包互相覆盖。
EOF
fi
