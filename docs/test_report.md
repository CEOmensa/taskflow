# TaskFlow Offline 1.0 — 实际测试报告

> 测试日期：2026-11-14 ｜ 执行环境：Windows 11 / Flutter 3.47.9 / Dart 3.13.7 / JDK 17.0.21
> 本报告只记录**真实执行过**的命令与结果，未执行的项目会明确标注。

---

## 一、环境体检

```bash
flutter doctor -v
```

关键结果（原文摘要）：

```
[√] Flutter (Channel stable, 3.47.9, ... locale zh-CN)
    • Dart version 3.13.7
    • Pub download mirror https://pub.flutter-io.cn
[!] Android toolchain - develop for Android devices (Android SDK version 36.0.0)
    • Android SDK at C:/Users/Mensa/dev/toolchain/android-sdk
    • Platform android-36, build-tools 36.0.0
    • Java version OpenJDK Runtime Environment Temurin-17.0.21+9
[√] Chrome - develop for the web
```

说明：

- **Android toolchain 正常**，SDK / JDK / platform / build-tools 全部被识别。
- `Windows Version` 与 `Visual Studio` 两项 doctor 检查**崩溃**：沙箱安全策略禁止启动 `reg.EXE`，
  Flutter 无法读取注册表。这两项属于 Windows 桌面开发检查，与本次 Android APK 构建无关。
- doctor 曾提示 `Some Android licenses not accepted`，已通过
  `sdkmanager --licenses` 全部接受（输出 `All SDK package licenses accepted`）。
- `flutter devices` 未发现任何设备：**没有模拟器，也没有连接真机**。

---

## 二、静态分析

```bash
flutter analyze --no-pub
```

- **首轮**：11 个问题（3 个 error + 8 个 warning/info），已全部修复，明细见 `development_log.md`。
- **最终轮**：

```
Analyzing taskflow...
No issues found! (ran in 12.4s)
```

分析范围覆盖 `lib/`（56 个 Dart 文件）、`test/`（3 个测试文件）。
`analysis_options.yaml` 的真实 lint 规则保持启用，**没有通过关闭检查来"通过构建"**。

---

## 三、自动化测试

```bash
env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
  NO_PROXY="localhost,127.0.0.1,::1" flutter test --no-pub
```

> 必须清掉代理变量：本机代理会拦截 flutter_tester 的本地 WebSocket
> （否则报 `Invalid WebSocket upgrade request`）。

**最终结果：`00:03 +17: All tests passed!`（17 个用例全通过）**

| 测试文件 | 用例 | 覆盖内容 |
|---|---|---|
| `design_system_test.dart` | 9 | 深浅色色板、月网格 42 格与周一起始、跨月月末溢出、同一天判断、演示数据聚合、AppCard 点击、StatusTag/FilterChip、Empty/Loading/Error 三态、AppStateView 四态切换 |
| `app_navigation_test.dart` | 4 | App 启动与五个导航图标、底部导航切换并保留页面状态、筛选栏改变列表数量、主题设置真实切换深色 |
| `screen_adaptation_test.dart` | 4 | 360×640 / 412×915 / 600×960 三种逻辑分辨率遍历五大页面无布局异常、系统字体放大 1.35 倍仍可渲染 |

中间出现过 2 次失败，均已修复并复测通过：
① 代理导致的 WebSocket 连接失败（改用清代理命令）；
② 测试定位器 `find.widgetWithText(GestureDetector, '已完成')` 歧义（改为按 `AppFilterChip` 定位）。

---

## 四、Android 权限检查（源码层）

| 文件 | INTERNET 权限 | 说明 |
|---|---|---|
| `android/app/src/main/AndroidManifest.xml` | ❌ 无 | **Release APK 使用的主清单** |
| `android/app/src/debug/AndroidManifest.xml` | ✅ 有 | Flutter 模板为热重载/断点调试保留，仅 debug 构建 |
| `android/app/src/profile/AndroidManifest.xml` | ✅ 有 | 同上，仅 profile 构建 |

主清单中只有 `queries`（`ACTION_PROCESS_TEXT`，Flutter 引擎文本处理用），
没有任何 `uses-permission`，也没有通知监听、位置、存储等权限。
`NotificationListenerService` 相关权限**未声明**（属于后续项目）。

依赖合并后的实际权限以最终 APK 的 `aapt` 输出为准，见第六节。

---

## 五、构建过程记录

`flutter build apk --release` 遇到并解决的实际问题：

| # | 现象 | 处理 |
|---|---|---|
| 1 | Gradle wrapper 下载 `gradle-9.3.1-all.zip` 超时（`ConnectException`） | Java 下载器不读系统代理变量，直连 services.gradle.org 不通 |
| 2 | 配置本机代理后返回 `502 Bad Gateway`（Java CONNECT 隧道不被代理支持） | 放弃代理方案 |
| 3 | 最终方案 | 用 curl 从华为云镜像下载 225 MB 分发包（11.9 MB/s），解压到 `~/.gradle/wrapper/dists/` 缓存，让 Gradle 直连 Maven 仓库（与 sdkmanager 成功下载 Android SDK 时相同的网络路径） |

这些都是**开发环境网络问题**，不是代码或工程配置错误。

---

## 六、APK 构建与产物核对

```bash
flutter build apk --release --no-pub
```

最终输出（真实记录）：

```
Running Gradle task 'assembleRelease'...                          432.4s
Font asset "MaterialIcons-Regular.otf" was tree-shaken,
  reducing it from 1645184 to 9876 bytes (99.4% reduction).
√ Built build\app\outputs\flutter-apk\app-release.apk (49.2MB)
```

**产物**

| 路径 | 说明 |
|---|---|
| `build/app/outputs/flutter-apk/app-release.apk` | Flutter 构建原始输出 |
| `dist/TaskFlow-v1.0.0-release.apk` | 同一文件的交付副本，49.2 MB |

### 合并后权限核对（权威结论）

```bash
aapt2 dump badging dist/TaskFlow-v1.0.0-release.apk
```

关键输出：

```
package: name='cn.edu.cumt.taskflow' versionCode='1' versionName='1.0.0'
         compileSdkVersion='36'
targetSdkVersion:'36'
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
application-label:'TaskFlow'
launchable-activity: name='cn.edu.cumt.taskflow.MainActivity'
```

- 合并后的 `build/app/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml`
  中**只有一行 `uses-permission`**，即 AndroidX 自动加入的自定义权限，
  **没有任何联网或通知监听权限**。
- APK 里唯一出现的权限是 AndroidX 在打包阶段自动加入的应用内自定义签名权限
  `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`（供动态广播接收器使用），**不是联网权限**。
- **没有 `android.permission.INTERNET`**：debug / profile 清单里的开发用权限确实没有进入 Release 包；
  也没有 `BIND_NOTIFICATION_LISTENER_SERVICE` 等通知监听权限。
- 应用显示名 `TaskFlow`、包名 `cn.edu.cumt.taskflow`、启动 Activity、targetSdk 36 均正确。
- `apksigner verify` 通过，APK 使用模板自带的 debug 签名（可正常安装，上架前需换正式签名）。

---

## 七、未执行 / 无法执行的项目（如实说明）

| 验收项 | 状态 | 原因与替代方案 |
|---|---|---|
| APP 在真机/模拟器启动并截图 | ❌ 未执行 | 无模拟器、无连接真机。替代：17 个 widget test，含 3 种分辨率 + 字体缩放的布局验证 |
| 两种不同尺寸**实体设备**验证 | ❌ 未执行 | 同上；用 3 种逻辑分辨率的 widget test 替代 |
| 真机上的手势条 / 状态栏 / 刘海屏实拍 | ❌ 未执行 | 代码层用 SafeArea + AnnotatedRegion 处理，但未经真机确认 |
| 键盘弹出时输入框遮挡的**真机**验证 | ❌ 未执行 | 代码层 `resizeToAvoidBottomInset + SingleChildScrollView + viewInsets` 处理 |
| Android Studio / VS Code 图形化调试 | ❌ 未执行 | 未安装，不影响命令行构建 |
| 首次运行截图 | ❌ 无法提供 | 无设备；**没有用静态图或模拟界面冒充** |

这些限制已同时写入 `README.md` 与 `development_log.md`，未虚报测试或交付结果。

---

## 八、结论

- ✅ 工程可构建、代码零静态分析问题、17 个自动化测试全通过。
- ✅ 五大页面、导航、组件库、设计系统、交互与状态规范均已实现并有测试覆盖。
- ✅ 完全离线：Release 主清单无 INTERNET 权限，零第三方依赖，无在线接口。
- ⚠️ 真机安装与使用体验**尚未真实验证**，需要你连接 Android 设备后按 README 第三节操作。
