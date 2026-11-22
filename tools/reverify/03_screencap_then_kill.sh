#!/bin/bash
# 延迟扫描：tap → 等待 delay → 截图(证明界面已生效) → 强杀 → 重启 → 截图
# 目的：找出「操作已生效」与「已落盘」之间的窗口，即 R1 的真实宽度
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DB="/data/data/$PKG/databases/taskflow.db"
OUT=/c/Temp/tfverify2/sweep
mkdir -p "$OUT"
fp() { "$A" exec-out cat "$DB" | sha256sum | cut -d' ' -f1; }
sz() { "$A" shell stat -c %s "$DB" | tr -d '\r'; }

printf "delay_ms\ttrial\ttap2kill_ms\tfp_changed\tsize_before\tsize_after\n" > "$OUT/result.tsv"

for d in 0 300 600 1000 1500; do
  for k in 1 2 3; do
    tag="d${d}_${k}"
    "$A" shell pm clear "$PKG" >/dev/null 2>&1
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_A.png"
    s0=$(sz); f0=$(fp)
    t0=$(date +%s%3N)
    "$A" shell input tap 143 1389 >/dev/null 2>&1
    if [ "$d" -gt 0 ]; then sleep "$(awk "BEGIN{print $d/1000}")"; fi
    # 先截图证明「界面已生效」，再强杀
    "$A" exec-out screencap -p > "$OUT/${tag}_B.png"
    "$A" shell am force-stop "$PKG" >/dev/null 2>&1
    t1=$(date +%s%3N)
    sleep 1
    s1=$(sz); f1=$(fp)
    "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
    sleep 4
    "$A" exec-out screencap -p > "$OUT/${tag}_C.png"
    ch="same"; [ "$f0" != "$f1" ] && ch="changed"
    printf "%s\t%s\t%s\t%s\t%s\t%s\n" "$d" "$k" "$((t1-t0))" "$ch" "$s0" "$s1" >> "$OUT/result.tsv"
    echo "$tag: tap2kill=$((t1-t0))ms fp=$ch size $s0->$s1"
  done
done
echo "=== DONE ==="
cat "$OUT/result.tsv"
