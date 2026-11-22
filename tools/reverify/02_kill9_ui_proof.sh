#!/bin/bash
# 精确证明：UI 已生效（绿勾）但被 kill -9 后的数据丢失
# kill 是 shell 内建，几乎零延迟；用设备侧 sleep 控制精确时点
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DB="/data/data/$PKG/databases/taskflow.db"
OUT=/c/Temp/tfverify2/proof2
mkdir -p "$OUT"
fp() { "$A" exec-out cat "$DB" | sha256sum | cut -d' ' -f1; }

for k in 1 2 3 4 5 6; do
  tag="q$k"
  "$A" shell pm clear "$PKG" >/dev/null 2>&1
  "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
  "$A" exec-out screencap -p > "$OUT/${tag}_A.png"
  f0=$(fp)
  PID=$("$A" shell pidof "$PKG" | tr -d '\r')
  "$A" shell "rm -f /data/local/tmp/proof.png; input tap 143 1389; (screencap -p /data/local/tmp/proof.png &); sleep 0.03; kill -9 $PID" >/dev/null 2>&1
  sleep 1
  f1=$(fp)
  "$A" exec-out cat /data/local/tmp/proof.png > "$OUT/${tag}_during.png" 2>/dev/null
  "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
  "$A" exec-out screencap -p > "$OUT/${tag}_C.png"
  ch="same"; [ "$f0" != "$f1" ] && ch="changed"
  echo "$tag: pid=$PID fp=$ch"
done
echo "=== DONE ==="
