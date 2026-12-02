# 设备侧数字比较探针

一次性验证工具，不是产品代码，不参与构建。跑完会在设备上删掉自己，只在
`build/numeric_probe/`（已被 git 忽略）留下编译中间物。

## 为什么需要它

`SpoolContent.same` 判断"这份暂存副本能不能当旧行那一行的归宿"。它只依赖
`org.json`：**Android 侧由系统提供，JVM 单元测试由 `org.json:json` 提供**。
两者解析数字的行为不同：

| 字面量 | Android 系统 `org.json` | JVM 的 `org.json:json` |
|---|---|---|
| `0.1000000000000000001` | `Double 0.1`（精度已丢） | `BigDecimal`（保留） |
| `92233720368547758070` | `Double 9.223372036854776E19` | `BigInteger`（保留） |

所以"JVM 全绿"证明不了设备上的判定，这条缺陷只能在设备上复现与回归。

## 它验证什么

1. 系统 `org.json` 把每个字面量解析成什么类型、什么值——精度在哪一步丢；
2. 解析 → 塞 `entryId` → 序列化 之后原文还剩什么——为什么只改比较函数不够；
3. `SpoolContent.same` 在**解密原文**上的判定，逐条 `PASS` / `FAIL`，
   覆盖：正常整数时间戳、相邻大整数（16/19/20 位）、高精度小数、
   整数与高精度小数混合、`100` 与 `100.0`、嵌套数组里的数字；
4. 两种生产路径的对照：先重写再比（改动前）= `true`，文本级插入后比（现在）= `false`；
5. 写法边界：11 种写法（正常、前导空格、尾部换行、尾部还有内容、未加引号的键、
   单引号、尾逗号、BOM、70 层嵌套、数组根节点、不是 JSON）在系统 `org.json`
   与 `SpoolContent.prepare` 下各是什么结果。用来确认"旧版本读得出来、当前阅读器
   读不全"的那些写法被判成 `Unsupported`（保留、不隔离），而不是 `Corrupt`。

有 `FAIL` 时退出码为 1，可以直接当回归检查用。

## 怎么跑

```bash
# 先让 debug 的 Kotlin 产物是最新的
cd android && ./gradlew :app:compileDebugKotlin && cd ..

# 默认用当前 adb 设备
tools/numeric_probe/run.sh

# 指定设备
ADB_SERIAL=emulator-5554 tools/numeric_probe/run.sh
```

`ADB_SERIAL` 会作为 `adb -s <serial>` 传给每一条 adb 命令；脚本先 `get-state`
确认设备在线，并打印实际用的序列号、Android 版本与 API——多台设备同时连着时，
从输出第一行就能确认跑在哪一台。设备不可用时直接退出（码 2），不会静默跑到
默认设备上。

前置条件：`ANDROID_HOME`（或 `~/dev/toolchain/android-sdk`）、`JAVA_HOME`
（或 `~/dev/toolchain/jdk17`）、`~/.gradle` 里有 `kotlin-stdlib-2*.jar`。
脚本会自己找 build-tools、`android.jar` 与 kotlin-stdlib。

## 它不验证什么

- 不解密、不碰 AES-GCM / Keystore：只跑比较函数，证明不了密文完整性与认证；
- 不读写应用的任何目录，不安装/启动/停止应用，不改通知监听设置，
  **不触碰模拟器上保留的旧队列复现场景**；
- 不跑迁移编排（那部分在 `LegacySpoolMigratorTest` 里用真实文件跑）；
- 只覆盖这一台设备的系统实现（当前是 Android 14 / API 34），其他版本、
  物理真机、厂商 ROM 未验证。
