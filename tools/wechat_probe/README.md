# 微信「替身」应用（验收工具）

## 它是什么

一个只有一页的最小 Android 应用，**把包名占成 `com.tencent.mm`**，
按 adb 指令发一条指定正文的应用内通知。

用途只有一个：让 TaskFlow 的「微信简单聊天消息过滤」在**真实系统通知**上
被验证到——系统通知的来源包名与真微信一致，TaskFlow 那侧走的是**完全相同的分支**。

## ⚠️ 使用限制

- **只允许装在测试设备 / 模拟器上。**
  它占着真微信的包名，签名又与真微信不同：装过它之后**真微信就装不上**
  （必须先卸载替身）。在有真实微信的设备上不要用。
- 它**不是微信**，不做任何微信的事。只发通知。
- 装完用完请卸载：`adb uninstall com.tencent.mm`。

## 构建

不需要 Gradle 工程，用手边的 Android SDK 工具链即可：

```bash
SDK=~/dev/toolchain/android-sdk
export JAVA_HOME=~/dev/toolchain/jdk17
export PATH="$JAVA_HOME/bin:$PATH"
OUT=../../build/wechat_probe
rm -rf "$OUT" && mkdir -p "$OUT"

# 1) 资源 + 清单 → apk 骨架
"$SDK/build-tools/36.0.0/aapt2.exe" link -o "$OUT/base.apk" \
  -I "$SDK/platforms/android-36/android.jar" \
  --manifest AndroidManifest.xml --min-sdk-version 24 --target-sdk-version 34

# 2) 代码 → dex
javac --release 8 -nowarn -encoding UTF-8 \
  -cp "$SDK/platforms/android-36/android.jar" -d "$OUT/classes" \
  src/com/tencent/mm/ProbeActivity.java
"$SDK/build-tools/36.0.0/d8.bat" --min-api 24 --output "$OUT" \
  $(find "$OUT/classes" -name "*.class")

# 3) dex 塞进 apk、对齐、签名（debug 证书）
(cd "$OUT" && jar uf base.apk -C . classes.dex)
"$SDK/build-tools/36.0.0/zipalign.exe" -f 4 "$OUT/base.apk" "$OUT/aligned.apk"
"$SDK/build-tools/36.0.0/apksigner.bat" sign \
  --ks ~/.android/debug.keystore --ks-pass pass:android --key-pass pass:android \
  --ks-key-alias androiddebugkey --out "$OUT/wechat-probe.apk" "$OUT/aligned.apk"
```

## 用法

```bash
adb install -r build/wechat_probe/wechat-probe.apk

# 发一条正文为「好的」的微信通知
adb shell am start -n com.tencent.mm/com.tencent.mm.ProbeActivity \
  --es body "好的" --es title "张三"

# 发一条带额外正文的（应当保留）
adb shell am start -n com.tencent.mm/com.tencent.mm.ProbeActivity \
  --es body "好的，明天交报告" --es title "张三"

# 发一条问句（应当保留）
adb shell am start -n com.tencent.mm/com.tencent.mm.ProbeActivity \
  --es body "收到没？" --es title "张三"
```

每发一条，替身会把「发了什么」写进自己的 `files/probe_result.txt`，供宿主机核对。

## 收尾

```bash
adb uninstall com.tencent.mm
```
