#!/usr/bin/env bash
#
# TaskFlow 测试脚本
# ---------------------------------------------------------------------------
# 存在的意义：本机上 `HTTP_PROXY / HTTPS_PROXY` 是常驻的（代理软件），
# flutter_tester 启动时会用 WebSocket 连 127.0.0.1 上的测试端口，
# 一旦流量被代理接管就会得到：
#
#   Unable to connect to flutter_tester process:
#   WebSocketException: Invalid WebSocket upgrade request
#
# 于是**所有**用例都在 loading 阶段就失败，看着像代码崩了，其实一行代码都没跑。
# 这个脚本在启动 flutter test 前把代理变量摘掉，并显式声明 NO_PROXY。
#
# 用法：
#   ./tools/test.sh              # 全量
#   ./tools/test.sh test/inbox   # 只跑匹配路径
# ---------------------------------------------------------------------------
set -euo pipefail

cd "$(dirname "$0")/.."

unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY || true
export NO_PROXY="localhost,127.0.0.1,::1"
export no_proxy="localhost,127.0.0.1,::1"

if [ "$#" -gt 0 ]; then
  exec flutter test "$@"
else
  exec flutter test
fi
