# v3.1.1 报告引用日志的长期保存

> 目的：`docs/v3.1.1_acceptance_report.md` 与 `docs/v3.1.1_delivery_checklist.md` 引用的
> 原始日志原本只在 `build/devtest/`（被 `.gitignore` 忽略），克隆后不存在，报告里的
> 8/8、5/8、5/5 就没有可核对的原始记录。本文件把**被引用的那几份**按字节保存下来，
> 并给出哈希，使"报告数字 → 原始日志"这条链在仓库内闭合。

## 1. 做法与边界

- 用 `gzip -9` 压缩，不裁剪、不重新编码；
- 副本放在 `docs/evidence/logs/`，文件名与原始一致，加 `.log.gz`；
- 下表同时给解压后文本与入库 `.gz` 的大小、SHA-256。**`gunzip` 后用 `sha256sum`
  必须与表中 raw 值一致**；
- **例外（2026-12-05）**：2 份构建日志的入库件是**脱敏副本**——只把构建机用户名换成
  `<USER>`，其余字节未动，见 1.1 节。原始件已归档到**仓库外**，不覆盖、不丢弃；
- 只保存报告与清单**明确引用**的 5 份。`build/devtest/` 里另有 20 份未被引用的日志
  （含一次掉线的无效轮），**没有**保存，也没有删除。

## 1.1 脱敏副本对照（2026-12-05）

两份构建日志原本各含一处构建机用户名：`ANDROID_HOME=C:/Users/<原用户名>/…`、
`PWD=/c/Users/<原用户名>/…`。按提交要求做**最小替换**，只动用户名这一段：

- 规则：`C:/Users/<原用户名>` → `C:/Users/<USER>`；`/c/Users/<原用户名>` → `/c/Users/<USER>`
- 命中：`normal_entry_build.log` 第 3 行 1 处；`normal_entry_build_attempt1_nosdk.log`
  第 2 行 1 处，共 **2 处**
- 未动：时间戳、命令、依赖版本、退出码、中文说明全部原样；路径其余层级
  （`dev/toolchain/android-sdk`、`Desktop/taskflow`）保留，因为日志的可读性靠它们
- 只替换用户名，不删行、不换行、不加注释——所以 `diff` 的差异行数就是 1 行/份

**原始证据不在仓库内**，已按字节归档到仓库外：

```
../taskflow-evidence-archive/v311-logs-raw-20261205/
├── normal_entry_build.log                   (raw, 1,082 B)
├── normal_entry_build.log.gz                (原始 gz, 792 B)
├── normal_entry_build_attempt1_nosdk.log    (raw, 968 B)
├── normal_entry_build_attempt1_nosdk.log.gz (原始 gz, 672 B)
└── SHA256SUMS.txt
```

| 文件 | raw 字节 | raw SHA-256 | gz 字节 | gz SHA-256 |
|---|---|---|---|---|
| `normal_entry_build.log` | 1,082 | `46ec477a17d3a78b74f60ddc61faeb833336b122d603dbab8fdb6d85271b1721` | 792 | `8e6ad84b0d3a72e0b7e6e57add5674a5952c5e4573f7e9688ce2a32f23c694d0` |
| `normal_entry_build_attempt1_nosdk.log` | 968 | `ed4fb16533676c8b03b13229f93228c5663f02b6f7b954c2ea033a5d61ecc12b` | 672 | `bb7290b26bf3e9a6912df459081829b0e925b14c0c12832cbe17c9e99e65ef99` |

这四组数字与本次脱敏前索引登记的原值完全一致——归档做的是**复制**，没有改动原件；
归档的 `.gz` 解压后与归档的 raw 逐字节相同（已校验）。

**怎么证明只改了这两处**（本机可复跑）：

```bash
diff <(gzip -dc ../taskflow-evidence-archive/v311-logs-raw-20261205/normal_entry_build.log.gz) \
     <(gzip -dc docs/evidence/logs/normal_entry_build.log.gz)
# 期望只有 1 行差异：ANDROID_HOME=C:/Users/<原用户名>/... → C:/Users/<USER>/...
```

## 2. 入库清单

| 日志 | 引用处 | raw 字节 | raw SHA-256 | gz 字节 | gz SHA-256 |
|---|---|---|---|---|---|
| `it_20261204_193158.log` | 报告 11.3（H 组 8/8） | 609,744 | `255f8fc3f248c98e5b8ef8b295f9c18a2101dab40ff6eaf3ff13257047947157` | 98,505 | `7000928e1506996ab5d8bc89511d3e3bc8011b5bdda5a8a16c6ef3e97cf066af` |
| `it_20261204_230159.log` | 报告 11.4（I1–I8 修复前 5/8） | 1,250,014 | `d66e2ae206aebaf635ceef57e6ee854ad53899a3d77a0301c981ead996728ecf` | 176,149 | `398222d21c23e0ec1cb6103f258a2c91b6001e63d3b1ac9276047ad6afd64553` |
| `it_20261205_084825.log` | 报告 11.4（最终版 FV 5/5） | 1,316,472 | `c729e675700c25470f631a81bd67674d8f7581fc11553c313b037d29c89645c5` | 185,984 | `88c37bc776eb6e0517825486b4ada2a5a9b8e0397592735c1c3bb7996505fbe4` |
| `normal_entry_build.log`（脱敏副本） | 清单 2.1（候选 APK 第 3 次构建） | 1,083 | `e08a9d97a2c6bf9e4d494c1b8a5045e6ea72f04cc2252734a6ee8e72c2405436` | 771 | `0664f72b496bb650f8b70c1b321319c89eb58e76d4f7824fd64e758c7ee4966e` |
| `normal_entry_build_attempt1_nosdk.log`（脱敏副本） | 清单 2.1（第 1 次失败：SDK 路径） | 969 | `89b8340191082cbfbe28f2151950e7421c576dee5c295bba921c33a7f99d78ef` | 637 | `317b98b74da3e3a763fee0796a98b1901b7a3de0210273b5e7049eaa3c7036ae` |

合计入库 462,046 字节。

> 末两行的 raw 哈希是**脱敏后**文本的哈希，原始件的哈希见 1.1 节。前 3 份集成日志
> 不含本机路径，入库件与原始字节完全一致，哈希未变。

## 3. 结论行摘录（原样，未改一个字）

时间戳是**设备/主机 UTC**，本地时间 +8 小时（例如 `12-04 12:14` = 本地 20:14）。

`it_20261204_193158.log`（H 组，行 4991）：

```
12-04 12:14:30.846 I/flutter (15843): [HR] ===== 汇总：共 8 条 / 有效 8 条 / 通过 8 条 / 失败 0 条 / 无结论 0 条
```

`it_20261204_230159.log`（I1–I8，行 10323）：

```
12-04 16:01:08.990 I/flutter ( 4144): [ID] ===== 汇总：共 8 条 / 有效 8 条 / 通过 5 条 / 失败 3 条 / 无结论 0 条
12-04 16:01:08.995 I/flutter ( 4144): [ID][FAIL] [I3] pass=false ... reply=「已添加到清单：提醒我（12月6日 周日 09:00）」 added=1 failedAt=created_task
12-04 16:01:08.996 I/flutter ( 4144): [ID][FAIL] [I5] pass=false ... failedAt=not_created
12-04 16:01:08.997 I/flutter ( 4144): [ID][FAIL] [I7] pass=false ... failedAt=not_created
```

`it_20261205_084825.log`（FV，行 10577）：

```
12-05 01:44:44.340 I/flutter ( 4287): [FV] ===== 汇总：共 5 条 / 有效 5 条 / 通过 5 条 / 失败 0 条 / 无结论 0 条
12-05 01:44:44.346 I/flutter ( 4287): [FV][ALL] [R7] pass=true ... reply=「这个时间我拿不准具体是几点，还没记下来。能说得再具体些吗？…」
```

## 4. 一个容易读错的地方

三份日志的结尾都是 `All tests passed!`，而 `it_20261204_230159.log` 的汇总是
**3 条失败**。这不矛盾：设备用例 harness 不按单条用例断言，`flutter test` 只知道
"整轮跑完没抛异常"；真正的通过/失败数在那行 `汇总：` 与 `[ID][FAIL]` 明细里。

**所以 `All tests passed!` 不能当作"8/8 通过"。** 报告里的 8/8、5/8、5/5 全部取自
`汇总：` 行，与这里一致。

## 5. 截图：只留哈希，不入库

报告 11.2 引用的取消截图（`build/devtest/ui/07_picker.png` 等）与 11.1 引用的

```
16_picker3.png → 27_recovered.png
```

共 15 张，单张 80–330 KB，合计约 3.5 MB。**没有入库**，只在这里登记大小与 SHA-256，
以便本机核对"报告引用的确实是这些图"。

| 文件 | 字节 | SHA-256 |
|---|---|---|
| `07_picker.png` | 80,810 | `222dfbc06b11664946db9f071e538bb65ab33db98e0866bf24a4ec4a13798058` |
| `08_cancel_1s.png` | 304,484 | `bbbad1e8a8e20899e0636977990997e0e1e7b05b08d281f22a601bb098713e5a` |
| `09_cancel_4s.png` | 304,484 | `bbbad1e8a8e20899e0636977990997e0e1e7b05b08d281f22a601bb098713e5a` |
| `16_picker3.png` | 81,752 | `ec1dd84f49d7ea6a3ac77169aa0a7e5cfef4108ee8b6e02868321bbfa232a6f3` |
| `17_after_back.png` | 286,214 | `61c73950dc128ddb018a6a5e4cef57dacdd2063db776547aa5e9a3afd8bebe4a` |
| `18_picker4.png` | 88,681 | `1397d6f3cb59beac37b16dd965b7894922b8a6578800ddbe30b60f3f34ab8208` |
| `19_import_12s.png` | 303,495 | `749b6dc2bb843331ccefefc31821856f6158d6dbf2120e24d1e7cf943733bdb3` |
| `20_loaded.png` | 303,613 | `f59c7199e1216e5bd2966fe808d3486e2508674c69c97bd0e1923a4656434a30` |
| `21_loaded2.png` | 303,693 | `bfbb209c69f75afdfb248493e56cbe4ce535cb6e8ad356f2fa280beb19a6a8cf` |
| `22_load_try3.png` | 334,286 | `0c99cb441ad2ac8b948cd18e8746523b5017db807bf8f6e1ab63fa25214b08e7` |
| `23_now.png` | 303,877 | `3cc480e93680879d383519d27fe7586bc9acae2faf49063742bafc99d2ac3527` |
| `24_verified.png` | 278,899 | `ff93b1bcb199735450ea124b4a1d4beb9d06fdf1f2736a2ccbec5044de0b7f94` |
| `25_unloaded.png` | 303,749 | `954bd5d1612afe56f3542cf8ccc0b2531e8eddb3f97ce2b8e3998ef27dcfcca9` |
| `26_load_broken.png` | 303,931 | `c193a7061114a94305474f7a2bdcc5b2ccbfb5fa3a3277fc49e001cdc20ae31f` |
| `27_recovered.png` | 299,125 | `fb9c00630108e0fb5c13b2b6897af04121a29f48bbdfc8682682027afbb42954` |

**必须指出的问题**：`08_cancel_1s.png` 与 `09_cancel_4s.png` 的 SHA-256 **完全相同**，
即两张是同一帧画面，不能当作"1.10s 与 4s 两次独立命中"的两份证据。

这不改变"取消确实发生在复制阶段"的结论——那条结论的依据是证据 txt 里记录的
进度数值（`已复制 48.0 MB / 507.8 MB`）与**点击前后的磁盘状态**（模型大小/SHA/mtime
未变、cache 8.0K、无 `.tmp/.part`），不是这两张图。但报告 11.2 说"4 次点取消全部命中、
有截图证据"时，截图实际只能支持其中 1 帧；**这一点已在报告里补注，未删改原结论**。

## 6. 怎么复核

```bash
# 入库副本 → 原始字节 → 与上表 raw 哈希比对
gunzip -c docs/evidence/logs/it_20261204_230159.log.gz | sha256sum   # 应得 d66e2ae2…728ecf
zcat docs/evidence/logs/it_20261204_230159.log.gz | grep "汇总"

# 脱敏副本：与仓库外归档比对，差异应只有路径那一行
diff <(gzip -dc ../taskflow-evidence-archive/v311-logs-raw-20261205/normal_entry_build.log.gz) \
     <(gzip -dc docs/evidence/logs/normal_entry_build.log.gz)

# 本机原始文件（若还在）
sha256sum build/devtest/it_20261204_230159.log                       # 应与上表 raw 一致
```

## 7. 仍未覆盖的

- `build/devtest/` 里 20 份未被引用的日志、全部截图原图、模拟器 `emu_*.log`：
  **未入库、未删除**，长期保存需要另建归档（例如放到资料库或网盘），本次不做；
- 第 2 次候选包构建的运行日志已丢（被同名文件覆盖），只有崩溃转储，属既有事实；
- 设备侧证据（`docs/evidence/v311_devtest_*.txt`）本来就是文本，已随报告一并提交。
