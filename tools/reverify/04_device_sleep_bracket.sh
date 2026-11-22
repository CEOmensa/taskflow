#!/bin/bash
# 精确夹逼：在设备侧同一条 shell 内完成 tap → sleep d → force-stop
# （adb 往返与 input 启动开销都在 tap 之前，不再污染 tap→kill 的间隔）
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DB="/data/data/$PKG/databases/taskflow.db"
OUT=/c/Temp/tfverify2/bracket
mkdir -p "$OUT"
fp() { "$A" exec-out cat "$DB" | sha256sum | cut -d' ' -f1; }

printf "devsleep_ms\ttrial\tcmd_ms\tfp_changed\n" > "$OUT/result.tsv"

for d in 0.05 0.10 0.20 0.30; do
  for k in 1 2 3; do
    tag="s${d}_${k}"
    "$A" shell pm clear "$PKG" >/dev/null 2>&1
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_A.png"
    f0=$(fp)
    t0=$(date +%s%3N)
    "$A" shell "input tap 143 1389; sleep $d; am force-stop $PKG" >/dev/null 2>&1
    t1=$(date +%s%3N)
    sleep 1
    f1=$(fp)
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_C.png"
    ch="same"; [ "$f0" != "$f1" ] && ch="changed"
    printf "%s\t%s\t%s\t%s\n" "$d" "$k" "$((t1-t0))" "$ch" >> "$OUT/result.tsv"
    echo "$tag: cmd=$((t1-t0))ms fp=$ch"
  done
done
echo "=== DONE ==="
cat "$OUT/result.tsv"
