# TaskFlow Offline 1.0 — 项目一：基础框架与 UI 系统

> 一个**完全离线**的 Android 效率工具基础工程。本项目只交付基础工程与 UI 系统，
> 不包含真实任务/课程数据库、通知监听、AI 能力等后续业务模块。

| 项 | 值 |
|---|---|
| 项目名 | `taskflow` |
| APP 显示名 | `TaskFlow` |
| Android 包名 | `cn.edu.cumt.taskflow` |
| 版本 | `1.0.0+1` |
| Flutter | `3.47.9`（stable）/ Dart `3.13.7` |
| JDK | Eclipse Temurin `17.0.21+9` |
| Android SDK | compile 36 / min 24 / target 36 / build-tools 36.0.0 |
| Gradle / AGP / Kotlin | `9.3.1` / `9.1.0` / `2.4.0`（Flutter 模板配套） |
| 第三方依赖 | **0 个**（只用 Flutter SDK 自带包） |
| 交付产物 | `dist/TaskFlow-v1.0.0-release.apk`（49.2 MB，已真实构建） |

---

## 一、这台机器原本没有开发环境（已自动装好）

开工前按策划案做了环境检查，结果如下：

| 检查项 | 开工前 | 处理后 |
|---|---|---|
| Flutter SDK | ❌ 未安装 | ✅ `C:\Users\Mensa\dev\toolchain\flutter` |
| Dart SDK | ❌ 未安装 | ✅ 随 Flutter 3.47.9 自动下载，3.13.7 |
| JDK | ❌ 未安装 | ✅ `C:\Users\Mensa\dev\toolchain\jdk17` |
| Android SDK | ❌ 未安装 | ✅ `C:\Users\Mensa\dev\toolchain\android-sdk` |
| Android Studio | ❌ 未安装 | ⚠️ 用 commandline-tools 替代，不影响 APK 构建 |
| VS Code | ⚠️ PATH 中无 | ⚠️ 不影响构建；见下方说明 |
| 模拟器 / 真机 | ❌ 无 | ⚠️ **未能进行真机安装验证**，见「已知限制」 |
| Git | ✅ 2.55.0 | ✅ 已用于最终提交 |
| 网络 | ✅ 各下载源 200 | ✅ 仅开发期使用 |

工具链装在 `C:\Users\Mensa\dev\toolchain\`，**没有写入系统 PATH、没有改注册表**，
不会影响你现有的环境，删掉这个目录即可完整移除。

---

## 二、怎么运行（Windows / Git Bash）

### 1. 每次打开终端先设置环境变量

```bash
export JAVA_HOME="C:/Users/Mensa/dev/toolchain/jdk17"
export ANDROID_HOME="C:/Users/Mensa/dev/toolchain/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export PATH="/c/Users/Mensa/dev/toolchain/flutter/bin:$JAVA_HOME/bin:$PATH"

cd "/c/Users/Mensa/Desktop/taskflow"
```

> 想永久生效，用 PowerShell 执行一次（User 级别，无需管理员）：
> ```powershell
> [Environment]::SetEnvironmentVariable("JAVA_HOME", "C:\Users\Mensa\dev\toolchain\jdk17", "User")
> [Environment]::SetEnvironmentVariable("ANDROID_HOME", "C:\Users\Mensa\dev\toolchain\android-sdk", "User")
> [Environment]::SetEnvironmentVariable("ANDROID_SDK_ROOT", "C:\Users\Mensa\dev\toolchain\android-sdk", "User")
> [Environment]::SetEnvironmentVariable("PATH", "$env:PATH;C:\Users\Mensa\dev\toolchain\flutter\bin;C:\Users\Mensa\dev\toolchain\jdk17\bin", "User")
> ```

### 2. 常用命令

```bash
flutter doctor -v                  # 环境体检
flutter pub get                    # 解析依赖（零第三方包）
flutter analyze                    # 静态分析
flutter test                       # 自动化测试
flutter build apk --release        # 构建 Release APK
flutter run                        # 连接真机/模拟器后运行
```

> **注意**：本机 `HTTP_PROXY / HTTPS_PROXY` 会破坏 `flutter test` 的本地 WebSocket。
> 跑测试时请清掉代理变量：
> ```bash
> env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
>   NO_PROXY="localhost,127.0.0.1,::1" flutter test
> ```

### 3. 安装 APK 到手机

```bash
# 手机开启「开发者选项 → USB 调试」，用数据线连上电脑
adb install -r dist/TaskFlow-v1.0.0-release.apk
```

---

## 三、目录结构

```text
taskflow/
├── android/                     # Android 原生工程（Flutter 生成 + 品牌化配置）
├── assets/{images,icons,fonts}/  # 资源目录占位（后续项目使用）
├── docs/                        # 全部技术与设计文档
├── lib/
│   ├── main.dart                # 入口：绑定引擎、锁定竖屏
│   ├── app/                     # App 根组件、静态配置、全局主题
│   ├── core/                    # 常量、日期工具、错误抽象
│   ├── navigation/              # 路由表、主页面容器、导航配置
│   ├── design_system/           # 色板 / 字体 / 间距 / 圆角 + 通用组件库
│   │   └── components/
│   ├── features/               # 五大功能模块，每个模块独立 presentation + mock
│   │   ├── dashboard/
│   │   ├── calendar/
│   │   ├── inbox/
│   │   ├── tasks/
│   │   └── profile/
│   └── shared/                  # 跨模块模型与共享 widget
├── test/                        # 组件 / 导航 / 屏幕适配测试
├── pubspec.yaml
└── analysis_options.yaml
```

后续项目接入业务时，每个 `features/xxx/` 下可增加 `data/`、`domain/`、`application/`，
**不需要改动 `design_system/` 和 `navigation/`**。详见 `docs/architecture.md`。

---

## 四、完全离线与权限策略

- 最终 **Release 版** `AndroidManifest.xml` 没有 `INTERNET` 权限，也没有任何网络请求代码。
- `android/app/src/debug/` 与 `profile/` 中的 `INTERNET` 权限是 Flutter 模板为**热重载调试**加的，
  只存在于开发构建，**不会进入 Release APK**（构建后会用 `aapt` 实际核对）。
- 不引入任何第三方依赖，不调用在线 API、不接云端数据库、不做云同步。
- 页面里的任务/课程/消息全部来自 `features/*/mock/` 下**明确标记 DEMO ONLY** 的本地演示数据，
  不持久化、不写入数据库，界面里有「演示数据」标识。

---

## 五、项目一做了什么 / 没做什么

**已完成**：环境搭建、工程目录、设计系统（浅色 + 深色）、全局主题、底部五栏导航、
五大页面、通用组件库、搜索/筛选/日期/月周日视图/弹窗/表单校验等基础交互、
空/加载/错误状态容器、Android 适配、静态分析、自动化测试、Release APK、文档与 Git 提交。

**明确不做**（属于后续独立项目）：SQLite 业务数据库、真实任务与课程数据、
考试数据、智能日历计算、Android 通知监听、跨应用消息收集、系统分享接收、
本地 AI 模型、AI 识别与问答、本地文件知识库、真实后台提醒调度。

> 关于你提到的 `NotificationListenerService`：它是 Android 官方的**通知读取服务 API**，
> 不是「监管系统的 SDK」。它会用在后续的「通知监听 / 消息收集」项目里，
> 需要 `BIND_NOTIFICATION_LISTENER_SERVICE` 与用户在系统设置里手动授权。
> 本项目一按策划案边界**没有接入**，只在架构文档中预留了接入位置。

---

## 六、已知限制（如实说明）

1. **没有真机 / 模拟器**，因此「安装到手机后实际点按」「刘海屏/状态栏/手势条实拍」
   没有做真机验证。替代方案是在 widget test 里用 3 种逻辑分辨率 + 1.35 倍系统字体
   渲染五大页面并检查布局异常，详见 `docs/test_report.md`。
2. Android Studio 与 VS Code 未安装（未配置到 PATH），不影响构建与 APK 安装；
   如需图形化调试，自行安装后在 Android Studio 里打开 `android/` 即可。
3. Release APK 使用模板自带的 **debug 签名**（`signingConfig = debug`），
   能正常安装使用；正式上架前需替换为自己的正式签名。
4. 演示数据日期以「运行当天」为基准相对生成，隔天打开内容会随之变化，
   这是刻意为之，避免写死日期导致全部变成逾期。

---

## 七、文档索引

| 文档 | 内容 |
|---|---|
| `docs/architecture.md` | 分层架构、技术选型理由、导航与状态方案、后续模块接入规范 |
| `docs/ui_design_system.md` | 色板、字体、间距、圆角、卡片/按钮/图标规范、深浅色与适配 |
| `docs/component_guide.md` | 全部通用组件的参数、用法与复用关系 |
| `docs/development_log.md` | 六阶段开发记录、遇到的问题与修复 |
| `docs/test_report.md` | 实际执行过的命令与测试结果 |
