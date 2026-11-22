# 复验脚本（测试工具，不属于应用代码）

这些脚本用于在**模拟器**上复现 `docs/v2.8_simulator_recheck.md` 里的验证项。
它们不修改应用代码，只做「安装 → 点击 → 强杀 → 重启 → 截图比对」。
输出与截图落到 `C:\Temp\tfverify2\`。

## 前置

```bash
export MSYS2_ARG_CONV_EXCL='*'          # 否则 /data/data/... 会被 Git Bash 改写成 D:/...
A="$HOME/dev/toolchain/android-sdk/platform-tools/adb.exe"
"$A" devices                             # 需有 emulator-5554
"$A" root                                # release 包 not debuggable，读私有目录只能靠 root
```

- 只用 `dist/TaskFlow-v2.8.0-internal.apk`；先核对 SHA-256。
- **只在模拟器上跑**：脚本会 `pm clear`（清数据）、替换密钥、`dd` 覆盖数据库前 40 KB。
- 每个破坏性脚本都会先备份，跑完还原；`06` 还会校验还原后的 SHA-256。
- 固定坐标 (143, 1389) 对应种子数据里「班会」的勾选框；换种子或换分辨率需要重测坐标。

## 顺序

| 脚本 | 对应记录章节 | 做什么 |
|---|---|---|
| `01_immediate_kill.sh` | 5.1 组 A | 20 次「点击 → 立即 force-stop」，统计丢写 |
| `02_kill9_ui_proof.sh` | 5.3 | `kill -9` 精确定时，抓「界面已勾选、数据未落盘」的对照图 |
| `03_screencap_then_kill.sh` | 5.1 组 C | 强杀前先抓屏（顺带把间隔拉到 ≥0.6 s） |
| `04_device_sleep_bracket.sh` | 5.1 组 D | 设备侧 `sleep 0.05–0.30` 夹逼落盘窗口 |
| `05_host_sleep_sweep.sh` | 5.1 组 E | 宿主侧 `sleep 0.15–0.55` 扫描 |
| `06_failure_protection.sh` | 第六节 | 换密钥 / 破坏库 / 还原，验证不删库不重建 |

## 判定口径（重要）

**不要用数据库文件 SHA-256 判断写入是否成功。**
实测有 3 次文件指纹变化但数据回滚（写事务被回滚日志还原）。
唯一可信判据是**重启后的界面/查询结果**——脚本用截图逐像素比对来做这件事。

## 已知坑

- `adb push` 必须给 Windows 路径（`C:/Temp/...`）；给 `/c/Temp/...` 会静默失败。
- 写回私有文件前必须校验源文件存在且非空，否则 `cat 缺失文件 > 目标` 会把目标截断为 0。
- `input tap` 自身要 0.4–0.6 s 才返回，想精确控制「点击→杀进程」的间隔，
  必须把 `sleep` 放进**同一条** `adb shell` 里。
