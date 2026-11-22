# 项目二设备验证记录（加密数据库 · 模拟器实测）

> 实测时间：2026-11-22 ｜ 被测包：`app-debug.apk`（commit 工作区，版本 `2.8.0+22`）
> 环境：Android 14（API 34）/ `sdk_gphone64_x86_64` / AVD `tf_test`
> 结论：**P0–P3 的加密链路在真实 Android 运行时成立**，失败路径均不删库。
>
> ⚠️ **本文件全部结论来自模拟器。物理真机验证：未完成（风险 R2）。**
> 模拟器无 TEE/StrongBox、无生物识别凭据、内存充足，第三节的五项均无法在此证明。
> 本文件不能作为"真机已验证"的依据。

---

## 一、结论速览

| # | 验证项 | 方法 | 结果 |
|---|---|---|---|
| 1 | 首次安装自动建库 | 全新安装后启动，查私有目录 | ✅ `taskflow.db` 81920 B + `taskflow.dbkey` 124 B |
| 2 | 数据库文件确为密文 | 读文件头 32 字节 | ✅ 随机字节，非 `SQLite format 3` |
| 3 | 无正确密钥打不开 | 宿主 `python sqlite3` 直连该文件 | ✅ `DatabaseError: file is not a database` |
| 4 | 文件里搜不到明文 | 全文扫描表名与中文原文 | ✅ 0 命中 |
| 5 | 密钥不落明文盘 | 读 `taskflow.dbkey` | ✅ 只有 base64 密文（IV+密文+Tag） |
| 6 | 界面读的是库里的数据 | 启动截图 | ✅ 概览 2/5、班会、微信来源消息均正常 |
| 7 | 写操作真落盘 | 勾选任务后比对库指纹 | ✅ `9f33d6…` → `d1e146…` |
| 8 | 进程被杀后状态保留 | `force-stop` 再启动 | ✅ 已逾期 2 → 1，班会已消失 |
| 9 | Keystore 密钥失效 → 明确报错 | 替换为同长度随机密文 | ✅ 错误页「系统安全密钥已失效」 |
| 10 | 密钥失效不删库 | 比对库 SHA-256 | ✅ 指纹未变，仍 81920 B |
| 11 | 密钥恢复后可正常访问 | 推回原密文重启 | ✅ 主界面正常，数据一致 |
| 12 | 数据库损坏 → 明确报错 | `dd` 覆写前 40 KB | ✅ 错误页「密钥不匹配或文件已损坏」 |
| 13 | 损坏不静默重建 | 查文件大小与时间 | ✅ 原文件保留，未生成新库 |
| 14 | 卸载重装按系统规则重init | `uninstall` + `install` | ✅ 新密钥 `ccc3b1…`、新库 `f0c9e7…`，演示数据重灌 |
| 15 | 日志不含敏感信息 | `logcat -d` 全文扫描 | ✅ 无密钥、无原文、无群名、无 `password` |
| 16 | 关闭系统备份 | 读合并后的 Manifest | ✅ `allowBackup=false` `fullBackupContent=false` |

---

## 二、关键证据

### 1. 文件头（`od -An -tx1 -N 32`）

```
 2e ba e6 3b 80 c0 0f 12 a1 34 40 9c a5 37 cb 84
 c1 f4 b5 d9 f2 fe 3a f6 2b 23 f8 49 c7 7d 7c ae
```

明文 SQLite 的头必然是 `53 51 4c 69 74 65 20 66 6f 72 6d 61 74 20 33 00`
（`SQLite format 3`）。这里是随机字节 → SQLCipher 已生效。

### 2. 宿主侧用普通 SQLite 打开

```
DatabaseError: file is not a database
```

### 3. 明文特征扫描（对整份 82275 字节文件）

| 关键词 | 结果 |
|---|---|
| `SQLite format 3` | 未出现 |
| `arrangements` | 未出现 |
| `app_settings` | 未出现 |
| `operation_logs` | 未出现 |
| `考试` / `消息` | 未出现 |

表名和中文原文都搜不到，只剩长度与密文。

### 4. 密钥文件（`taskflow.dbkey`，124 字节）

```
0GDX5M5vtJy6V1CZY1LvB+Cw0Ju7rpuJOsPCrVPU4YsBaBp4V0taC/mk1SMTnAlPUwN4aj3x9QtanOwUhiDjgEK/56bXxNDIoDxUEmw0EnJ6arHVL2pTRcFMdbk=
```

base64 解码约 92 字节 = 12 B IV + 64 B 密文 + 16 B GCM Tag。
若这里出现 64 个十六进制字符，就说明**明文密钥落盘了**——没有出现。

### 5. 失败路径的界面文案

密钥失效：

> 本地数据打不开
> 系统安全密钥已失效，无法解开本地数据库。原文件已保留。
> 原有数据文件已被保留，应用没有删除或覆盖它。
> 请勿卸载重装：卸载会连同应用私有目录一起清除，数据将无法找回。

文件损坏：

> 本地数据打不开
> 本地数据库打不开：密钥不匹配或文件已损坏。原文件已保留，不会被覆盖。

两者都有「重试」与「技术细节」（可展开，仅含异常类型，不含 SQL 与用户数据）。

### 6. 写盘验证的指纹变化

| 时点 | `taskflow.db` SHA-256 | 说明 |
|---|---|---|
| 首次安装灌入种子后 | `9f33d616…eb35d6` | 基线 |
| 勾选「班会」完成后 | `d1e146c8…15010f` | **指纹变了 = 写入确实落盘** |
| 密钥失效并重启后 | `9f33d616…eb35d6` | 此步之前曾恢复过一次基线备份，故回到基线 |
| 文件损坏并恢复后 | `d1e146c8…15010f` | 从"勾选后"的备份还原，状态与界面一致 |

> 每一步都是「先备份、再破坏、验证、还原」，测试结束后现场已复原，无残留破损文件。

---

## 三、模拟器覆盖不到的部分（需真机补）

模拟器的 Keystore 实现与真机**不完全等同**，以下项模拟器给不了结论：

| 项 | 为什么模拟器不够 | 真机怎么查 |
|---|---|---|
| 指纹/锁屏变更后 Keystore 失效 | 模拟器没有生物识别凭据 | 录入指纹 → 设置应用级 Keystore 绑定 → 改指纹 → 重启应用看是否报「密钥已失效」 |
| 强安全芯片（TEE/StrongBox）路径 | 模拟器无 TEE | 真机 `adb logcat | grep -i keystore`，确认无回退到软件实现 |
| 系统自动备份行为 | 模拟器常关着备份通道 | 真机 `adb shell bmgr backupnow cn.edu.cumt.taskflow`，应提示该包不允许备份 |
| 低内存杀进程时的写队列丢失 | 模拟器内存充足 | 开发者选项开「不保留活动」+ 后台限制，反复切前后台后核对最后一条改动 |
| 首启耗时（低端机） | x86 模拟器比真机快 | 记录 `Displayed ... +Xms`，目标 < 3 s |

### 真机自查清单（装上 `dist/TaskFlow-v2.8.0-internal.apk` 后照做）

1. 首次启动 → 概览应有演示数据；
2. 新建一条任务 → 杀进程 → 重开，任务还在；
3. 勾选完成 → 杀进程 → 重开，仍是已完成；
4. 进「我的 → 数据管理 → 清理演示数据」→ 重开，确实是空的且没被重新灌种子；
5. 改系统时间/时区 → 重开，钟点不漂移（本项目时间存 ISO 文本，不存时间戳）；
6. 用文件管理器（或 `adb`）确认 `/data/data/cn.edu.cumt.taskflow/` 不可被其他应用读；
7. 若机器支持指纹：录指纹 → 改指纹 → 重开应用，预期出现「系统安全密钥已失效」而不是空白页。

---

## 四、复现命令

```bash
export ANDROID_HOME="$HOME/dev/toolchain/android-sdk"
A="$ANDROID_HOME/platform-tools/adb.exe"

# 安装与启动
"$A" install -r build/app/outputs/flutter-apk/app-debug.apk
"$A" shell am start -n cn.edu.cumt.taskflow/.MainActivity

# 文件清单（debug 包可直接 run-as）
"$A" shell run-as cn.edu.cumt.taskflow ls -la /data/data/cn.edu.cumt.taskflow/databases
"$A" shell run-as cn.edu.cumt.taskflow ls -la /data/data/cn.edu.cumt.taskflow/files

# 文件头（应为随机字节）
"$A" shell run-as cn.edu.cumt.taskflow od -An -tx1 -N 32 \
  /data/data/cn.edu.cumt.taskflow/databases/taskflow.db

# 拉出来用普通 sqlite3 试开（应报 file is not a database）
"$A" exec-out run-as cn.edu.cumt.taskflow cat \
  /data/data/cn.edu.cumt.taskflow/databases/taskflow.db > /tmp/taskflow.db
python -c "import sqlite3;c=sqlite3.connect('/tmp/taskflow.db');print(c.execute('select count(*) from sqlite_master').fetchone())"
```

> Windows 的 Git Bash 会做路径转换，跑 `adb shell ... /data/...` 前加
> `export MSYS2_ARG_CONV_EXCL='*'`，否则 `/data/data/...` 会被改写成 `D:/...`。

---

## 五、这一轮没验证的（明确留白）

- 真机（ARM）上的 Keystore / TEE 行为；
- 低端机首启耗时与图片解密性能（P4 才有图片）；
- v1 → v2 的真实升级（现在只有 v1，没有可升的旧库）；
- 断电/存储写满时的原子性（单元测试覆盖了事务回滚，没做物理断电压测）。
