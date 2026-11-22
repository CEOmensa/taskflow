#!/bin/bash
# 第六节（重做版）：失败保护验证。所有 push 用 Windows 路径，写回前先校验源文件存在
export MSYS2_ARG_CONV_EXCL='*'
A="/c/Users/Mensa/dev/toolchain/android-sdk/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow
DBF="/data/data/$PKG/databases/taskflow.db"
KEY="/data/data/$PKG/files/taskflow.dbkey"
OUT=/c/Temp/tfverify2/failure2
mkdir -p "$OUT"
sha() { "$A" exec-out cat "$1" | sha256sum | cut -d' ' -f1; }
sz()  { "$A" shell stat -c %s "$1" | tr -d '\r'; }
# 安全写回：源文件必须存在且非空，否则拒绝执行（避免把目标截断）
writefile() { # $1=windows源 $2=设备目标
  local tmp="/data/local/tmp/$(basename "$2").stage"
  rm -f "$tmp"
  "$A" push "$1" "$tmp" >/dev/null 2>&1 || { echo "  !! push 失败：$1"; return 1; }
  local n; n=$("$A" shell stat -c %s "$tmp" | tr -d '\r')
  if [ -z "$n" ] || [ "$n" -lt 10 ]; then echo "  !! 暂存文件为空($n)，拒绝写回"; return 1; fi
  "$A" shell "cat $tmp > $2" || { echo "  !! 写回失败"; return 1; }
  echo "  写回完成：$2 ($n 字节)"
}

echo "=== 0. 备份 ==="
"$A" exec-out cat "$DBF" > "$OUT/db.bak"
"$A" exec-out cat "$KEY" > "$OUT/key.bak"
cp "$OUT/db.bak" "$OUT/db_orig.bak"; cp "$OUT/key.bak" "$OUT/key_orig.bak"
echo "db  $(sha "$DBF")  $(sz "$DBF")B"
echo "key $(sha "$KEY")  $(sz "$KEY")B"

echo
echo "=== 1. 密钥替换为随机密文 ==="
writefile "C:/Temp/tfverify2/badkey.txt" "$KEY"
echo "key 现在 $(sha "$KEY")  $(sz "$KEY")B（应与 badkey 一致）"
echo "本地 badkey $(sha256sum /c/Temp/tfverify2/badkey.txt | cut -d' ' -f1)"
"$A" shell am force-stop "$PKG"; sleep 1
"$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
"$A" exec-out screencap -p > "$OUT/01_badkey.png"
echo "启动后 db  $(sha "$DBF")  $(sz "$DBF")B"
echo "启动后 key $(sha "$KEY")  $(sz "$KEY")B  ← 若变成新生成的密文，说明静默重建了"
"$A" shell ls -la "/data/data/$PKG/databases" "/data/data/$PKG/files" | tr -d '\r'

echo
echo "=== 2. 还原密钥 ==="
"$A" shell am force-stop "$PKG"; sleep 1
writefile "C:/Temp/tfverify2/failure2/key_orig.bak" "$KEY"
"$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
"$A" exec-out screencap -p > "$OUT/02_restored_key.png"
echo "db  $(sha "$DBF")"

echo
echo "=== 3. 破坏数据库前 40KB ==="
"$A" shell am force-stop "$PKG"; sleep 1
"$A" exec-out cat "$DBF" > "$OUT/db_pre_corrupt.bak"
echo "破坏前 db $(sha "$DBF")  $(sz "$DBF")B"
"$A" shell "dd if=/dev/urandom of=$DBF bs=1024 count=40 conv=notrunc 2>/dev/null"
echo "破坏后 db $(sha "$DBF")  $(sz "$DBF")B"
"$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
"$A" exec-out screencap -p > "$OUT/03_corrupt.png"
echo "启动后 db $(sha "$DBF")  $(sz "$DBF")B  ← 若大小/指纹变化，说明被覆盖或重建"
"$A" shell ls -la "/data/data/$PKG/databases" | tr -d '\r'

echo
echo "=== 4. 还原数据库与密钥 ==="
"$A" shell am force-stop "$PKG"; sleep 1
writefile "C:/Temp/tfverify2/failure2/db_pre_corrupt.bak" "$DBF"
writefile "C:/Temp/tfverify2/failure2/key_orig.bak" "$KEY"
echo "还原后 db  $(sha "$DBF")"
echo "还原后 key $(sha "$KEY")"
"$A" shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 8
"$A" exec-out screencap -p > "$OUT/04_final.png"
echo "=== DONE ==="
