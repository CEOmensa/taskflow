#!/bin/bash
# write-behind 丢写压力测试：20 次「改一项安排 → 立刻强杀 → 重启 → 判定」
# 每次试验前 pm clear，保证 20 次试验的初始状态完全一致（种子：已逾期 2 条，首卡为「班会」）
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DB="/data/data/$PKG/databases/taskflow.db"
OUT=/c/Temp/tfverify2/stress
mkdir -p "$OUT"

fp() { "$A" exec-out cat "$DB" | sha256sum | cut -d' ' -f1; }
diffv() {
  python -c "
import sys
from PIL import Image, ImageChops
a=Image.open(r'$1').convert('RGB').crop((0,140,1080,2080))
b=Image.open(r'$2').convert('RGB').crop((0,140,1080,2080))
d=ImageChops.difference(a,b)
h=d.histogram()
tot=sum(h[i]*i for i in range(256)) if len(h)==256 else 0
if len(h)!=256:
    vals=[]
    for band in range(3):
        hh=d.getchannel(band).histogram()
        vals.append(sum(hh[i]*i for i in range(256)))
    tot=sum(vals)/3
print(round(tot/(1080*1940),3))
"
}

printf "trial\tfp_before\tfp_after\tchanged\ttap2kill_ms\tdiff\tscene\n" > "$OUT/result.tsv"

for i in $(seq 1 20); do
  "$A" shell pm clear "$PKG" >/dev/null 2>&1
  "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
  "$A" exec-out screencap -p > "$OUT/t${i}_a.png"
  f0=$(fp)
  t0=$(date +%s%3N)
  # 同一条 adb shell 内完成「点击 → 强杀」，把窗口压到设备侧最短
  "$A" shell "input tap 143 1389; am force-stop $PKG" >/dev/null 2>&1
  t1=$(date +%s%3N)
  sleep 1
  f1=$(fp)
  "$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
  "$A" exec-out screencap -p > "$OUT/t${i}_b.png"
  d=$(diffv "$OUT/t${i}_a.png" "$OUT/t${i}_b.png")
  ch="same"; [ "$f0" != "$f1" ] && ch="changed"
  printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n" "$i" "${f0:0:16}" "${f1:0:16}" "$ch" "$((t1-t0))" "$d" "$OUT/t${i}_b.png" >> "$OUT/result.tsv"
  echo "trial $i: changed=$ch tap2kill=$((t1-t0))ms diff=$d"
done
echo "=== DONE ==="
cat "$OUT/result.tsv"
