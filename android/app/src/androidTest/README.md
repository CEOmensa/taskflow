# 仪器化测试：真机旧队列构造器

`cn.edu.cumt.taskflow.LegacySeedInstrumentation` —— 用来在**真机**上造出
"能被当前 Keystore 解密"的旧行与副本，好让迁移的两条关键分支能在设备上被验证。

---

## ⚠️ 使用限制（先读这一段）

1. **只允许对正式包 `cn.edu.cumt.taskflow` 运行，禁止对隔离包 `.devtest` 运行。**
   这条已经是代码里的硬闸（`LegacySeedInstrumentation.PRODUCTION_PACKAGE`）：
   目标包名不等于正式包时，工具在读模式文件之后、写任何数据之前中止，
   结果文件记 `status=FAILED`。原因见下面第 2 条。
2. **只允许在专门的测试设备上运行。** 本工具会**改写应用数据**：
   重写 `files/notification_spool/spool.bin`、新增/覆盖 `files/notification_spool/pending/mig_*.nentry`。
   在带**真实用户数据**的设备上运行，会把真实内容替换成合成测试内容；
   事后只能保证**字节**复原，不保证内容语义对得上。
3. **只用于合成场景。** 它造出来的旧行是合成的，不是历史真实通知。
   因此设备上的结论只覆盖"用当前 Keystore 密钥构造的密文"这一类场景，
   不能推广成"真实历史通知的迁移已验证通过"。
4. **运行前必须已备份。** 没有备份就不要跑——本工具**不能**保证中途失败后自动恢复。

### 为什么单独禁掉 devtest

工具要的是"正式包旧队列里逐字保留的 `L1` / `L2` 行"（写之前会校验），
devtest 的队列里根本没有这些行，跑起来只有两种结果：要么中止，要么在
"看起来像能跑"的误解下被继续改造。

真正危险的不是工具本身（它写的是 `getTargetContext().getFilesDir()`，
路径永远在自己的包里），而是**照着文档抄 `/data/data/<包名>` 的人**：
一旦包名抄成正式包、而设备上装的是 devtest（或者反过来），模式文件就落进了
另一个包。禁掉非正式包，等于把这条误操作的路封死。

---

## 为什么需要它

暂存与旧队列的密文用的是 AndroidKeyStore 里的 AES-256-GCM 密钥
（别名 `taskflow.notification.spool.v1`）。这把密钥**不可导出**，宿主机拿不到，
所以"能被当前 Keystore 解密的旧行"没法从宿主机造出来。

`app_process` 在模拟器镜像上又引导不出独立运行时（root 下被杀、降权下 `AbortState`），
所以最后走通的是**仪器化测试**：它跑在 App 自己的进程里（同 UID），能直接用那把密钥加密。

它只负责**构造与取证**；被验证的迁移逻辑全部是生产代码路径
（`NotificationSpool.drainEntries()` → `LegacySpoolMigrator`）。

---

## 模式

| 模式 | 旧行明文 | 副本明文 | 期望结果 |
|---|---|---|---|
| `unsupported` | JSON **尾部还有内容** | 去掉尾部的同一份 JSON | `legacy_content_unsupported`，暂停；不隔离、不删旧队列 |
| `highprec` | 大整数 + 高精度小数 | 同一份内容但**已被舍入** | `legacy_rebuild_unproven`，暂停；旧队列与副本逐字保留 |
| `diag` | —（不写任何文件） | — | 只报告 uid、Keystore 别名、类加载情况 |

**未知模式、空文件、缺文件一律失败**，不会默认执行写入。
写入模式还需要确认标记文件，内容逐字等于 `REWRITES-APP-DATA`。

---

## 跑法

模式、确认标记与结果文件都放在应用私有目录
（`Instrumentation.getIntent()` 不在公开 SDK 里，编译不过，只能走文件）。

```bash
SDK=~/dev/toolchain/android-sdk
ADB="$SDK/platform-tools/adb.exe"
PKG=cn.edu.cumt.taskflow          # 必须是正式包；写成 .devtest 会被工具自己拒绝
DIR=/data/data/$PKG/files
# 测试包名是 <applicationId>.test，但**类名**是固定的 Java 包名，不随后缀变化。
# 写成 $PKG.LegacySeedInstrumentation 会找不到类（devtest 下会变成 ...devtest.LegacySeedInstrumentation）。
RUNNER="$PKG.test/cn.edu.cumt.taskflow.LegacySeedInstrumentation"

# 0) 构建并安装仪器化测试包（应用本体要已装好）
cd android && ./gradlew :app:assembleDebugAndroidTest
"$ADB" install -r ../build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk

# 1) 指定模式 + 确认标记
"$ADB" shell "echo -n unsupported      > $DIR/legacy_seed_mode"
"$ADB" shell "echo -n REWRITES-APP-DATA > $DIR/legacy_seed_ack"

# 2) 跑
"$ADB" shell "am instrument -w $RUNNER"

# 3) 判定成败：读结果文件
"$ADB" shell "cat $DIR/legacy_seed_result.txt" | head -1     # 期望 status=OK
```

> 注意：`am instrument` 的组件名用的是**测试包名** `cn.edu.cumt.taskflow.test`，
> 不是应用包名。

### 怎么判定成功还是失败

**看结果文件 `files/legacy_seed_result.txt` 的第一行**（`status=OK` / `status=FAILED`），
失败时后面跟着原因。

> ⚠️ **不要拿 `am instrument` 的退出码当判据**：这台镜像上成功与失败的退出码都是 0
> （`INSTRUMENTATION_CODE` 也恒为 0）。曾经试过"失败就抛异常"，结果只是让
> `am instrument` 打印一句 `Process crashed`，既难看又仍然退 0——所以改成
> **失败不崩进程**，把状态、原因、处置建议写进结果文件与 logcat。

### 失败时的行为

- **未知模式 / 空模式文件 / 缺模式文件 / 缺确认标记 / 保留场景被改动**：
  一律**中止，一个字节都不写**（所有校验都在写之前），结果文件记 `status=FAILED`。
- 唯一可能的写入是本工具自己的**结果文件**（成功与失败都写）。
- logcat 里同样有一份：`adb logcat -d -s LegacySeed`。

---

## 备份 → 构造 → 复原 → 校验复原

### 1. 备份（构造前必做）

```bash
BK=build/acceptance_$(date +%Y%m%d)/before
mkdir -p "$BK"
MSYS_NO_PATHCONV=1 "$ADB" pull /data/data/$PKG/files/notification_spool "$BK/notification_spool"
MSYS_NO_PATHCONV=1 "$ADB" pull /data/data/$PKG/databases/taskflow.db     "$BK/taskflow.db"
MSYS_NO_PATHCONV=1 "$ADB" pull /data/data/$PKG/shared_prefs/taskflow_notification_listener.xml "$BK/"
# 记下备份里每个文件的 SHA-256，后面对照
find "$BK" -type f -exec sha256sum {} \;
```

### 2. 构造

按上面的「跑法」执行。构造后 `spool.bin` 的形态是
`<合成行>\nL1\nL2`——合成行永远在第 0 行，这样迁移在第一行就停下，
保留场景里的 `L1` / `L2` 不会被碰到。

### 3. 复原

**复原一律从宿主机备份覆盖**，不指望工具自己写回去：

```bash
SP=/data/data/$PKG/files/notification_spool
for f in spool.bin legacy_progress.tsv; do
  MSYS_NO_PATHCONV=1 "$ADB" push "$BK/notification_spool/$f" "$SP/$f"
done
for f in "$BK"/notification_spool/pending/*; do
  MSYS_NO_PATHCONV=1 "$ADB" push "$f" "$SP/pending/$(basename "$f")"
done
# 删掉构造新增的副本（备份里没有的那些）
"$ADB" shell "rm -f $SP/pending/mig_*_00000.nentry"   # 按实际新增的删，别多删
# 权限与属主还原
"$ADB" shell "chown $UID:$UID $SP/spool.bin $SP/legacy_progress.tsv $SP/pending/*; chmod 666 $SP/spool.bin $SP/legacy_progress.tsv $SP/pending/*"
```

### 4. 校验复原

```bash
"$ADB" shell "cd $SP && sha256sum spool.bin legacy_progress.tsv pending/* && ls bad/ | wc -l"
```

必须与备份里的 SHA-256 **逐一致**，`bad/` 为空。**不一致就不要继续**——
说明设备状态没回到构造前，重新覆盖或重新备份。

---

## 中途失败怎么办

**本工具不保证中途失败后自动恢复。**

- *单次构造中途失败*：失败发生在任何写入之前（模式校验、确认标记、保留场景校验
  都在写之前），所以这一次不会留下半截文件。
- *上一次构造成功、这一次中途失败*：设备上会**残留上一次**的合成内容。
  这时按上面的「复原」步骤用备份覆盖回去，并用 SHA-256 校验。
- *整个流程断电/断连*：一律以备份为准，重新按「复原」步骤走一遍。

---

## 收尾

```bash
"$ADB" shell "rm -f $DIR/legacy_seed_mode $DIR/legacy_seed_ack $DIR/legacy_seed_result.txt"
"$ADB" uninstall $PKG.test
```

装在设备上的测试包**用完就卸**；模式、确认标记与结果文件也一并删掉。

## 这个工具**不能**替你做的事

- **不能保证中途失败后自动恢复。** 它只保证"失败时不写旧队列与暂存"，
  不保证"上一次留下的东西会被自动清掉"。
- **不能复原真实内容。** 复原靠的是你事先做的备份；它只能把**字节**还原回去，
  还原不了被替换掉的真实通知。
- **不能替代真实历史数据的迁移验证。** 它造的是合成内容；设备上的结论因此
  只覆盖"用当前 Keystore 密钥构造的密文"这一类场景。
