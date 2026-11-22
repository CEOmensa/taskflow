#!/bin/bash
# 细粒度落盘窗口扫描：不做强杀前截图（避免 screencap 的 ~600ms 污染延时）
# tap → sleep d → force-stop → 重启 → 截图判定是否保留
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DB="/data/data/$PKG/databases/taskflow.db"
OUT=/c/Temp/tfverify2/sweep2
mkdir -p "$OUT"
fp() { "$A" exec-out cat "$DB" | sha256sum | cut -d' ' -f1; }

printf "sleep_ms\ttrial\ttap2kill_ms\tfp_changed\n" > "$OUT/result.tsv"

for d in 150 250 350 450 550; do
  for k in 1 2 3; do
    tag="d${d}_${k}"
    "$A" shell pm clear "$PKG" >/dev/null 2>&1
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_A.png"
    f0=$(fp)
    t0=$(date +%s%3N)
    "$A" shell input tap 143 1389 >/dev/null 2>&1
    sleep "$(awk "BEGIN{print $d/1000}")"
    "$A" shell am force-stop "$PKG" >/dev/null 2>&1
    t1=$(date +%s%3N)
    sleep 1
    f1=$(fp)
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_C.png"
    ch="same"; [ "$f0" != "$f1" ] && ch="changed"
    printf "%s\t%s\t%s\t%s\n" "$d" "$k" "$((t1-t0))" "$ch" >> "$OUT/result.tsv"
    echo "$tag: tap2kill=$((t1-t0))ms fp=$ch"
  done
done
echo "=== DONE ==="
cat "$OUT/result.tsv"
