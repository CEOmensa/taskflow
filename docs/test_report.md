# TaskFlow Offline 1.0 — 实际测试报告

> 测试日期：2026-11-14 ｜ 执行环境：Windows 11 / Flutter 3.47.9 / Dart 3.13.7 / JDK 17.0.21
> 本报告只记录**真实执行过**的命令与结果，未执行的项目会明确标注。

> **2026-11-18 追加：V2.4 · 任务编辑 + 首页直达（项目一收口）**
> 详情页「编辑任务」接上同一个 `QuickAddSheet`（编辑模式），首页重要事项 /
> 今日待办直达详情，删除无入口的 `TaskFormPage`，PRD 导航口径同步四栏。
> 测试 255 → **264 条全绿**，`flutter analyze` 无问题；
> 模拟器实装并新增 5 张截图（23–27）。详细记录见文末
> 「V2.4（任务编辑 + 首页直达）验证记录」。

> **2026-11-17 追加：V2.3 · 任务页完整添加流程**
> 任务页原来只能「写名字 + 回车」，本版补上详细添加面板（复用 `QuickAddSheet`）、
> 备注字段、全天截止语义、预计耗时展示，并修掉面板变高后标题钻进状态栏的实机缺陷。
> 测试 247 → **255 条全绿**，`flutter analyze` 无问题；
> 模拟器实装并新增 6 张截图（17–22）。详细记录见文末
> 「V2.3（任务页完整添加流程）验证记录」。

> **2026-11-14 追加：第三方评审整改（第二轮）**
> 评审指出 5 项必须修正（标签对比度 1.74:1、任务滑动/勾选未接通、AI 卡片模拟数量误导、
> 弹窗与导航动效注释先行、适配缺证据），本轮已全部修复并补充可验证的自动化测试。
> 复测：`flutter analyze` **No issues found**、`flutter test` **65 用例全通过**。
>
> **2026-11-15 追加：第三轮验收整改**
> 评审确认上一轮 11 项已修，但新指出 7 项：跨页面演示数据不同步、快速添加擅自
> 设定截止时间、前台时间刷新不完整、收集箱 AI 演示状态易误解、交付文档指向旧包、
> 正式签名未落实、视觉约定待确认。本轮逐条处理，测试从 65 增至 **73 用例全通过**。
> 详细整改见 `development_log.md` 与新增的 `design_decisions.md`。
>
> **2026-11-15 追加：第四轮验收整改**
> 评审在 1.0.1 基础上指出 5 项：演示任务跨天被静默重置、详情页删除与列表不一致、
> 刷新计时器后台不停、release 构建可能误用 debug 签名、两项视觉决策待产品确认。
> 本轮逐条处理（第 1、2 项修复，第 3、4 项改造为可验证的机制，第 5 项补齐决策记录），
> 测试从 73 增至 **76 用例全通过**，产物为 `1.0.3+4`。
> 详细改动见 `development_log.md` 第十一节。
>
> **2026-11-15 追加：第五轮 · 栏目切换过渡调整**
> 反馈「160ms 过渡过快，感受不到页面变化」。过渡改为 **240ms + easeOutCubic**，
> 位移仍为方向感知的 14dp，淡入下限从 0.82 收到 0.90；顺带补上「过渡中途打开减少动画」
> 的收敛逻辑，并把"状态保留"从注释变成断言。
> 测试从 76 增至 **84 用例全通过**，产物为 `1.0.4+5`。
>
> **2026-11-15 追加：第六轮 · 收集箱左滑删除二次确认**
> 左滑到底直接删消息，误触即丢。改为「滑到触发位停住 → 确认窗口 → 确认后才删」，
> 取消/返回键/点外部均平滑复原；右滑转任务不变。
> 测试从 84 增至 **91 用例全通过**，产物为 `1.0.5+6`。
>
> **2026-11-15 追加：第七轮 · 右滑转任务 + 任务列表删除确认**
> 右滑消息不再只弹占位提示，而是打开确认面板（原文 + 可改任务名 + 未设置截止时间），
> 确认后写入共享演示数据源、消息标记「已转化」；任务列表左滑删除也补上二次确认，
> 撤销条改为 3 秒自动消失（顺带修掉「带 action 的 SnackBar 永不消失」的真 bug）。
> 测试从 91 增至 **104 用例全通过**，产物为 `1.0.6+7`。

> **2026-11-14 追加：UI/UX 视觉对齐**（对照《设计规范 V1.0》）。
> 重写设计令牌（Indigo/Slate 色板、六级字号、4pt 网格、16/12/8 圆角、4% 柔投影），
> 重构五大页面（首页 AI 状态卡+横向概览+横向时间轴+FAB、日历三色圆点+圆形选中态、
> 收集箱左滑删除右滑转任务+AI 闪烁指示器+3 筛选、任务逾期/今天/接下来分组+快速添加、
> 我的品牌 Logo+智能/基础/关于分组）、组件层（TaskCard 优先级竖条+圆环勾选弹跳、
> 骨架屏替代转圈、SecondaryButton 改 Primary Container 底）。
> 改动后复测：`flutter analyze` **No issues found**、`flutter build apk --release` 构建成功。
>
> ⚠️ 更正：当时写的「视觉全量对齐」表述过于乐观。更准确的说法是
> **主要视觉框架已落地，但对比度、任务交互、动效实现与设备适配并未闭环**，
> 上述问题在第二轮的第三方评审中被逐条指出，已完成整改（见下方第九节）。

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

分析范围覆盖 `lib/`（61 个 Dart 文件）、`test/`（6 个测试文件）。
`analysis_options.yaml` 的真实 lint 规则保持启用，**没有通过关闭检查来"通过构建"**。

---

## 三、自动化测试

```bash
env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy \
  NO_PROXY="localhost,127.0.0.1,::1" flutter test --no-pub
```

> 必须清掉代理变量：本机代理会拦截 flutter_tester 的本地 WebSocket
> （否则报 `Invalid WebSocket upgrade request`）。

**最终结果：`00:08 +104: All tests passed!`（104 个用例全通过，2026-11-15 第七轮复测）**

| 测试文件 | 用例 | 覆盖内容 |
|---|---|---|
| `design_system_test.dart` | 9 | 深浅色色板、月网格 42 格与周一起始、跨月月末溢出、同一天判断、演示数据聚合、AppCard 点击、StatusTag/FilterChip、Empty/Loading/Error 三态（骨架屏）、AppStateView 四态切换 |
| `app_navigation_test.dart` | 4 | App 启动与五个导航图标、首页 AI 状态卡、底部导航切换并保留页面状态、任务页分组筛选、主题设置真实切换深色 |
| `screen_adaptation_test.dart` | 4 | 360×640 / 412×915 / 600×960 三种逻辑分辨率遍历五大页面无布局异常、系统字体放大 1.35 倍仍可渲染 |
| `contrast_test.dart`（新增） | 40 | 用 WCAG 相对亮度公式逐对断言：7 种标签对 + 6 种前景文字 + 主/危险按钮 + 主次文字，浅深两套主题全部 ≥4.5:1；图形（色条/圆点/勾选圆）≥3:1；公式自检黑白 21:1 |
| `features_interaction_test.dart`（第二轮新增） | 8 | 快速添加真的进列表且空输入不新增、搜索只筛选不创建、勾选真的改变状态并进入「已完成」分组、左滑删除可撤销、收集箱删除可撤销且清空搜索不清筛选、确认弹窗 300ms 淡入+缩放、标签 1.6 倍字体不裁字、深色首页渲染且 FAB 无阴影 |
| `time_and_sync_test.dart`（第三轮新增） | 8 | 任务页勾选后首页待办数量同步减少、任务页删除后首页不再显示、快速添加无截止时间且不计入今日、前台停留跨分钟自动刷新、跨天日期自动更新、后台回前台立即刷新、收集箱 AI 状态标注「（演示）」、1.35 倍字体 + 多条事件时时间轴不溢出 |
| `round4_regression_test.dart`（第四轮新增） | 3 | 跨过午夜后用户添加的任务与勾选状态都保留（列表不再重新播种）、详情页删除真的移除并可撤销（与列表行为一致）、切后台停表且回前台恢复轮询 |
| `tab_transition_test.dart`（第五轮新增） | 8 | 过渡时长契约 240ms、向右/向左切的方向与 14dp 位移、导航选中态当帧响应、减少动画时零位移、连点三栏后停在最后一栏、切换前后页面 State 同一实例、搜索词跨切换保留 |
| `inbox_convert_test.dart`（第七轮新增） | 6 | 右滑打开确认面板（原文照抄 / 任务名可编辑 / 未设置截止时间 / 不调用在线服务）、改名创建后写入共享数据源且任务页可见、取消不创建、已转化消息再右滑只提示、详情面板走同一流程、空名称不可创建 |
| `task_swipe_confirm_test.dart`（第七轮新增） | 7 | 任务卡左滑停在 88dp 触发位且不消失、文案与危险样式、点删除后才移除并可撤销、提示条 3 秒自动消失、取消/返回键/点外部都复原 |
| `inbox_swipe_confirm_test.dart`（第六轮新增） | 7 | 左滑停在 −88dp 触发位且卡片不消失、标题/说明/按钮文案与危险样式、点删除后移除并可撤销、点取消/返回键/点外部都复原卡片、右滑不触发确认 |

中间出现过的失败均已修复并复测通过：
① 代理导致的 WebSocket 连接失败（清代理变量）；
② 首页/任务页结构变化导致旧断言失效（改为断言新分组标题与 AI 状态卡）；
③ 循环动画（骨架屏/AI 闪烁点）导致 `pumpAndSettle` 超时（AppShell 加 `TickerMode` 禁用非当前页动画 + 测试改用 `pump`）；
④ 窄屏/字体放大下的 RenderFlex 溢出（日历月份栏换行、概览卡数字加 `Flexible`）。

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

| 路径 | 版本 | 说明 |
|---|---|---|
| `build/app/outputs/flutter-apk/app-release.apk` | 1.0.6+7 | Flutter 构建原始输出 |
| `dist/TaskFlow-v1.0.6-internal.apk` | 1.0.6+7 | **当前交付包**，49.4 MB（51,797,878 字节） |
| `dist/TaskFlow-v1.0.5-internal.apk` | 1.0.5+6 | 第六轮包，历史记录 |
| `dist/TaskFlow-v1.0.4-internal.apk` | 1.0.4+5 | 第五轮包，历史记录 |
| `dist/TaskFlow-v1.0.3-internal.apk` | 1.0.3+4 | 第四轮包，历史记录 |
| `dist/TaskFlow-v1.0.2-release.apk` | 1.0.2+3 | 第三轮包，历史记录 |
| `dist/TaskFlow-v1.0.1-release.apk` | 1.0.1+2 | 第二轮包，历史记录 |
| `dist/TaskFlow-v1.0.0-release.apk` | 1.0.0+1 | 第一轮包，历史记录，请勿再分发 |

### 1.0.6+7 的实际构建（2026-11-15，走 `tools/build_apk.sh --internal`）

```
文件名：dist/TaskFlow-v1.0.6-internal.apk
大小：  51,797,878 字节（49.4 MB）
包名：  cn.edu.cumt.taskflow
版本码：7
版本名：1.0.6
签名：  C=US, O=Android, CN=Android Debug
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
✅ 与内部测试模式一致（debug 证书）

SHA-256：4EE8E1B1BC12BCDCF5E7D99369E39292F297B2D84181B553E661927D936C87D2
```

`aapt2 dump badging` 复核：仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，无 INTERNET。

### 1.0.5+6 的实际构建（2026-11-15，走 `tools/build_apk.sh --internal`）

```
文件名：dist/TaskFlow-v1.0.5-internal.apk
大小：  51,797,878 字节（49.4 MB）
包名：  cn.edu.cumt.taskflow
版本码：6
版本名：1.0.5
签名：  C=US, O=Android, CN=Android Debug
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
✅ 与内部测试模式一致（debug 证书）

SHA-256：6C6CBBC403D36F1F9552469C39E0CC6CE22E44E587F8988DD7BE0978776410E7
```

`aapt2 dump badging` 复核：仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，无 INTERNET。

### 1.0.4+5 的实际构建（2026-11-15，走 `tools/build_apk.sh --internal`）

```
文件名：dist/TaskFlow-v1.0.4-internal.apk
大小：  51,732,342 字节
包名：  cn.edu.cumt.taskflow
版本码：5
版本名：1.0.4
签名：  C=US, O=Android, CN=Android Debug
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
✅ 与内部测试模式一致（debug 证书）

SHA-256：E1E0465FFDBF386C24AADAE483A17671C4256191907324B5FAFAFCDFFAD4BE45
```

`aapt2 dump badging` 复核：仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，
**无 `android.permission.INTERNET`**——离线承诺在本轮未破坏。

> 与 1.0.3 的字节数恰好相同（51,732,342），但 SHA-256 不同：本轮改的是动画参数
> 与控件结构，dex 增量被 zip 压缩抵消。判断是否为同一份包**只能看哈希**，不能看大小。

### 1.0.3+4 的实际构建（2026-11-15，走 `tools/build_apk.sh`）

```bash
./tools/build_apk.sh
# ==> 内部测试构建（debug 证书，产物不可发布）
# Running Gradle task 'assembleRelease'...  59.9s
# √ Built build\app\outputs\flutter-apk\app-release.apk (49.3MB)
```

脚本输出（真实记录）：

```
包名：  cn.edu.cumt.taskflow
版本码：4
版本名：1.0.3
签名：  C=US, O=Android, CN=Android Debug
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
✅ 与内部测试模式一致（debug 证书）

SHA-256：672AEF3E1E8213AC28E1A63C7FC7D8551BD4796C78347F09A054D76B51311B07
```

**签名拦截实测**（本轮新增的机制，两条路径都跑过）：

```bash
cd android && ./gradlew :app:assembleRelease --dry-run
# BUILD FAILED —— release 构建已中止：找不到 android/key.properties

./gradlew :app:assembleRelease --dry-run --android-project-arg allowDebugSigning=true
# 或经 flutter：flutter build apk --release --android-project-arg allowDebugSigning=true
# BUILD SUCCESSFUL
```

证书指纹与 1.0.0–1.0.2 完全相同（`81e05a66...`），说明四个包确实是同一张 debug 证书，
可以互相覆盖升级。

**权限核对**：仍然没有 `android.permission.INTERNET`。APK 里唯一的权限声明是

```
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
```

这是 AndroidX Core 在 `targetSdk ≥ 34` 时为动态注册的广播接收器自动注入的
**应用自定义签名级权限**（不是系统权限，不弹授权框，不出现在应用商店权限列表）。
1.0.0 / 1.0.2 的包里有同一条，属于既有行为，此前报告只强调了"无 INTERNET"，未逐条列出。

`1.0.2+3` 的核对输出（`aapt2 dump badging`，2026-11-15 实测）：

```
package: name='cn.edu.cumt.taskflow' versionCode='3' versionName='1.0.2' ...
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
```

SHA-256：

```
981D1B72A3F701439350522B3241FA986FDC8AD6BC8056306B97FB1F7B9CEE81
```

签名（`apksigner verify --print-certs`）：

```
Signer #1 certificate DN: C=US, O=Android, CN=Android Debug
Signer #1 certificate SHA-256 digest: 81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
```

**依然是 debug 证书**——这一点评审说得对，只能内部测试。正式签名方案
（keystore 生成、备份、升级策略、`key.properties` 如何生效）见
`docs/release_signing.md`。

> **注意（1.0.3 起逻辑已变）**：早期设计是「有 key.properties 就用正式签名，
> 没有就退回 debug」，第四轮评审指出这会让人误把测试包当正式包发布。
> 现在缺少 `key.properties` 时 release 构建**直接失败**，内部测试必须显式传
> `allowDebugSigning=true`，产物也改名带 `-internal`。

**依然没有 `android.permission.INTERNET`**：离线承诺在四轮整改后都没有被破坏。
`versionCode` 依次为 1 / 2 / 3 / 4，同一 debug 证书下可以直接覆盖升级。

### 第一轮包的权限核对（历史记录，保留备查）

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
| APP 在真机/模拟器启动并截图 | ❌ 未执行 | 无模拟器、无连接真机。替代：104 个 widget test，含 3 种分辨率 + 1.35/1.6 倍字体缩放、浅深两套主题、可注入时钟下的跨分钟/跨天/回前台刷新验证 |
| 两种不同尺寸**实体设备**验证 | ❌ 未执行 | 同上；用 3 种逻辑分辨率的 widget test 替代 |
| 真机上的手势条 / 状态栏 / 刘海屏实拍 | ❌ 未执行 | 代码层用 SafeArea + AnnotatedRegion 处理，但未经真机确认 |
| 键盘弹出时输入框遮挡的**真机**验证 | ❌ 未执行 | 代码层 `resizeToAvoidBottomInset + SingleChildScrollView + viewInsets` 处理 |
| Android Studio / VS Code 图形化调试 | ❌ 未执行 | 未安装，不影响命令行构建 |
| 首次运行截图 | ❌ 无法提供 | 无设备；**没有用静态图或模拟界面冒充** |

这些限制已同时写入 `README.md` 与 `development_log.md`，未虚报测试或交付结果。

---

## 八、结论

- ✅ 工程可构建、代码零静态分析问题、104 个自动化测试全通过。
- ✅ 五大页面、导航、组件库、设计系统、交互与状态规范均已实现并有测试覆盖。
- ✅ 完全离线：Release 主清单无 INTERNET 权限，零第三方依赖，无在线接口。
- ⚠️ 真机安装与使用体验**尚未真实验证**，需要你连接 Android 设备后按 README 第三节操作。


---

## 九、第二轮整改验收（对照第三方评审）

| # | 评审问题 | 处理 | 可验证证据 |
|---|---|---|---|
| 1 | 状态标签对比度 1.74:1 / 2.06:1，深色按钮 4.47:1 | 拆出「填充 / 实心底 / 前景文字 / 标签对」四种颜色角色，浅深各一套 | `contrast_test.dart` 40 项断言，最低 4.76:1（次要文字），标签最低 6.37:1 |
| 2 | TaskCard 滑动能力没接到任务列表，勾选只弹提示 | 任务页传入 `onDismissed`；勾选真实改写内存状态并触发 200ms 动效；删除可撤销 | `features_interaction_test.dart` 勾选/删除/撤销 3 个用例 |
| 3 | 快速添加实际执行搜索，未创建任务 | 搜索与快速添加彻底分离；快速添加写入内存列表并置顶 | 用例「快速添加真的把演示任务加进列表」+「搜索只筛选，不会创建任务」 |
| 4 | 首页 AI 卡片显示模拟拦截数量 | 改「AI 功能尚未启用 / 本地模型与通知监听将在后续阶段接入」+「未接入」徽标，删除模拟数字 | `ai_status_card.dart`；测试断言该文案 |
| 5 | 弹窗注释写 300ms 动效但只配了颜色；底部导航无过渡 | 弹窗改 `showGeneralDialog` 实现 300ms easeOutCubic 淡入+0.94→1.0 缩放；tab 切换加 160ms 上移+淡入 | 用例「确认弹窗带 300ms 淡入 + 轻微放大动效」 |
| 6 | 深色首页 FAB 仍带阴影 | 深色下 `boxShadow: null`，全局统一 | 用例「深色主题下首页可正常渲染且 FAB 不带阴影」 |
| 7 | 未找到统一「点击空白收起键盘」 | `AppScaffold` 增加 `dismissKeyboardOnTap`（translucent 兜底，不抢按钮手势）；两个表单页同样处理 | 代码层；真机手感仍需设备验证 |
| 8 | 跨天后「今天」仍指向旧日期 | 新增 `TodayAwareMixin`，应用回到前台时刷新 `now`；首页/日历/任务/收集箱全部接入 | 代码层；跨天真机场景待设备验证 |
| 9 | 首页时间轴未只筛「接下来」 | `CalendarEvent.hasNotEndedAt(now)` 过滤，并按开始时间排序，进行中额外标注 | 代码层 |
| 10 | 「我的」文案与 PRD 冲突 | 「本地模型导入、切换与管理」/「查看数据占用与清理」，占位页同步说明不提供下载与导出 | `profile_page.dart` |
| 11 | 规范自身冲突（标签圆角 8/6dp 等） | 新增 `design_decisions.md` 逐条裁定 7 项冲突 | 文档 |

### 仍未闭环（本轮无法靠代码解决）

- **真机验收**：无模拟器、无真机，键盘手感、手势条、刘海屏、系统字体、深浅色实拍全部未验证。
  自动化测试只能证明「布局不溢出、对比度达标、交互状态正确」，不能替代真机体验。
- **真机性能**：tab 切换的 `Opacity` 过渡在低端机上的掉帧情况未知。
- **SVG 空状态插画**：按裁定改用线性图标，并已在 `ui_design_system.md` 如实标注差异。


---

## 十、第三轮整改验收（对照第二次评审）

评审结论：「1.0.1 有明显改进，可作为项目一第二版测试稿；暂不建议正式验收通过。」
本轮不再讨论观感，只解决它点名的 7 个具体问题。

| # | 评审问题 | 处理 | 可验证证据 |
|---|---|---|---|
| 1 | 任务页与首页演示数据不同步（两页各拿一份 mock） | 新增 `DemoTaskStore`（`ChangeNotifier` 单例）作为**全应用唯一一份**演示任务；任务页写入，首页订阅并重算统计；首页勾选也接上了 | 用例「任务页勾选后，首页今日待办数量同步减少」「任务页删除后，首页不再显示该任务」 |
| 2 | 快速添加擅自把截止时间设成「一小时后」 | `TaskItem.dueAt` 改为**可空**；快速添加创建「未设置截止时间」的任务，卡片/详情/分组全部兼容空值，并明确不判逾期 | 用例「快速添加的任务没有截止时间，也不会计入今日待办」 |
| 3 | 前台停留时时间不刷新（只有回前台/点今天才刷新） | `TodayAwareMixin` 增加 20s 前台轮询，**分钟变化才重建**（秒级重建只烧帧）；日历演示事件改为按天懒生成；新增 `AppClock` 可注入时钟以便测试 | 用例「应用一直开着时，跨分钟会自动刷新」「跨天后首页日期自动变成新的一天」「从后台切回前台会立即刷新时间」 |
| 4 | 收集箱仍显示「AI 提取中…」「已生成任务」，与首页「AI 未启用」冲突 | 四个状态文案统一加「（演示）」；闪烁点在「减少动画」时退化为常亮点 | 用例「收集箱的 AI 状态明确标注「演示」」 |
| 5 | 交付文档仍指向 1.0.0 包 | README 版本/产物/安装命令/哈希/验证日期全部更新，历史包单列并标注「不要再分发」；本报告的产物表同理，旧核对输出移入「历史记录」 | 文档 |
| 6 | 正式签名方案未落实 | `build.gradle.kts` 支持读 `android/key.properties`，存在则用正式签名、不存在退回 debug；新增模板与 `docs/release_signing.md`（生成、备份、升级策略、换签名的后果） | 两条路径实测：无 key.properties 时构建成功，`apksigner` 显示 `CN=Android Debug` |
| 7 | 视觉约定变更（线性图标替代 SVG、上移+淡入替代共享轴）待确认 | 已在 `docs/design_decisions.md` 逐条记录；本轮把「待产品确认」单列出来，等真机看效果再拍板 | 文档 |

### 顺带修掉的两个真实缺陷

1. **首页时间轴在大字体下溢出**：原高度公式是「112 × 字体缩放系数」，1.35 倍 + 两行标题时溢出 2~22px
   （真机表现为底部黑黄条）。改成 `IntrinsicHeight` + 卡片按内容撑高，不再依赖任何魔法数字。
   这个 bug 昨晚没暴露，因为测试跑在 23:09，当天只剩一条事件。
2. **单例数据在测试间互相污染**：共享 store 上线后，上一条用例新增的任务会留在下一条用例里。
   已在各测试文件 `setUp` 中调用 `resetForTest()`。

### 仍未闭环（只能靠真机）

- **没有任何真机/模拟器安装与操作记录**：这是评审暂不建议验收通过的主要原因，本轮依然无法解决。
  自动化测试能证明「状态同步、时间刷新、布局不溢出」，不能证明「键盘弹出不遮挡」「手势条不压内容」
  「低端机上 tab 过渡不掉帧」。
- **正式签名证书没有生成**：这需要你亲自设置密码并备份，不适合由我代劳。
- **从 1.0.1 覆盖升级到 1.0.2 未实测**：同证书 + versionCode 递增，理论可行。

---

## 十一、第四轮整改验收（对照第三次评审）

评审结论：「暂不建议正式验收通过」，列出 5 项，其中 3 项是行为不一致、2 项是风险控制。

| # | 评审问题 | 处理 | 可验证证据 |
|---|---|---|---|
| 1 | 演示任务跨天被静默重置（连用户操作一起清掉），且提示只说「退出应用后恢复」 | 去掉跨天重播，种子数据整个进程只播种一次；跨天只重算「今天/已逾期」这类派生状态；任务页文案明确写出「跨过午夜不会清空，昨天没做完的会归入已逾期」 | 用例「应用跨过午夜后，用户添加的任务与勾选状态都还在」——跨天前后总数都是 10 项，`task-003.isCompleted == true` |
| 2 | 详情页「删除任务」只弹提示，与列表左滑删除不一致 | `TaskDetailPage` 改为 `StatefulWidget` 并订阅 `DemoTaskStore`；删除走 `removeById` + 返回列表 + 可撤销 SnackBar，与左滑完全同一路径；顺带去掉会过期的 `TaskDetailArgs.now`，改用 `TodayAwareMixin` | 用例「详情页删除任务与列表一致：真的删除，并且可以撤销」——断言总数 9→8、任务消失、撤销后恢复为 9 |
| 3 | 刷新计时器没有在切后台时暂停，耗电只能靠代码推断 | 新增 `AppTicker` 单例：五个页面共享**一个** 20s 计时器；`inactive/hidden/paused/detached` 一律停表，`resumed` 立即强制刷新并重启 | 用例「切到后台会停掉时间轮询，回前台再恢复」——断言 `isTicking` 由 true → false → true，且回前台显示「晚上好」 |
| 4 | 正式构建可能在缺签名时退回 debug，存在误发布风险 | release 任务 + 缺 `key.properties` + 未显式放行 → `GradleException` 中止构建；内部测试改由 `--android-project-arg allowDebugSigning=true` 显式放行；新增 `tools/build_apk.sh` 自动判断模式、核对证书指纹、按签名类型命名产物 | 实测 `./gradlew :app:assembleRelease --dry-run` 构建失败并打印指引；加放行参数后 `BUILD SUCCESSFUL`；`build_apk.sh` 输出「✅ 与内部测试模式一致（debug 证书）」 |
| 5 | 线性图标替代 SVG、上移淡入替代共享轴，仍待确认 | 动效先改一版：从「上移 6dp」改为**方向感知的水平位移 14dp**（向右切从右滑入，反之从左），位移方向表达层级；两项的代价与回退清单写入 `design_decisions.md` 附录 | 代码 `app_shell.dart` 的 `_enterDx`；文档附录含「若要完整共享轴，需改哪三处、各付什么代价」 |

### 本轮新增的测试（3 个）

| 用例 | 断言重点 |
|---|---|
| `应用跨过午夜后，用户添加的任务与勾选状态都还在` | 23:50 加任务、勾任务 → 推进到次日 00:05 → 总数仍 10、新任务在、勾选状态在、旧任务变逾期但没被删 |
| `详情页删除任务与列表一致：真的删除，并且可以撤销` | 旧文案「不会真的删除」消失；确认后总数 9→8 且回列表；撤销后恢复 9 |
| `切到后台会停掉时间轮询，回前台再恢复` | `AppTicker.isTicking` true→false→true；回前台时间立即对齐 |

### 仍然没闭环（第四次如实说明）

- **真机验收依旧是空白**，而这正是三次评审共同的保留意见。评审这次列了 6 项真机检查
  （安装启动、五页切换与返回、任务增删勾选撤销、键盘与手势条遮挡、深浅色/大字体/减少动画、
  1.0.1→1.0.2 覆盖升级、跨天表现），我一项都没法执行。
  widget test 能证明状态机与布局不崩，证明不了「键盘弹出时输入框是否被挡」「手势条是否压住内容」
  「低端机掉不掉帧」——这些只能上设备。
- **后台耗电未实测**。代码层面已停表，但「停表之后还耗不耗电」需要真机电池统计，
  不能凭代码断言。
- **1.0.5 → 1.0.6 覆盖升级未实测**。同一 debug 证书、versionCode 6→7，理论可覆盖。
- **正式 keystore 仍未生成**（密码与备份属于账号级决定）。

---

## 十二、第五轮：底部栏目切换过渡（2026-11-15）

反馈：「160ms 的过渡显得过快，用户不容易感受到页面变化。」本轮只动主页面切换，不碰子页面与勾选动画。

| 要求 | 实现 | 可验证方式 |
|---|---|---|
| 时长 160 → 240ms，柔和缓动 | `AppShell.tabTransitionDuration = 240ms`；`CurvedAnimation(curve: Curves.easeOutCubic)`，位移与透明度共用同一条曲线 | 用例断言常量；位置采样 t=0 为 14dp、t=240ms 为 0 |
| 保留方向感知、位移克制 | `_enterDx = 目标 index > 当前 index ? +1 : -1`，24px→**14dp** 沿用 | 首页→日历 t=0 时 x=+14；任务→日历 t=0 时 x=−14 |
| 轻微淡入、不闪白、导航当帧响应 | `FadeTransition` 0.90→1.0（原 0.82）；底部导航是纯 Stateless，无隐式动画，选中态随 `setState` 当帧生效 | 用例「底部导航的选中态在点击当帧就响应」 |
| 保留页面状态、连点不错乱 | `IndexedStack` + `TickerMode` 不变；`_enterDx` 移入 `setState` 同帧生效；`forward(from: 0)` 先停旧动画 | 用例「切换前后日历页 State 是同一实例」+「搜索词保留」+「连点三次后停在最后一栏」 |
| 减少动画时取消过渡 | `_switchTab` 与 `didChangeDependencies` 双处判断，含"过渡中途打开减少动画" | 注入 `FakeAccessibilityFeatures(disableAnimations: true)`，一帧后位移 0、opacity 1 |

**新增 `test/tab_transition_test.dart`（8 个用例），总数 76 → 84。**

副作用与取舍：`FadeTransition` + 缓存的 `AnimatedBuilder.child` 意味着切换期间五个页面**一次都不重建**，
动画帧只更新 RenderObject；opacity 到 1.0 后 `FadeTransition` 自动跳过合成层，静态时零开销。

仍未验证：真机手感（240ms 是否"够慢但不拖"）只能上手感受，widget test 只能证明数值与状态正确。

---

## 十三、第六轮：收集箱左滑删除二次确认（2026-11-15）

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 左滑到触发位松手弹确认，卡片不得消失 | 手写 `SwipeConfirmCard`：松手先吸附到 **−88dp** 停住，再 `await` 确认；不像 `Dismissible` 那样先滑出屏幕 | 用例断言弹窗出现后卡片条数不变，且卡片左边界恰好偏移 88dp（±8） |
| 2. 文案与危险样式 | 标题 `删除这条消息？`、说明 `删除后将从收集箱移除。`、按钮 `取消`/`删除`，`PrimaryButton(dangerous: true)` | 用例逐条断言文案，并读 `PrimaryButton.dangerous == true` |
| 3. 确认后才删、沿用提示条与撤销 | 确认后滑出 180ms → `onDismissed` → 原 `_delete`（SnackBar + 撤销） | 用例断言条数 −1、出现「已删除该消息（演示数据）」、点撤销恢复到原条数 |
| 4. 取消 / 返回键 / 点外部 → 平滑复原 | `confirmDismiss` 返回 false 时 `_runTo(0)`，220ms easeOutCubic | 三条用例各自验证：弹窗关闭、条数不变、位置回到原位；其中「取消」那条额外断言中间帧位于触发位与原位之间 |
| 5. 右滑不受影响 | 两个方向拆成独立回调，右滑路径无任何确认逻辑 | 用例断言右滑不出现确认框、条数不变、卡片归位、仍给出「尚未接入」提示 |
| 6. 演示告知 | 弹窗脚注「演示数据：只从当前列表移除，不会写入真实数据库。」；页面顶部原有演示说明保留 | 用例断言脚注文案存在 |

**新增 `test/inbox_swipe_confirm_test.dart`（7 个用例），总数 84 → 91。**

一处实现取舍：`Dismissible.confirmDismiss` 看似能直接满足需求，但它的执行顺序是
「先滑到底 → 再问确认」，弹框时卡片已整张滑出屏幕，取消后从屏幕外滑回来，
观感是「删掉了又冒出来」——与要求 1 冲突。详见 `design_decisions.md` 第 12 条。

仍未验证：真机上的手势手感（88dp 触发位是否偏长/偏短、甩动阈值是否合适），
只能在设备上试；widget test 只能验证阈值判定逻辑与状态一致性。

---

## 十四、第七轮：右滑转任务 + 任务列表删除确认（2026-11-15）

### 1. 收集箱右滑「转为任务」

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 右滑到触发位松手后打开确认面板，不直接建任务 | `SwipeConfirmCard` 右滑分支先 `_runTo(0)` 归位，再回调 `_handleConvert` → `ConvertToTaskSheet.show` | 用例断言面板出现时 `DemoTaskStore.total` 仍是 9 |
| 2. 展示原文与可编辑任务名；取不到截止时间就显示「未设置截止时间」 | 原文用 `message.detail` 原样放进引用块；任务名 `AppTextField` 预填（去来源/说话人前缀）；截止时间固定「未设置截止时间」并说明「演示版本不解析消息里的时间」（**第八轮已改为识别 + 核对，见第十五节**） | 用例断言 `find.textContaining('因运动会场地占用')`、输入框初值等于去掉 `【教务通知】` 后的文本、`find.text('未设置截止时间')` |
| 3. 可改名；取消关闭不创建；「创建演示任务」写入共享数据源 | 面板 pop 任务名或 null；页面据此 `DemoTaskStore.instance.add(...)` | 用例：改名后创建，切任务页看到 `共 10 项` 与新任务标题；取消后 total 仍 9 |
| 4. 创建后任务页可见、消息标记已转化、给清晰提示、重复右滑给提示 | 任务进共享数据源（首页/任务页同步）；消息 `copyWith(status: converted)`；卡片显示绿色 `已转化（演示）` 标签；`AppFeedback` 提示「已创建演示任务，退出应用后不会保存」；已转化再右滑提示「这条消息已转为演示任务，不能重复创建」 | 四条用例分别断言提示文案、标签存在、任务页可见、重复右滑不再开面板 |
| 5. 不调用在线服务、不假装本地 AI，界面明确标注演示 | 预填名只用字符串规则（去前缀），分类用关键词命中；面板底部写明「不调用在线服务，也没有接入本地 AI」，并说明任务只在内存里 | 用例断言 `find.textContaining('不调用在线服务')`；`AndroidManifest` 仍无 INTERNET |
| 6. 左滑删除的确认与撤销保持正常 | 未改动删除链路，只把 `SwipeConfirmCard` 上移到设计系统并复用 | 第六轮的 7 条删除用例全部仍通过 |

额外：消息详情面板里的「转为任务」原先也只是一句占位提示，这次改成 pop 一个信号，
等面板关闭后再打开同一个转化面板（不在弹窗上叠弹窗）。

### 2. 任务列表左滑删除确认

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 左滑到触发位松手弹确认，卡片不得消失 | `TaskCard` 用 `SwipeConfirmCard` 替换 `Dismissible`，松手吸附到 −88dp 再询问 | 用例断言弹窗出现时 `TaskCard` 条数不变，且卡片左边界恰偏移 88dp（±8） |
| 2. 标题 / 说明 / 按钮 / 危险样式 | 标题「删除这条任务？」，说明「删除后将从任务列表移除。」，按钮「取消」「删除」，删除走 `dangerous: true` | 用例逐条断言文案，并读 `PrimaryButton.dangerous == true` |
| 3. 点删除才移除，沿用底部提示条与撤销，3 秒后自动消失 | 确认后滑出 → `_dismiss` → `SnackBar(duration: 3s, persist: false, action: 撤销)` | 用例断言条数 −1、提示文案出现、撤销后恢复；另一条用例断言 2 秒仍在、3 秒后消失 |
| 4. 取消 / 返回键 / 点外部都平滑复原 | `onConfirmEnd` 返回 false → `_runTo(0)`（220ms easeOutCubic） | 三条用例分别验证，其中「取消」还断言中间帧位于触发位与原位之间 |
| 5. 右滑行为保持可用 | 任务卡不传 `startBackground`，右滑被 clamp 在 0，不触发任何操作与确认 | 代码层面 `_canSwipeRight` 为 false；首页「今日待办」同样不带任何滑动删除 |
| 6. 演示告知 | 弹窗脚注「演示数据：只从当前列表移除，不会写入真实数据库。」 | 用例断言脚注文案 |

> 文案说明：需求原文把收集箱那套「删除这条消息？」「删除后将从收集箱移除。」
> 复制到了任务列表这条上。任务卡上写“消息”会直接说错对象，所以按任务改写了措辞，
> 结构与样式完全一致；若要逐字一致，改 `tasks_page.dart` 的 `_confirmDelete` 一处即可。

### 3. 本轮顺带修的真 bug

`SnackBar.persist` 的默认值是 `action != null`（见 `snack_bar.dart`），
所以**带「撤销」按钮的提示条永远不会自动收起**，`duration` 被忽略。
收集箱那条从第六轮起就有这个问题，只是当时没有断言「它真的消失了」。
两处都补了 `persist: false`，并新增真断言用例。

**新增测试文件 2 个（13 条用例），总数 91 → 104。**

仍未闭环：真机手感（转化面板在键盘弹起时的高度、88dp 触发位、3 秒是否够点撤销）、
消息「已转化」标记只存在页面 State 里（未持久化）、正式 keystore 未生成。

---

## 十五、第八轮：截止时间识别与核对（2026-11-15）

### 1. 六条要求逐条对照

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 打开面板时从原文识别截止时间，相对时间结合接收时间推算 | 新增 `DueParser.parse(text, receivedAt:, now:)`：相对词（今天/明天/后天/周X/下周X）一律相对 `receivedAt` 推算，`now` 只用于判断是否已过期 | 单元用例：`明天下午五点` → 明天 17:00；`周六早上九点`（5 小时前收到）→ 周六 09:00；23:50 收到仍取次日 |
| 2. 结果显示在可编辑的截止时间字段，注明「根据消息识别，请核对」，可改可清除 | 面板截止时间块显示识别值 + 该提示 + 「识别依据：“…”」；`修改日期` / `修改时间` / `清除` 三个入口，改过后标签变成「已按你的修改保存」 | 用例断言 `find.text('明天 17:00')`、`find.text('根据消息识别，请核对')`、`find.textContaining('识别依据：「明天下午五点')`；改日期用例断言 `11月20日 周五 17:00` 且旧标签消失；清除用例断言回到「未设置截止时间」 |
| 3. 没提时间 / 表达模糊 / 无法可靠判断 → 显示未设置 + 手动入口，不猜测 | 三种状态：`none`、`unclear`（含多个日期、只有时间且已过、日期已过、无法换算出时刻）、`dateOnly`。未识别时给「选择日期」入口，没有日期时「添加时间」禁用 | 用例：`认不出时间：显示未设置并提供手动入口` 断言原因文案存在、点「添加时间」不弹时间选择器；单元用例覆盖多日期冲突、已过期、`8点` 无时段词等 |
| 4. 只明确日期时不擅自补 23:59 | `DueGuess` 把日期与时刻分开；写库时 `TaskItem.dueHasTime = false`，文案显示「明天（全天）」，逾期按日期粒度判断 | 用例断言面板显示 `明天（未指定时间）`、`find.textContaining('23:59')` 与 `'00:00'` 均不存在；创建后 `task.dueAt == 明天 00:00` 且 `dueHasTime == false`、`dueLabel == '明天（全天）'` |
| 5. 确认后写入共享演示数据源，成功后再移除原消息；取消或失败保留消息 | `_convert` 先 `DemoTaskStore.add`（`try/catch` 兜底），成功后才 `removeAt`；失败提示「创建失败，消息仍保留在收集箱」；移除配「撤销」，任务与消息成对回滚 | 用例：创建成功后 `find.text(summary)` 为 `findsNothing` 且 `DemoTaskStore.total == 10`；撤销后 total 回 9、消息回列表；取消用例断言 total 仍 9、消息仍在 |
| 6. 继续离线演示，本地规则识别，界面说明需核对，不声称 AI 已接入 | 识别器是纯 Dart 正则 + 规则，无网络、无第三方依赖；面板底部保留「不调用在线服务，也没有接入本地 AI」 | 用例断言该文案；`AndroidManifest` 仍无 INTERNET 权限；`pubspec.yaml` 仅 `flutter` + `flutter_localizations` |

### 2. 新增/调整的测试

| 文件 | 条数 | 覆盖点 |
|---|---|---|
| `test/inbox_due_parse_test.dart`（新） | 25 | 日期 + 时间组合（下午五点 / 中午十二点 / 晚上八点半 / 全角冒号）、只到日（明天上课前 / 11月18日 / 本月18号 / 月底）、不猜测（无时间 / 空文本 / 多日期冲突 / 只给时间且已过 / 日期已过 / 无时段词 / 下周·尽快 / 2月30日）、跨午夜边界 |
| `test/inbox_due_suggest_test.dart`（新） | 8 | 面板三态、改日期、改时间、清除、创建后写入 17:00、只到日不补时刻、取消不写数据源 |
| `test/inbox_convert_test.dart` | 6 → 7 | 适配「创建成功后移出收集箱」与「多日期冲突留空」，新增撤销用例 |
| `test/screen_adaptation_test.dart` | 4 → 7 | 三种分辨率下「转为任务」面板在 1.35 倍字体时不溢出 |

**总数 104 → 141；`flutter analyze` → No issues found；`flutter test` → 141 通过。**

### 3. 本轮的实现取舍

- **截止时间不做成自由输入框**：日期时间用系统 `showDatePicker` / `showTimePicker`，
  面板里是一块只读展示 + 三个动作按钮。自由文本输入需要再写一层解析与校验，反而更容易
  让用户输进一个存不下的字符串。
- **没有日期时禁用「添加时间」**：允许只选一个时刻，就必须替用户猜一个日期。
- **只到日的任务在数据层留标记**（`dueHasTime`），而不是存 `23:59` 蒙混过去——
  存 23:59 会在详情页、时间轴上显示一个用户从没设过的时刻。

### 4. 仍未验证

1. 真机：日期/时间选择器在小屏 + 键盘弹起时的遮挡、`历史版本` 覆盖安装后的表现。
2. widget test 环境默认英文 locale，因此选择器按钮断言走 `OK`（真机中文环境是「确定」），
   两种都已在用例里兼容。
3. 识别器只覆盖中文常见写法；英文日期、「下个月初」这类不认，按设计留空。

---

## 十六、第九轮：转化后的状态流转与左右滑动统一（2026-11-15，v1.0.8）

### 1. 要求逐条对照

#### 一、转化后的消息状态

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 先建任务，成功后再更新消息状态 | `_convert` 固定顺序：`DemoTaskStore.add` → 成功 → `setState` 改消息；`catch` 里把刚加的任务删掉并提示「创建失败，消息仍标记为未处理」 | 用例 `取消面板：消息仍是未处理…`、`系统返回键关面板…` 断言任务数与「未处理」计数都不变 |
| 2. 已转化不再出现在「未处理」，出现在「已转化」「全部」，各列表数量同步 | 不再 `removeAt`，改为 `copyWith(status: converted, convertedToTask: true, convertedTaskId:)`；筛选标签改用 `AppFilterChip.count` 显示实时条数 | 用例 `三个筛选标签上都带实时计数…`（7 / 5 / 2）、`转化成功后：…三个计数同步变化`（7 / 4 / 3）、`已转化消息：不在「未处理」里，在「已转化」和「全部」里` |
| 3. 保留原始消息，并关联新建的任务 | 新增 `InboxMessage.convertedTaskId`；详情面板显示「已转化为任务「xxx」」 | 用例 `消息详情里能看到它变成了哪条任务` 断言该文案 |
| 4. 再次操作已转化消息只提示「该消息已转化为任务」 | `_handleConvert` 先按 id 取最新状态，`isConverted` 就直接 `AppFeedback`；右滑底层字样也变成「已转化」 | 用例 `再次操作已转化消息：只提示，不重复建任务`：右滑与详情面板两条入口都断言提示存在、`ConvertToTaskSheet` 不存在、任务数仍是 10 |
| 5. 取消或失败时消息仍「未处理」，不产生重复任务 | 面板返回 `null` 时直接 return；`_converting` 标记兜住重复触发 | 同上两条取消/返回键用例 |

#### 二、统一左右滑动画

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 跟手、触发距离、速度、缓动、回弹一致；图标文案分别对应「删除」「转为任务」 | 两侧共用 `_onDragUpdate` / `_onDragEnd`：同一 `triggerOffset = 88`、同一 `_flingVelocity = 600`、同一 `Curves.easeOutCubic`、同一 220ms 归位 / 180ms 滑出 | 用例 `右滑打开「转为任务」面板：卡片停在触发位…` 断言右滑后位移 = +88±8；左滑对应用例断言 -88±8 |
| 2. 右滑到触发位松手 → 打开面板，确认过程中卡片不消失 | `await _runTo(+88)` 之后再 `await onStartAction()`（面板未来完成才继续） | 同一用例断言面板在场时 `cardCount` 不变、位移仍在 +88 |
| 3. 取消 / 返回键 / 点外部关闭 → 平滑复原 | 面板关闭后走同一个 `_runTo(0)` | 用例 `取消转化面板：卡片平滑滑回原位…` 断言中途帧在 (原位, 触发位) 之间、最终精确回到原位 |
| 4. 确认并创建成功 → 自然恢复或更新状态；在「未处理」里随后移出 | 面板关闭 → 卡片归位 → 状态变更；「未处理」筛选下等 260ms（≈回弹时长）再移出 | 用例 `在「未处理」列表里转化：卡片先滑回原位，再移出列表` 逐帧确认「面板消失那一帧卡片还在」，再推进 400ms 后消失 |
| 5. 创建失败 → 卡片复原、状态不变、给失败提示 | `try/catch` 包住写入，失败删任务 + 提示，状态不动 | 写入路径不会抛异常的演示数据下无法构造真实失败，逻辑上以 `catch` 兜住（与第八轮一致） |
| 6. 快速连续滑动 / 重复点击不跳动、不重复弹窗、不重复创建 | `_converting` 早退 + `SwipeConfirmCard._gesture` 代次守护（旧异步链回来发现过期即退出） | 用例 `再次操作已转化消息…` 断言任务数恒为 10；`SwipeConfirmCard` 的 `_gesture` 逻辑沿用第六轮已覆盖的用例 |

#### 三、保留现有能力

| 要求 | 状态 |
|---|---|
| 截止时间离线识别 / 核对 / 手动设置 | 未改动，`inbox_due_parse_test.dart`（25）+ `inbox_due_suggest_test.dart`（8）全部通过 |
| 左滑删除的确认与撤销 | 状态机重写后行为不变，`inbox_swipe_confirm_test.dart` 6 个左滑用例全部通过 |
| 内存演示数据 + 明确提示不保存 | 提示条文案「已创建演示任务，消息标记为已转化（退出应用后不保存）」；面板底部保留「不调用在线服务，也没有接入本地 AI」 |

### 2. 测试文件变化

| 文件 | 条数 | 说明 |
|---|---|---|
| `test/inbox_convert_state_test.dart`（新） | 9 | 计数同步、可见性、关联任务、撤销、未处理列表移出节拍、重复操作、取消/返回键 |
| `test/inbox_swipe_confirm_test.dart` | 6 → 7 | 右滑断言改为「停在 +88 触发位」；新增取消转化面板的回弹用例 |
| `test/inbox_convert_test.dart` | 7 → 7 | 断言从「消息被移出」改为「消息保留 + 已转化标签」，撤销改为「退回未处理」 |
| `test/inbox_due_suggest_test.dart` | 8 → 8 | 创建后的断言同步为「消息保留」 |
| `test/features_interaction_test.dart` | 不变 | 筛选标签加了条数，改为按 `AppFilterChip.label` 匹配 |

**总数 141 → 151；`flutter analyze` → No issues found；`flutter test` → 151 通过。**

### 3. 构建产物

| 项目 | 值 |
|---|---|
| 文件 | `dist/TaskFlow-v1.0.8-internal.apk` |
| 归档 | `历史版本/V1.0.8.apk`（`cmp` 逐字节一致） |
| 大小 | 52,781,146 字节 |
| 版本 | 1.0.8 (versionCode 9) |
| 包名 | `cn.edu.cumt.taskflow` |
| 签名 | `CN=Android Debug`，指纹 `81E05A66…` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |
| SHA-256 | `FD0205704A5D1FDE7403501114218DBC845D72B5A62B213DE3FB44A21AC77C91` |

### 4. 仍未验证

1. 真机：右滑停住后弹面板的节奏、筛选标签带计数后的横向滚动、大字体下的换行。
2. 创建失败的失败路径无法在演示数据上真实触发，只有代码级兜底，没有端到端用例。
3. 记忆化的「已转化」状态不落盘，重启后回到种子数据（所有演示数据的共同边界）。

---

## 十七、第十轮：消息详情「归档」（2026-11-15，v1.0.9）

### 1. 七条要求逐条对照

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 1. 点「归档」把消息从未处理改为已归档，不创建任务 | 详情面板 pop 出 `_DetailAction.archive`，页面 `_archive()` 只做 `copyWith(status: archived)`；不碰 `DemoTaskStore` | 用例 `归档成功：…不建任务` 断言提示出现、`DemoTaskStore.total == 9`；`归档不产生任务：任务页仍是 9 项` 断言任务页「共 9 项」且搜不到该消息 |
| 2. 归档成功后关闭详情弹窗，提示「消息已归档，未创建任务。」 | `Navigator.pop(_DetailAction.archive)` 关面板；`_showArchivedSnackBar` 主文案逐字一致 | 用例断言 `find.widgetWithText(PrimaryButton, '归档')` 为 `findsNothing`（面板已关）+ `find.text('消息已归档，未创建任务。')` 为 `findsOneWidget` |
| 3. 已归档消息从「未处理」移出，仍能在「全部」「已归档」看原文 | 未做删除，只改状态；`_matches` 按 `isPending / isConverted / isArchived` 三个口径筛 | 用例 `已归档消息：不在「未处理」，在「全部」「已归档」里，不在「已转化」`：切到「未处理」为 `findsNothing`，切到「已归档」能打开详情并看到完整原文（`find.text(targetDetail)`） |
| 4. 已归档与已转化分别统计，归档不进「已转化」 | `InboxFilter` 增加独立 `archived`；「已转化」口径从 `converted \|\| archived` 收紧为只认真建过任务的；标签计数按新口径算 | 用例 `归档后计数同步`：`全部 7 / 未处理 4 / 已转化 1 / 已归档 2`；并断言 `已转化` 的标签数量不增加 |
| 5. 原文不改写；再次打开详情清楚显示「已归档」，避免重复归档 | 归档只改 `status`，`summary / detail` 一字不动；详情多一行「已归档，未创建任务」；主按钮变「已归档」且 `onPressed == null` | 用例 `重复归档：…` 断言状态行存在、原文仍在、`PrimaryButton.onPressed` 为 `null`，且点它之后面板仍开着、没有新提示、计数不变 |
| 6. 归档失败时消息保持原状态并提示失败 | `_archive` 用 `try/catch` 包住写入（`archiveWriter` 注入点），失败给「归档失败，消息状态未改变」并直接 return，不 `setState` | 用例 `归档失败：消息保持未处理…`：注入抛异常的 writer，断言提示出现、`未处理 5 / 已归档 1 / 已转化 1` 全部不变、任务数仍 9 |
| 7. 内存演示数据；界面说明退出后不保存 | 所有状态在 `_messages` 内存列表里；页面提示「演示数据：消息来自本地模拟」，面板底部保留 `AppStrings.demoOnly`（「尚未接入本地数据库，内容不会保存」） | 用例 `界面明确说明是演示数据、退出后不保存` 断言两处文案 |

### 2. 新增 / 调整的测试

| 文件 | 条数 | 覆盖点 |
|---|---|---|
| `test/inbox_archive_test.dart`（新） | 10 | 归档成功（关面板 / 提示 / 不建任务）、计数同步、三列表可见性、重复归档按钮禁用、已转化不可归档、任务页无新增、撤销复原、归档失败、演示声明、360dp + 1.35 倍字体不溢出 |
| `test/inbox_convert_state_test.dart` | 9 → 9 | 种子计数改为「已转化 1 + 已归档 1」，`三个筛选标签` 用例扩成四个并断言「已归档 1」 |

**总数 151 → 161；`flutter analyze` → No issues found；`flutter test` → 161 通过。**

### 3. 顺带修掉的两个窄屏溢出（既有问题）

写小屏用例时先暴露了消息卡片上的两处 `RenderFlex overflowed`，与归档无关但都已修：

| 位置 | 现象 | 修法 |
|---|---|---|
| `_AiIndicator` 的 `Row` | 320dp + 1.35 倍下「已识别待处理（演示）」挤出 0.5px | 文字包 `Flexible` + `maxLines: 1` + 省略号 |
| 卡片头部「来源 + 时间」`Row` | 时间较长（`11月13日 周四`）时挤出 21px | `Expanded` 改 `spaceBetween` + 来源侧 `Flexible`，空间不足时先压来源标签，时间保住 |

修正后按项目声明的最小宽度 360dp 验证通过；**320dp 仍不在适配矩阵内**，未做承诺。

### 4. 构建产物

| 项目 | 值 |
|---|---|
| 文件 | `dist/TaskFlow-v1.0.9-internal.apk` |
| 归档 | `历史版本/V1.0.9.apk`（`cmp` 逐字节一致） |
| 大小 | 52,781,242 字节 |
| 版本 | 1.0.9 (versionCode 10) |
| 包名 | `cn.edu.cumt.taskflow` |
| 签名 | `CN=Android Debug`，指纹 `81E05A66…` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |
| SHA-256 | `4176729FF2A4DC36B447F9B65B9DF1992ED256A985A56CB58EDA7E834081F91F` |

### 5. 未做真机验证（明确声明）

**这一版没有在任何真机或模拟器上跑过**，只有 widget test + 静态分析。以下只能在
真机上确认：

1. 筛选项从 3 个变 4 个之后，标签行的横向滚动是否顺手（`全部 / 未处理 / 已转化 / 已归档`
   + 「清除全部筛选」在 360dp 上放不下，需要横滑）。
2. 详情面板在真机键盘弹起、系统手势条、深色模式下的表现。
3. 归档后提示条里的「撤销」在真机上的点击热区与 4 秒节奏。
4. 覆盖安装（`adb install -r`）从 1.0.8 升级到 1.0.9 是否正常。

### 6. 仍未覆盖

1. 归档失败的用户路径在演示数据上无法自然触发，只通过注入 writer 验证。
2. 归档不记录时间戳，也不落盘（重启回到种子数据）。

---

## 十八、第十一轮：日历分类收敛为「考试 / 任务」（2026-11-16，v1.0.10）

### 1. 要求逐条对照

#### 一、统一日历分类

| 要求 | 实现 | 可验证证据 |
|---|---|---|
| 图例只保留考试与任务，颜色易区分 | `_legend` 从四项减到两项：紫 `examInk` 考试、黄 `warningInk` 任务 | 用例 `图例只有考试与任务，没有课程和个人`：`find.text('课程')` / `find.text('个人')` 均为 `findsNothing` |
| 月视图圆点、周视图、日视图、事件卡片只用两种分类 | `EventType` 只剩 `exam` / `task`，三处 `switch` 色映射全部收窄；`MonthGrid` 每天的点从最多 3 个降到最多 2 个 | 用例 `月视图圆点只有考试紫与任务黄，没有旧的蓝点和绿点`：收集月网格里所有 5×5 圆点颜色，排除选中日的白点后，必须落在 `{examInk, warningInk}` 内，且不出现 `infoInk`（旧课程蓝）、`successInk`（旧个人绿） |
| 替换含课程/个人的演示数据，图例圆点卡片详情一致 | 8 条演示事件重写：2 条课程事件改为 1 场测验 + 1 项实验报告任务，2 条个人事件归为任务，答辩归考试 | 用例 `日历演示数据只用两类，且两种都出现`：全部事件类型 ∈ {exam, task}，且两类各至少 1 条 |
| 页面标题、副标题、空状态、示例文案不再把课程当分类 | 副标题改「只看两件事：考试与任务」；空状态沿用「这一天还没有安排」 | 用例 `副标题不再把课程当作日程分类`（`textContaining('课程')` 为 `findsNothing`）、`没有安排的日期：空状态文案不提课程` |

#### 二、全应用排查与同步

| 位置 | 处理 | 证据 |
|---|---|---|
| 首页时间安排 | `today_timeline` 的 `_inkColor` 收窄到紫/黄；`dashboard_mock_data` 的提醒逻辑不再按类型过滤（两类都值得提醒） | 用例 `首页概览统计今天日历上的安排条数`：今天 3 条事件 → `todayEventCount == 3` |
| 首页概览 | 第四张卡「今日课程 · N 节」→「今日日程 · N 项」；`todayCourses` / `courses` 字段删除 | 用例 `首页概览显示「今日日程」而不是「今日课程」` |
| 日历 | 见上表 | — |
| 任务页 / 任务表单 | `TaskCategory` 删 `course`，筛选与表单的 `for (values)` 自动少一项 | 用例 `任务分类里没有「课程任务」，个人计划保留`：4 个分类且不含「课程任务」 |
| 收集箱转任务 | `guessCategory` 删掉「课 / 教室 → 课程任务」分支，未命中具体关键词的落到个人计划 | 用例 `收集箱转任务不再猜出「课程任务」`：含「课程调整」的消息现在归 `TaskCategory.personal` |
| 设置 / 通用组件 / 演示数据 | 设置页无课程入口；`EventCard`、`StatusTag` 色映射随枚举收窄 | `flutter analyze` 无未处理分支（`switch` 穷尽性由编译器保证） |
| 课程名保留 | 任务标题与消息原文里的课程名不动（「C 语言课程设计答辩」「关于第 10 周课程调整的说明」） | 收集箱相关 40 余条用例仍全部通过 |

#### 三、个人分类的边界

| 要求 | 状态 |
|---|---|
| 移除「个人」作为日历分类的标签与展示 | 已移除：`EventType.personal` 删除，图例与月视图不再有绿点 |
| 不删除管理个人事务的能力 | 保留 `TaskCategory.personal('个人计划')`，个人事务记成普通任务 |
| 不扩展为正式课程管理 | 课程分类删除，无课表导入/周次/教室排布；`design_decisions.md` 4.1 节专门写明 |

### 2. 新增 / 调整的测试

| 文件 | 条数 | 覆盖点 |
|---|---|---|
| `test/calendar_category_test.dart`（新） | 12 | 枚举只剩两类、演示数据两类齐备、任务分类无课程但留个人、转任务不再猜课程、首页统计口径、图例、副标题、月视图圆点颜色、事件卡片标签、详情类型、空状态、首页概览文案 |
| `test/design_system_test.dart` | 不变 | `todayCourses == 2` → `todayEventCount == 3` |

**总数 161 → 173；`flutter analyze` → No issues found；`flutter test` → 173 通过。**

### 3. 顺带清掉的死代码

| 文件 | 原因 |
|---|---|
| `lib/shared/models/course_item.dart` | 首页课程区被时间轴取代后无调用方 |
| `lib/features/dashboard/presentation/widgets/course_list.dart` | 同上 |

### 4. 构建产物

| 项目 | 值 |
|---|---|
| 文件 | `dist/TaskFlow-v1.0.10-internal.apk` |
| 归档 | `历史版本/V1.0.10.apk`（`cmp` 逐字节一致） |
| 版本 | 1.0.10 (versionCode 11) |
| 包名 | `cn.edu.cumt.taskflow` |
| 签名 | `CN=Android Debug`，指纹 `81E05A66…` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |

### 5. 未做真机验证（明确声明）

**这一版同样没有在任何真机或模拟器上跑过**，只有 widget test + 静态分析。只能上手确认的：

1. 图例从 4 个标签变 2 个之后的留白是否显得空。
2. 月视图圆点上限从 3 降到 2 之后的间距（原先三个点时居中排布，两个点会更松）。
3. 深色模式下紫/黄两种事件色在月视图小圆点上的实际可辨识度。
4. 覆盖安装（`adb install -r`）从 1.0.9 升级到 1.0.10。

### 6. 仍未覆盖

1. 日历没有分类筛选器，也没有「只看考试」这类视图。
2. 事件没有跨月重复的系列事件演示（比如每周三的例会），当前全是单次事件。

---

## 十九、第十二轮：关于页文案与版本号一致性（2026-11-16，v1.0.11）

### 1. 改动对照

| 评审意见 | 处理 |
|---|---|
| 关于页「未实现：……真实任务与**课程**数据……」容易被理解为以后会有课程模块 | 改为「真实任务与**考试**数据」；同页其余文案复检，全页已不含「课程」二字 |

上一轮把日历分类收成「考试 / 任务」时，代码、图例、演示数据、首页统计都改了，
只剩这句文案没跟上。它属于「编译器不会提醒、但用户一定会看到」的位置。

### 2. 顺带修掉的版本号漂移

改文案时发现同一张卡片上的「版本」显示 `1.0.2+3`，而实际安装包是 `1.0.10+11`。
原因是 `AppConfig.version` / `buildNumber` 是硬编码常量，从 v1.0.2 之后每轮只改
`pubspec.yaml`，没人回头同步它。受影响的位置：

| 位置 | 修改前 | 修改后 |
|---|---|---|
| 关于页「版本」 | 1.0.2+3 | 1.0.11+12 |
| 我的页底部 | v1.0.2+3 · cn.edu.cumt.taskflow | v1.0.11+12 · cn.edu.cumt.taskflow |
| 首页底注 | TaskFlow Offline 1.0.2 · … | TaskFlow Offline 1.0.11 · … |
| `pubspec.yaml` | 1.0.10+11 | 1.0.11+12 |

内部测试包靠「关于」页那一行认版本，这行错了九轮，等于包没法自证身份。

### 3. 新增测试

`test/version_consistency_test.dart`（3 条）：

| 用例 | 断言 |
|---|---|
| 版本号一致性 | 读 `pubspec.yaml` 的 `version: x.y.z+n`，与 `AppConfig.version` / `buildNumber` 逐项比对 |
| 关于页文案 | 出现「真实任务与考试数据」；整页 `find.textContaining('课程')` 为 0 |
| 关于页版本显示 | 屏幕上那一串等于 `AppConfig.version+AppConfig.buildNumber` |

**总数 173 → 176；`flutter analyze` → No issues found；`flutter test` → 176 通过。**

### 4. 构建产物

| 项目 | 值 |
|---|---|
| 文件 | `dist/TaskFlow-v1.0.11-internal.apk` |
| 大小 | 52,781,074 字节（50.3 MB） |
| 归档 | `历史版本/V1.0.11.apk`（`cmp` 逐字节一致） |
| 版本 | 1.0.11（versionCode 12） |
| 包名 | `cn.edu.cumt.taskflow` |
| 签名 | `CN=Android Debug`，指纹 `81E05A66…` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |
| SHA-256 | `E84A0142DB7152486CDA3BFD07AC18503991E97CFA5733184475C10CBB122EAF` |

构建过程中 `flutter build apk --release` 直接跑会失败的两种情况（缺 `JAVA_HOME`、
Gradle 的 debug 签名硬拦截）都按 `tools/build_apk.sh` 的方式解决，未改构建配置。

### 5. 未做真机验证（明确声明）

**这一版同样没有在真机或模拟器上跑过**，只有静态分析 + widget test。只能上手确认的：

1. 关于页「项目一范围」整段在窄屏上的换行（「真实任务与考试数据」比原句短两个字，
   大概率会少折一行）。
2. 覆盖安装（`adb install -r`）从 1.0.10 升到 1.0.11 后，「关于」页版本是否
   真的显示 1.0.11+12。
3. 首页底注、我的页底部这两处版本串在小屏上的截断情况。

### 6. 仍未覆盖

1. 版本号仍是「两处手写 + 一条测试」的约定，没有做成 `--dart-define` 或
   构建期生成，改版本仍需改两个文件。
2. 归档（第十轮）依然是语义标记，没有独立归档箱、没有时间戳。

---

## 二十、第十三轮：勾选完成的三段式反馈（2026-11-16，v1.0.12）

### 1. 逐条对照评审要求

| 要求 | 实现 | 验证方式 |
|---|---|---|
| 点击圆圈立即有按压/勾选反馈，轻柔清晰 | 保留 `TaskCard` 内部 200ms `easeOutBack` 圆环弹跳 | 用例 1 断言卡片样式已变 |
| 卡片短暂保留原位、显示已完成样式 | 停留 600ms，原位渲染删除线 + 「已完成」标签 | 用例 1 断言标题 `TextDecoration.lineThrough`、位置 `Offset` 不变 |
| 随后平滑收起/淡出并更新「已完成」分组 | 600~840ms 高度 1→0 + 淡出，结束后归组并 200ms 展开淡入 | 用例 1 断言 800ms 后分组计数变化 |
| 不自动滚到列表底部 | 全程不持有/不驱动 `ScrollController` | 用例 1 用 `getTopLeft` 比对位置 |
| 简短反馈 + 短暂「撤销」 | SnackBar「任务已完成」4s + 「撤销」 | 用例 1、3 |
| 撤销 / 取消完成时状态、分组、首页统计同步恢复 | 撤销撤掉停留卡片并回滚数据；已归组则直接翻回并提示 | 用例 3 断言 `isCompleted` 与分组计数 |
| 「今日」「待完成」筛选下先反馈再移出 | 停留卡片不受当前筛选影响，仍渲染在原分组 | 用例 2：300ms 时卡片仍在，1.1s 后消失 |
| 防连续点击导致翻转/卡住/错乱 | 停留期内再点 = 取消；收起期间忽略点击 | 用例 4、5：卡片数量恒为 9，无重复 |
| 左滑删除与撤销保持正常 | 未改动 `SwipeConfirmCard` 路径 | `task_swipe_confirm_test.dart` 全绿 |
| 减少动画时缩短或跳过位移，但保留反馈 | `context.reduceMotion` 时整段跳过，不建 `SizeTransition`，数据与提示照旧 | 用例 6 |
| 继续使用共享演示数据源、退出不保存的说明保留 | 仍走 `DemoTaskStore`；页面顶部说明文案未改 | 现有用例 |

### 2. 新增 / 调整的测试

| 文件 | 条数 | 覆盖点 |
|---|---|---|
| `test/task_completion_animation_test.dart`（新） | 6 | 原位不动且样式已变、800ms 后归组、筛选下非同帧消失、撤销不留残影、停留期连点=取消、收起期点击被忽略、减少动画跳过位移 |
| `test/features_interaction_test.dart` | 不变 | 「勾选真的改变任务状态」按新时间线重写（原来断言 300ms 已换组） |

**总数 176 → 182；`flutter analyze` → No issues found；`flutter test` → 182 通过。**

### 3. 构建产物

| 项目 | 值 |
|---|---|
| 文件 | `dist/TaskFlow-v1.0.12-internal.apk` |
| 大小 | 52,879,378 字节（50.4 MB） |
| 归档 | `历史版本/V1.0.12.apk`（`cmp` 逐字节一致） |
| 版本 | 1.0.12（versionCode 13） |
| 包名 | `cn.edu.cumt.taskflow` |
| 签名 | `CN=Android Debug`，指纹 `81E05A66…` |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |
| SHA-256 | `58711DC5BD4442F632EFFB83A4007B71C27B8ECE993D5C8C085D4ACFF89EBD53` |

### 4. 未做真机验证（明确声明）

**这一版仍没有在真机或模拟器上跑过**，所有时间参数都是按「快一点但不至于看不清」
估的，只有上手才知道合不合适。需要现场确认的：

1. 600ms 停留是否偏长——连续勾 5 条任务时，会不会觉得「怎么半天才走」。
   若要调，只改 `_holdDuration` 一个常量。
2. 收起 240ms 时，下方卡片逐帧上移的手感是否顺（widget test 只能验证高度变了，
   验证不了观感）。
3. 卡片收起时 `SizeTransition` 会裁掉阴影——卡片有 `AppCard` 的柔和阴影，
   快收到底的那几帧可能看到边缘被切。真机上如果明显，要改成只压缩内边距。
4. SnackBar 出现在底部时是否挡住正在看的那张卡（列表很长、用户停在底部时）。
5. 减少动画下的「瞬间归组」是否符合预期（现在完全没有过渡，只有提示条）。

### 5. 仍未覆盖

1. 首页「今日待办」勾选后仍立即移除，未做停留（那里没有分组，见 design_decisions 15）。
2. 停留期内**长按 / 左滑**同一张卡的行为没有专门处理：左滑仍可滑出确认，
   确认删除后停留卡片会被数据源通知清掉，但没有动画收尾。
3. 没有持久化，退出应用后完成状态不保留——与之前一致，页面顶部有说明。

---

# V2.0（TF-01 UI/UX 重构）验证记录 · 2026-11-17

> 与前面十几轮一样：本节只记录**实际执行过的命令与真实输出**，
> 没有真机验证的地方明确标出来，不用「应该没问题」代替结论。

## 一、环境

| 项 | 值 |
|---|---|
| Flutter | 3.47.9（stable）/ Dart 3.13.7 |
| 平台 | Windows（Git Bash） |
| 设备 | **无真机、无模拟器**（这是本版最大的验证缺口） |
| 代理 | 本机 `HTTP_PROXY` 常驻，测试需摘掉（见下） |

## 二、静态分析

```bash
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 5.6s)
```

中途出现过 3 个 `unused_import` 告警（`date_utils.dart`、`ai_status_card.dart`、
`app_strings.dart` 等），都已删掉对应 import，最终为 0 问题。

## 三、测试

```bash
$ ./tools/test.sh
00:17 +221: All tests passed!
```

**221 条全部通过。** V1.0 结束时是 182 条，本轮新增 39 条（含改写）。

### 3.1 新增用例

| 文件 | 条数 | 覆盖 |
|---|---|---|
| `test/ai_assistant_test.dart` | 6 | 演示标注 / 流式不阻塞（思考期切页再切回）/ 学习计划卡 / 快捷指令 / 空输入禁用 / 批量操作确认卡 |
| `test/quick_add_test.dart` | 9 | FAB 开面板 / 识别落到具体时刻 / 改文提示重新识别 / 落库带截止时间 / 认不出留空 / 空标题不建任务 / 考试未开放 / 撤销 / 跨页可见 |
| `test/dashboard_overview_test.dart` | 8 | 六部分齐全 + 顺序 / 进度环与任务页同源 / 消息三口径 / 点卡带「未处理」筛选 / 新建任务 / 问 AI / 消息 / 重要事项空态 |
| `test/profile_data_manage_test.dart` | 8 | AI 面板诚实（无伪造加载态）/ 数据真实条数 / 清理确认生效 / 清理取消不变 / 设置三组 / 任务格跳转 / 消息格跳转 / 小屏 1.35 倍字体不溢出 |
| `test/design_tokens_v2_test.dart` | 6 | 主色 `#2563EB` / 背景 `#F8FAFC`·`#FFFFFF` / info 不与主色撞色 / 圆角 16·12·6 / 4dp 网格 / 深色无投影 |

### 3.2 改写与修复

导航从 5 栏变 4 栏，13 个既有测试文件里的
`tap(find.byIcon(Icons.inbox_outlined))` / `assignment_outlined` 全部失效。
统一改成走 `test/support/workbench_nav.dart`（先切工作台 → 再点胶囊 Tab，
并用 `find.descendant(of: AppSegmentedControl)` 限定）。

另外两处必须跟着改的断言：

| 用例 | 原断言 | 改为 | 原因 |
|---|---|---|---|
| `calendar_category_test`「月视图圆点」 | 只有考试紫 + 任务黄 | 只有考试紫 + **任务蓝**，且补反向断言 | 任务圆点从琥珀改蓝（V2.0 配色） |
| `tab_transition_test` | 点 `event_note_outlined` 回日历 | 保持，但「我的」页的数据格图标改用 `calendar_month_outlined` | 同屏两个同字形图标会撞 |

### 3.3 一路上真实踩到的错误

| 错误 | 现象 | 根因 | 处理 |
|---|---|---|---|
| `WebSocketException: Invalid WebSocket upgrade request` | **全部**用例在 loading 阶段失败 | `HTTP_PROXY` 接管了 flutter_tester 的本地 WebSocket | 加 `tools/test.sh` 摘代理 + 设 `NO_PROXY` |
| `A RenderFlex overflowed by 9.0 pixels` | 概览页渲染即抛异常，导致十几个无关用例连带失败 | `HighlightRail` 卡片高度写死 108，实测需 116 | 基数改 126，并写注释说明算法 |
| `pumpAndSettle timed out` | 导航相关用例卡死 | 消息页「AI 提取中」的闪烁圆点是 `repeat(reverse: true)` 无限动画 | 改用固定 `pump(Duration)` 推进 |
| `ambiguously found multiple matching widgets` | 点图标报「找到 2 个」 | 「我的」页数据格与底部导航用了同一个图标 | 换图标，并在代码里写清「不许和导航图标撞」 |

## 四、构建

```bash
$ ./tools/build_apk.sh --internal
Running Gradle task 'assembleRelease'...   69.8s
√ Built build\app\outputs\flutter-apk\app-release.apk (50.7MB)

文件：  dist/TaskFlow-v2.0.0-internal.apk
大小：  53126334 字节（50.7 MB）
版本：  2.0.0 (14)
包名：  cn.edu.cumt.taskflow
签名：  C=US, O=Android, CN=Android Debug
SHA-256：
C7160C9EA88901B091C715259E9BD05B0B84618A607B8F4620675AB2CC81A3FD
```

## 五、权限核对（离线承诺的证据）

```bash
$ aapt2 dump permissions dist/TaskFlow-v2.0.0-internal.apk
package: cn.edu.cumt.taskflow
permission: cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'

$ aapt2 dump badging dist/TaskFlow-v2.0.0-internal.apk | grep -E "package:|targetSdk"
package: name='cn.edu.cumt.taskflow' versionCode='14' versionName='2.0.0' ...
targetSdkVersion:'36'
```

**没有 `INTERNET` 权限**。这是「完全离线」在系统层面的硬证据，不是靠自觉。

## 六、本版**没有**验证的部分

1. **真机安装与点按**：没有设备，一次都没装过。
2. **刘海屏 / 状态栏 / 手势条遮挡**：只在小屏 widget test 里看过布局不溢出，
   真实系统栏高度与安全区没有实测。
3. **覆盖升级**（1.0.12+13 → 2.0.0+14）：同一张 debug 证书 + versionCode 递增，
   理论可行，但**没有实测**。
4. **性能**：没有做帧率测量。流式输出用的是 200ms 定时器，理论上不阻塞主线程
   （测试里验证了思考期可以切页），但真机上的掉帧情况不知道。
5. **无障碍读屏**：只加了 `Semantics` 标注，没有用 TalkBack 实际走一遍。
6. **深色主题实机观感**：色值对比度是算出来的（`contrast_test` 17 组全部 ≥ 4.5:1），
   但深色下有没有「发灰、脏色」只能靠看，没有真机就没看过。

---

# V2.1（对照第三方验收整改）验证记录 · 2026-11-17

> 与前面各轮一样：本节只写**实际跑过的命令和真实输出**。
> 这一轮最大的变化是——**终于有设备了**：装上了 Android 14 模拟器。

## 一、环境

| 项 | 值 |
|---|---|
| Flutter | 3.47.9（stable）/ Dart 3.13.7 |
| JDK | Temurin 17.0.21+9（`C:/Users/Mensa/dev/toolchain/jdk17`） |
| Android SDK | `C:/Users/Mensa/dev/toolchain/android-sdk`（compile 36 / min 24 / target 36） |
| 模拟器 | AVD `tf_test` · Android 14（API 34, google_apis, x86_64）· 1080×2400 / 420dpi · WHPX 加速 |
| 真机 | **无**（借不到，不拿模拟器冒充） |
| 代理 | 本机 `HTTP_PROXY` 常驻，测试走 `tools/test.sh` 摘掉 |

## 二、静态分析

```bash
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 5.4s)
```

## 三、自动化测试

```bash
$ ./tools/test.sh --concurrency=1
01:10 +228: All tests passed!
```

**228 条 / 23 个文件**。本轮新增/重写的用例：

| 文件 | 变化 |
|---|---|
| `dashboard_overview_test.dart` | 概览消息统计改四态断言；快捷操作四项（添加任务 / 添加考试 / 个人安排 / 导入消息）逐项测；新增「面板带类型预选」两条 |
| `calendar_category_test.dart` | 17 条：四类事件配色、月→当日面板、周视图（网格/块/拖动/重叠）、日视图、**任务页改动同步到日历** 五条 |
| `quick_add_test.dart` | 三类创建、落库位置、撤销、无截止时间不判逾期 |
| `inbox_convert_state_test.dart` | 六态 × 七筛选自洽，统计与筛选同口径 |
| `profile_data_manage_test.dart` | 八格，`暂不可用` 恰好 3 处（回收站是真实「0 条」，不能标不可用） |

> **关于 `--concurrency=1`**：模拟器开着的时候 CPU 被软件渲染吃满，
> 默认并发下会有一批用例报 `did not complete`——那是 `flutter_tester` 起不来的超时，
> 不是断言失败（同样的文件单独跑、或关掉模拟器跑，全绿）。
> 空闲机器上默认并发也是全绿；这里记串行结果，是为了给一份可复现的确定输出。

## 四、构建

```bash
$ ./tools/build_apk.sh --internal
√ Built build\app\outputs\flutter-apk\app-release.apk (51.0MB)

文件：  dist/TaskFlow-v2.1.0-internal.apk
大小：  53488162 字节（51.0 MB）
版本：  2.1.0 (15)
包名：  cn.edu.cumt.taskflow
签名：  C=US, O=Android, CN=Android Debug
SHA-256：
890509657EC3BC7BD03E1642B82E79020077B22B46A6DE74379276CE9A1AB8B0
```

## 五、设备验证（模拟器实装）

```bash
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.1.0-internal.apk
Performing Streamed Install
Success

$ adb -s emulator-5554 shell am start -n cn.edu.cumt.taskflow/.MainActivity
Starting: Intent { cmp=cn.edu.cumt.taskflow/.MainActivity }
```

覆盖升级（同一张 debug 证书，不需要卸载）：

```bash
$ adb -s emulator-5554 install dist/TaskFlow-v2.0.0-internal.apk     # 先装 14
Success
$ adb -s emulator-5554 shell dumpsys package cn.edu.cumt.taskflow | grep versionName
    versionName=2.0.0
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.1.0-internal.apk  # 再覆盖 15
Success
$ adb -s emulator-5554 shell dumpsys package cn.edu.cumt.taskflow | grep versionName
    versionName=2.1.0
```

> 反过来（先装 15 再装 14）会被系统拒绝：
> `INSTALL_FAILED_VERSION_DOWNGRADE: Update version code 14 is older than current 15`。
> 这是 Android 的正常行为，不是缺陷。

走通的流程与截图清单见 `docs/acceptance_checklist_v2.1.md` 第一节，
图片在 `docs/screenshots/`（01–10）。实机发现并修掉的问题：

| 问题 | 现象 | 处理 |
|---|---|---|
| 周视图 `06:00` 刻度被切掉一半 | 刻度标签画在 `时刻 - 7dp`，被 `Stack` 的默认裁剪切了 | `TimeGutter` 的 `Stack` 改 `clipBehavior: Clip.none`，外层加 8dp 顶部留白 |
| 周视图块内没有起止时间 | 47dp 列宽放不下 | 按列宽分档（决策 30）：够宽写起止、次宽写开始、太窄只写标题 |
| 周视图加时间后标题被压成一个字 | 时刻行挤掉了标题的第二行 | 标题固定两行，块高 < 44dp 才降为一行 |
| 日视图「全天」区出现别的日子的事项 | `_allDayEvents` 没按当前看板范围过滤 | 按 `days` 过滤；周视图的全天条加「17日」前缀 |
| 日历页没有添加入口（文档却写着「与工作台共用 FAB」） | 只有工作台有 FAB | 日历补上同一个 `QuickAddFab` |

## 六、本版**仍然没有**验证的部分

1. **真机**：没有设备。模拟器能证明「装得上、点得动、不崩」，证明不了手感、
   厂商 ROM 差异、真实挖孔屏遮挡。
2. **TalkBack 读屏**：只加了 `Semantics` 标注，没有实际用读屏走一遍。
3. **帧率 / 内存**：没有 Profile 数据。时间轴是 `Stack` 绝对定位，理论上不重绘整屏，
   但没有测量。
4. **深色主题的观感**：`10-dark.png` 证明没有白底卡片和低对比文字，
   但「好不好看」不是截图能回答的。
5. **正式签名**：仍是 debug 证书，只能内部测试（见 `docs/release_signing.md`）。

---

# V2.2（消息来源显示优化）验证记录 · 2026-11-17

> 只写实际跑过的命令与真实输出。

## 一、环境

与 V2.1 相同：Flutter 3.47.9 / Dart 3.13.7、JDK 17、Android SDK compile 36、
模拟器 AVD `tf_test`（Android 14 / API 34 / 1080×2400 / 420dpi / WHPX）。
**真机仍然没有**。

## 二、静态分析

```bash
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 6.1s)
```

## 三、自动化测试

```bash
$ ./tools/test.sh --concurrency=1
01:19 +247: All tests passed!
```

**247 条 / 24 个文件**（V2.1 是 228 条，本版新增 19 条）。
新增文件 `test/message_origin_test.dart`：

| # | 用例 | 覆盖的要求 |
|---|---|---|
| 1–9 | 来源文案口径（群聊 / 缺发送人 / 缺群名 / 私聊 / 私聊缺发送人 / 短信 / 只有应用 / 完全未知 / 空白字符串） | 需求一、二 |
| 10 | 完成任务后来源不丢（`copyWith`） | 需求三.5 |
| 11 | 手动任务 `origin` 为空 | 需求三.3 |
| 12 | 群聊卡片显示三段式 | 需求二.1 |
| 13 | 私聊卡片不出现群名占位 | 需求二.1 |
| 14 | 缺发送人 / 缺群名 / 完全没来源 三种提示 | 需求二.4、三.4 |
| 15 | 详情四行 + 长群名完整换行 | 需求二.2 |
| 16 | 来源未知的消息详情不摆四行「未知」 | 需求二.4 |
| 17 | 转任务后卡片与详情来源一致 | 需求三.1–3.2 |
| 18 | 手动任务卡片与详情都不出现来源 | 需求三.3 |
| 19 | 360dp + 1.35 字体 + 深色不溢出 | 需求二.3、验收 6 |

另外调整了两处既有断言（都是数据变了，不是放宽标准）：

| 文件 | 改动 | 原因 |
|---|---|---|
| `inbox_convert_state_test.dart` | `seedTotal 7 → 10`、`seedPending 5 → 8`、待识别 2 → 3、待确认 2 → 4 | 补了三条来源形态各异的模拟消息 |
| `inbox_archive_test.dart` | `seedTotal 7 → 10`、`seedPending 5 → 8` | 同上 |
| `quick_add_test.dart` | 点主按钮前先 `ensureVisible` | 面板加了「任务分类」一行后比 800×600 画布高，按钮在滚动区外（真机竖屏放得下，小屏要滚） |
| `features_interaction_test.dart` | 该用例钉死时钟到 15:30 再重置数据源 | 断言「今天 · 2」依赖「今天 21:30 那条还在未来」；用真实时钟时 21:30 之后它会变成逾期，用例在晚上九点半后必红——这是用例依赖墙上时钟，不是功能坏了 |

## 四、构建

```bash
$ ./tools/build_apk.sh --internal
文件：  dist/TaskFlow-v2.2.0-internal.apk
大小：  53504654 字节（51.0 MB）
版本：  2.2.0 (16)
包名：  cn.edu.cumt.taskflow
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
签名：  C=US, O=Android, CN=Android Debug
SHA-256：
4BB42DDE588CBC3B9A98DC27AEDCD82B4250C7DA3C62998A837D9A003CFED0AD
```

## 五、设备验证（模拟器实装 + 看屏）

```bash
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.2.0-internal.apk
Performing Streamed Install
Success
```

截图（`docs/screenshots/`）：`11-inbox-source.png`、`12-inbox-missing-source.png`、
`13-message-detail-source.png`、`14-task-source.png`、`15-task-detail-source.png`、
`16-inbox-source-dark.png`。

看屏时确认的几件事（widget test 断言不了「观感」）：

| 确认项 | 结果 |
|---|---|
| 卡片来源行一段还是两段挤在一起 | 一段，应用名加粗，`·` 分隔，读得顺 |
| 13 字群名在卡片上怎么处理 | `微信 · 2024级高数A班学习交流群 · …`，省略号收尾，不压时间 |
| 详情里长群名 | 完整一行，不截断 |
| 「发送人未知」能不能看出是「没读到」 | 斜体，和真实值有区别 |
| 深色模式来源行对比度 | 与正文同档可读，无白底卡片 |
| 任务卡片多一行后会不会挤 | 不会；有来源的任务末行多一行，手动任务不变 |
| 消息总数 / 待处理的数字 | 10 / 8，与筛选胶囊上的数字一致 |

## 六、本版**仍然没有**验证的部分

1. **真机**：仍然没有设备。
2. **来源从真实通知读取**：项目一边界，不监听通知、不读聊天记录。
3. **任务编辑后的来源保持**：编辑页仍是占位，只有 `copyWith` 层面的保证。
4. **TalkBack 读来源**：来源是 `Text.rich`，语义上是完整一句，但没有用读屏实走。

---

# V2.3（任务页完整添加流程）验证记录 · 2026-11-17

> 只写实际跑过的命令与真实输出。

## 一、环境

与 V2.2 相同：Flutter 3.47.9 / Dart 3.13.7、JDK 17.0.21、Android SDK compile 36、
模拟器 AVD `tf_test`（API 34，1080×2400 / 420dpi）、零第三方依赖。

```bash
$ export PATH="/c/Users/Mensa/dev/toolchain/flutter/bin:$PATH"
$ flutter --version
Flutter 3.47.9 • channel stable • Dart 3.13.7
```

## 二、静态分析

```bash
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 26.9s)
```

第一次跑是红的：`unnecessary_non_null_assertion`——`_pickDate` 里写了
`previous!.hour`，而 `previous` 在上一行已经被判过非空。改成先算局部变量：

```dart
final int hour = hadTime ? _dueAt!.hour : 0;
final int minute = hadTime ? _dueAt!.minute : 0;
```

## 三、自动化测试

```bash
$ ./tools/test.sh --concurrency=1
...
01:28 +255: All tests passed!
```

耗时 1 分 47 秒。**247 → 255，新增 8 条**，全部在新文件
`test/task_add_flow_test.dart`：

| # | 用例 | 对应的验收项 |
|---|---|---|
| 1 | 任务页有明确的「添加任务」入口，已输入的名称自动带入 | 需求 1、4 |
| 2 | 只填名称直接添加：截止时间为空，显示「未设置截止时间」且不算逾期 | 验收 1 |
| 3 | 只选日期：存 16 日 00:00 但 `dueHasTime == false`，16 日 23:59 未逾期、17 日 00:00 逾期，面板上不渲染「明天 HH:mm」 | 验收 3 |
| 4 | 日期 + 时间 + 优先级 + 分类 + 耗时 + 备注：保存值与选择一致，列表文案 / 详情 / 日历 `20:00`–`21:30` / 概览快照四处一致 | 验收 2、6 |
| 5 | 清空截止时间：回到 `null`，不残留旧值 | 验收 4 |
| 6 | 取消详细设置：不创建任务，输入栏里的名称原样保留 | 验收 4、5 |
| 7 | 空名称提交：不创建、面板不关、给出「先填任务名称再保存」 | 验收 4 |
| 8 | 长名称 + 深色 + 1.35 倍字体 + 360×640：面板与任务卡片都不溢出 | 验收 7 |

改了一条既有断言：`quick_add_test.dart` 里空标题的提示文案从「请先输入」改成
`find.textContaining('先填任务名称')`——文案是本版重写的，测试跟着走。

跑测试过程中踩到三个坑，都记在这里，免得下次重新踩：

1. **`ensureVisible` 让输入框跑到视口上方**：取消面板后去找输入栏里的名称，
   `find.byType(TextField)` 报 `Bad state: No element`。调试打印发现
   `fieldsAny=3` 而 `fields=0`——元素在树里但被判为 offstage。
   改用 `find.byWidgetPredicate(..., skipOffstage: false)` 定位。
2. **时间选择器在 12 小时制下只认 1–12**：测试机 locale 是 `en_US`，
   `TimeOfDayFormat.h_colon_mm_space_a`，直接输入 `21` 会被丢弃，
   面板还停在「今天（全天）」。用例改成按当前格式换算成 12 小时制，
   需要时先点 PM，再逐格 `receiveAction(TextInputAction.next / done)`——
   **只 `enterText` 不触发 `onSubmitted` 不会写入选中值**。
3. **`find.text` 撞名**：种子任务里本来就有一条「考试复习」分类的卡片，
   点面板里的同名胶囊会报 `Too many elements`。加了个 `sheetText()` 把查找
   限定在 `find.descendant(of: find.byType(QuickAddSheet))` 内。

## 四、构建

```bash
$ ./tools/build_apk.sh --internal
构建完成：dist/TaskFlow-v2.3.0-internal.apk
文件：  dist/TaskFlow-v2.3.0-internal.apk
大小：  53504706 字节（51.0 MB）
版本：  2.3.0 (17)
包名：  cn.edu.cumt.taskflow
证书：  81e05a66cc5bab4ec896cbee175197605e9f018810785fdf27028ba52c35d25c
签名：  C=US, O=Android, CN=Android Debug
SHA-256：
32306C15A06B10E6D538E103798C14626A8DA392A0D0BB8862D98AD565F49C62
```

归档副本 `历史版本/V2.3.0.apk` 的哈希与上面一致（已校验）。

## 五、设备验证（模拟器实装 + 看屏）

```bash
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.3.0-internal.apk
Performing Streamed Install
Success
```

本轮走完整条链路：任务页 → 点「添加任务 · 设置截止时间等」→ 填名称 / 选分类 /
选截止（17→18 日，20:00）/ 选高优先级 / 选 1 小时 30 分 / 写备注 →
提交 → 列表新卡片 → 详情页 → 日历当日详情。

截图（`docs/screenshots/`）：

| 文件 | 内容 |
|---|---|
| `17-task-add-entry.png` | 任务页：输入栏 + 通栏「添加任务 · 设置截止时间等」+ 两句说明 |
| `18-task-add-sheet.png` | 面板刚打开：字段分组、截止说明、主按钮在首屏 |
| `19-task-add-sheet-filled.png` | 字段填满：`明天 20:00`、高优先级、1 小时 30 分、备注 |
| `20-task-list-created.png` | 列表新卡片：`Circuit report` / 考试复习 / `明天 20:00 · 高优先级 · 预计 1 小时 30 分` |
| `21-task-detail-created.png` | 详情：三枚标签 + 截止 + 预计耗时 + 备注 |
| `22-calendar-day-created.png` | 日历 11 月 18 日：任务块 `18:30 - 20:00`（= 20:00 减 1 小时 30 分） |

看屏时发现并修掉的三个问题（widget test 断言不了「观感」）：

| 问题 | 现象 | 处理 |
|---|---|---|
| 面板标题钻进状态栏 | 面板内容从 5 行涨到 8 行后，标题「添加任务」被顶到状态栏后面，与时钟重叠 | `AppBottomSheet` 给 `showModalBottomSheet` 加 `constraints: maxHeight = 屏高 − 状态栏 − 12`；状态栏高度取 `View.of().padding.top / devicePixelRatio`（`MediaQuery.padding` 在 `SafeArea` 内恒为 0，第一次就是这里修的没用） |
| 输入栏提示被截断 | `输入任务名称，直接添加（不设截止时间）` 在小屏上显示成「…（不设…」 | 缩短为「输入任务名称，按回车直接添加」，括号里的补充说明挪到下方的两句里 |
| 主按钮被挤到折叠线以下 | 面板多了备注框后，「加入任务列表」要滚一下才点得到 | 从任务页进入时传 `showKindSelector: false`（这条路只会建任务），省掉「类型」一行，主按钮回到首屏 |

## 六、本版**仍然没有**验证的部分

1. **真机**：仍然没有设备，只有模拟器。
2. **TalkBack 走面板**：胶囊有 `Semantics(selected / enabled)`，但没有用读屏
   完整走一遍「填名称 → 选截止 → 提交」。
3. **任意时长的耗时输入**：只验了四个档位。
4. **任务编辑**：详情页「编辑任务」仍是占位，所以「建完再改」没有链路可验。

---

# V2.4（任务编辑 + 首页直达）验证记录 · 2026-11-18

> 只写实际跑过的命令与真实输出。

## 一、静态分析

```bash
$ flutter analyze lib test
No issues found!
```

## 二、自动化测试

```bash
$ ./tools/test.sh --concurrency=1
01:30 +264: All tests passed!
```

耗时 1 分 43 秒。**255 → 264，新增 9 条**，分布在两个新文件：

### `test/task_edit_test.dart`（6 条）

| # | 用例 | 守住什么 |
|---|---|---|
| 1 | 打开编辑：原值全部带出，且不显示「识别」与「类型」 | 编辑不是重填；识别会用一句话覆盖刚改好的日期与分类 |
| 2 | 保存修改：详情 / 列表 / 日历一起更新，完成状态与来源保留 | 三个视图同源；编辑不能弄丢来源 |
| 3 | 取消编辑：什么都不改，也不弹「已保存」 | 只有主按钮才落库 |
| 4 | 清空截止时间：不再算逾期，也不再出现在日历上 | 清空语义（`copyWith` 表达不了，见决策 38） |
| 5 | 编辑模式下可取消预计耗时 | 原任务没有耗时时不该被塞 60 分钟 |
| 6 | 已完成的任务编辑后仍然是已完成 | 表单里没有完成状态这一项 |

### `test/home_to_detail_test.dart`（3 条）

1. 点重要事项里的任务卡片 → 直接进该任务详情（不是切 Tab）；
2. 点重要事项里的考试卡片 → 打开事件详情面板；
3. 点今日待办卡片 → 直接进该任务详情。

写用例时的一个坑：编辑面板的标题「编辑任务」在 `AppBottomSheet` 的 header 里
（不在 `QuickAddSheet` 子树内），而详情页背后正好有一个同名按钮，`find.text`
报 `Too many elements`——断言要按 `find.descendant(of: find.byType(AppBottomSheet))`
限定。

## 三、构建（含一次真实的构建环境问题）

第一次构建时 AOT 编译器所在 JVM 崩溃（Windows 0xC0000409），
`android/hs_err_pid105664.log` 显示崩溃发生在 Gradle 守护进程，与内存相关——
当时模拟器 + 全量测试 + release 构建在同时跑，16 GB 内存顶满。

处理（`android/gradle.properties`）：

```properties
# 原：org.gradle.jvmargs=-Xmx4G -XX:MaxMetaspaceSize=2G ...
org.gradle.jvmargs=-Xmx2G -XX:MaxMetaspaceSize=1G ...
```

并先 `./gradlew --stop`、关掉模拟器再串行构建。这台机器以后构建和测试不并行。

```bash
$ ./tools/build_apk.sh --internal
版本码：18    版本名：2.4.0
签名：  C=US, O=Android, CN=Android Debug
SHA-256：FBDC63F43D2190F8D815CD120C73744341E7D65FED213FA3D7AEC2049C66E7D4
大小：  53504706 字节（51.0 MB）
```

归档副本 `历史版本/V2.4.0.apk` 哈希一致（已校验）。

## 四、设备验证（模拟器实装 + 看屏）

```bash
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.4.0-internal.apk
Success
```

走两条链路：**详情页编辑**（改截止时间 → 保存 → 列表 / 日历同步）与
**首页直达**（重要事项 / 今日待办点进详情）。

截图（`docs/screenshots/`）：

| 文件 | 内容 |
|---|---|
| `23-task-edit-sheet.png` | 编辑面板：标题「编辑任务」，原值全部带出，无「识别」无「类型」，主按钮「保存修改」 |
| `24-task-edit-saved.png` | 保存后：详情页字段已更新，列表卡片 / 日历同源变化 |
| `25-home-highlight-detail.png` | 首页重要事项点进任务详情 |
| `26-home-today-detail.png` | 首页今日待办点进任务详情 |
| `27-calendar-after-edit.png` | 日历 11 月 18 日出现 `22:29 - 23:59` 的时间块（= 23:59 减 1 小时 30 分），证明编辑结果同步到日历 |

## 五、本版仍然没有验证的部分

1. 真机；2. TalkBack 走编辑流程；3. 任意时长输入（仍四档 + 可取消）。

---

# V2.5（真机反馈七改）验证记录 · 2026-11-18

本版没有新功能，全部是**真机走查后对已有界面的修正**：消息详情只显示原文、
工作台左右滑动切页、日历月视图滑切月、概览三块合一、分类与优先级从界面退场、
预计耗时改自定义。需求原文见 `docs/v2.5_change_plan.md`。

## 一、环境

| 项 | 值 |
| --- | --- |
| Flutter / Dart | 3.47.9（stable，revision c197ca5199）/ Dart 3.13.7 |
| 项目路径 | `C:/Users/Mensa/Desktop/taskflow` |
| 测试机 | Android 模拟器 `tf_test`，Android 14，1080×2400 / 420dpi |
| 依赖 | 零第三方依赖（`pubspec.yaml` 未新增） |

## 二、静态分析

```bash
$ export PATH="/c/Users/Mensa/dev/toolchain/flutter/bin:$PATH"
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 39.2s)
```

## 三、自动化测试

```bash
$ ./tools/test.sh
00:23 +301: All tests passed!
```

**264 → 301 条，新增 37 条，全绿。** 新增文件与覆盖点：

| 测试文件 | 条数 | 覆盖什么 |
| --- | --- | --- |
| `test/dashboard_focus_test.dart` | 9 | 三块合一后的口径：同一任务只出现一次；分组各归各位；一条只进一组；日期时间与状态都显示；同名但无关联关系的学习安排与任务**不合并**；**已完成的任务不进板块**；页面只剩一个「重点与今日安排」标题；行内圆环勾选后「写回 store + 行消失 + 出现可撤销提示」；空态不出现分组小标题 |
| `test/calendar_swipe_month_test.dart` | 7 | 左滑下月 / 右滑上月；位移不够但甩得快也切（速度阈值）；跨年（12 月 → 1 月）；保留选中日号、目标月无该日取月末（1/31 → 2/28）；点日期不触发切月；切月后仍能选日期 |
| `test/duration_custom_test.dart` | 8 | 小时 + 分钟可自定义；两格留空 = 未设置且不写默认值；只填分钟；只填小时；负数 / 非数字 / 超范围给提示且不丢其他内容；取消不改原值；**折叠行一键「清空」**（未设置时不出现该按钮） |
| `test/workbench_swipe_test.dart` | 6 | 三页左右滑动切换；顶部胶囊与滑动同步；首尾不循环；切走再切回保留搜索词与结果；消息卡片左右滑不误切页面；减少动画时直接到位、过渡 220ms 契约 |
| `test/task_no_category_priority_test.dart` | 4 | 任务页无分类筛选、无排序胶囊；添加/编辑面板无「任务分类」与优先级；任务卡与详情不再出现分类标签与优先级色条；状态筛选（全部/今日/待完成/已完成/已逾期）仍在 |
| `test/message_detail_raw_test.dart` | 3 | 详情只显示原文、没有「摘要/总结」区域；原文为空显示「暂无原文」且不拿摘要冒充；长原文可滚动、长群名不溢出 |

**既有测试的连带修正**（不是放松断言，是界面结构变了）：

- `pageScrollableOf(Type)`（`test/support/workbench_nav.dart`）：三页保活后
  `find.byType(Scrollable).first` 拿到的是 `PageView` 本身，改为按页面类型取内部列表；
  9 个文件的相关用例统一替换。
- `dashboard_overview_test`：`HighlightRail` → `FocusSection`，空态文案改为「眼下没有要赶的事」，
  结构用例改为「各区块齐全」。
- `task_edit_test`：取消耗时后断言详情写「预计耗时 / 未设置预计耗时」，并断言不再出现「1 小时」。
- `quick_add_test`：类型点击限定在 `QuickAddSheet` 内（背景概览页也有同名状态标签）。
- `home_to_detail_test`：个人安排用例标题由「社团例会」改为「班级团建」（原名与种子数据撞名）。

## 四、构建

```bash
$ ./tools/build_apk.sh
版本码：19    版本名：2.5.0
证书：  C=US, O=Android, CN=Android Debug（内部测试包）
SHA-256：7D1088E2E35344EFD21D96DB6F6988AD48DCC4CC9CD0669E3F7523EA1B9D6D51
大小：  53586290 字节（51.1 MB）
```

产物 `dist/TaskFlow-v2.5.0-internal.apk`，归档副本 `历史版本/V2.5.0.apk`（同一文件）。

## 五、设备验证（模拟器实装 + 看屏）

```bash
$ adb -s emulator-5554 install -r dist/TaskFlow-v2.5.0-internal.apk
Success
```

| 截图 | 内容 | 对应需求 |
| --- | --- | --- |
| `28-home-focus-section.png` | 概览「重点与今日安排」：`已逾期（1）` / `今日（6）` 分组、行内时间与状态、右侧箭头；「高等数学第 3 章随堂测验」折成两行不被截成「…随…」 | 4 |
| `29-tasks-no-category.png` | 任务页：只有状态筛选（全部/今日/待完成/已完成/已逾期），无分类筛选、无排序胶囊 | 5 / 7 |
| `30-quick-add-duration.png` | 快速添加面板：无「任务分类」、无优先级；耗时显示「未设置预计耗时」+「设置」 | 5 / 6 / 7 |
| `31-duration-input.png` | 耗时展开态：小时 / 分钟两个输入框 + 确定 / 取消 | 6 |
| `32-calendar-month.png` | 日历月视图（2026 年 11 月，18 日选中） | 3 |
| `33-calendar-swipe-next-month.png` | 左滑后到 12 月，选中日号仍是 18 | 3 |
| `34-calendar-swipe-prev-month.png` | 右滑回 11 月，18 日仍选中 | 3 |
| `35-message-detail-raw.png` | 消息详情：只有「原文」一段，无摘要/总结；来源应用、来源类型、发送人、处理状态「待处理（未转化、未归档）」 | 1 |
| `36-message-detail-group.png` | 微信群消息详情：群名称「社团部长群」、发送人「王宇」、处理状态同上 | 1 |
| `37-message-swipe-no-page-change.png` | 在消息卡片上右滑：弹出「转为任务」核对面板，顶部仍停在「消息」，证明卡片手势优先、没有误切页面 | 2 |
| `38-focus-row-done.png` | 在概览行内勾选「提交社团活动报名表」：该条完成、「已逾期」分组整段消失、底部提示「已标记完成 · 演示数据不保存」 | 4 |
| `39-task-detail-duration.png` | 任务详情：截止时间 / 预计耗时「未设置预计耗时」/ 备注；无分类、无优先级 | 6 / 7 |
| `41-duration-set-30min.png` | 编辑面板填「30」分钟后回到「30 分钟」+「修改」 | 6 |
| `42-task-detail-saved-30min.png` | 保存后详情「预计耗时 30 分钟」，提示条带「撤销」 | 6 |
| `43-calendar-duration-block.png` | 日历 23:29 时间块「高等数学第 3 章习题 · 11月18日 周三 · 23:29 - 23:59」（= 23:59 − 30 分钟），证明自定义耗时写回真实字段并被日历读到 | 6 |
| `44-focus-row-removed.png` | 勾掉逾期那条任务后，「已逾期」组整段消失、「今日（4）」不受影响，底部出现「已标记完成 · 演示数据不保存」+ 撤销 | 4 |
| `45-duration-clear-button.png` | 耗时折叠行：`30 分钟` + 「清空」+「修改」，三个元素不挤不截断 | 6 |
| `46-duration-cleared.png` | 点「清空」后回到「未设置预计耗时」+「设置」，「清空」按钮随之消失 | 6 |

## 六、本版**仍然没有**验证的部分

1. **真机**（用户自用手机）。本次仍是模拟器，触感、滑动阻尼、单手够不够用都没实测。
2. **TalkBack / 动态字号**走新版概览与手势：滑动切页在无障碍模式下没有专门用例。
3. **概览空态**在设备上没走到（要先把所有任务清完）；空态文案由
   `dashboard_focus_test`「空态不出现分组小标题」覆盖。
4. **跨年的日历滑切月**只在自动化测试里验过（12 月 → 1 月），设备上只走了 11 月 ↔ 12 月。
5. 长原文到「整屏滚不完」的程度没造数据验证，只验了 3 行原文。

## 七、本版已知限制

- 演示数据只存在内存，退出应用即恢复初始数据（包括本次填的 30 分钟耗时）。
- 分类与优先级字段仍留在数据层（`TaskItem.priority` / `TaskCategory`），
  界面不展示、不写入；将来要复活时无需迁移。
- 概览「即将到来」窗口固定 3 天，不可配置。
- 排序是固定规则（有截止时间按时间升序 → 无截止时间最后 → 同时间按标题），
  本版不提供任何排序入口。

## 八、定稿补记（同日第二轮）

第一轮交付后我把「计划原文 vs 实际做法」的差异摊开请用户拍板，三处结论见
`docs/v2.5_change_plan.md` 第九节。据此改了两处代码：

| 改动 | 文件 | 测试影响 |
|---|---|---|
| 已完成的任务一律不进「重点与今日安排」，勾掉即走 | `dashboard_mock_data.dart`（跳过已完成）、`focus_entry.dart`（删 `FocusStatus.completed` / `isCompleted`）、`focus_section.dart`（圆环只画空心圈） | `dashboard_focus_test` 两条改写；条数不变 |
| 耗时折叠行加「清空」（仅已设耗时出现） | `quick_add_sheet.dart` | `duration_custom_test` 新增 1 条 |

复核命令与结果：

```bash
$ flutter analyze lib test
No issues found! (ran in 10.0s)

$ ./tools/test.sh
00:23 +301: All tests passed!
```

APK 重新构建：

```bash
版本码：19    版本名：2.5.0
签名：  C=US, O=Android, CN=Android Debug
SHA-256：7D1088E2E35344EFD21D96DB6F6988AD48DCC4CC9CD0669E3F7523EA1B9D6D51
大小：  53586290 字节（51.1 MB）
```

设备复核（同一台模拟器，截图 44–46，见上表）：概览「今日」由 6 条变 4 条；
勾掉逾期任务后整组消失并出现撤销提示；折叠行「30 分钟 / 清空 / 修改」→ 点清空
回到「未设置预计耗时 / 设置」。

---

# V2.6（日历手势两项改造）验证记录 · 2026-11-18

本版只动日历的**手势**，别处没有功能变化：

1. 时间块从「直接拖」改成「长按之后才拖」；
2. 周视图 / 日视图补上左右滑动（原来只有月视图能滑）；
3. 顺带把拖动的落地方式从「页面内覆盖表」改成「写回数据源」。

## 一、环境

| 项 | 值 |
| --- | --- |
| Flutter / Dart | 3.47.9（stable）/ Dart 3.13.7 |
| 项目路径 | `C:/Users/Mensa/Desktop/taskflow` |
| 测试机 | Android 模拟器 `tf_test`，Android 14，1080×2400 / 420dpi |
| 依赖 | 零第三方依赖（`pubspec.yaml` 未新增） |

## 二、静态分析

```bash
$ flutter analyze lib test
Analyzing 2 items...
No issues found! (ran in 5.8s)
```

## 三、自动化测试

```bash
$ ./tools/test.sh
00:25 +335: All tests passed!
```

**301 → 335 条，新增 34 条，全绿。** 新增文件与覆盖点：

| 测试文件 | 条数 | 覆盖什么 |
| --- | --- | --- |
| `test/calendar_block_drag_test.dart` | 15 | 点击打开详情且时间不变；不长按直接拖动不改时间也不弹提示；纵向滑动仍归页面滚动；长按—移动—松手按目标位置更新且时长不变；原地松手不提交；不足一个吸附刻度不提交；长按后横向拖不改时间也不翻页；拖动结果在数据源 / 详情 / 任务三处一致；冲突时点名撞上哪一条且不动另一条；减少动画仍可拖；上下越界夹住不回绕；抖动幅度 ≤ 3dp 且 220ms 自动停；减少动画时用缩放代替抖动 |
| `test/calendar_swipe_week_day_test.dart` | 19 | 周视图换周且保持星期几；周视图跨月 / 跨年；日视图前后一天；日视图跨月 / 跨年 / 闰年（2028-02-28→02-29）/ 平年（2027-02-28→03-01）；日视图顶部日期跟随；三视图共用选中日期不跳回今天；跨月后切回月视图网格对齐；纵向滚动不换日；点时间块不换日；长按拖动中途不翻页；位移不足不动；速度阈值认账；连续滑动不漂 |

**没有改动的既有测试**：本次没有为了让旧用例通过而放宽任何断言。

## 四、构建

```bash
$ ./tools/build_apk.sh
版本码：20    版本名：2.6.0
证书：  C=US, O=Android, CN=Android Debug（内部测试包）
SHA-256：F738FD8889F5FBF76D4ACF7875A7A784A509F44B5C655B11A74312B92DEC2A38
大小：  53619058 字节（51.1 MB）
```

产物 `dist/TaskFlow-v2.6.0-internal.apk`，归档副本 `历史版本/V2.6.0.apk`（哈希已校验一致）。

## 五、设备验证（模拟器实装 + 看屏）

| 截图 | 内容 | 对应需求 |
| --- | --- | --- |
| `47-calendar-week-view.png` | 周视图 11/16–22，周三 18 选中 | 2 |
| `48-week-swipe-next.png` | 左滑到 11/23–29，选中仍是周三 25 | 2 |
| `49-week-swipe-prev.png` | 右滑回 11/16–22 | 2 |
| `50-calendar-day-view.png` | 日视图（此版本还没有日期头，见下条） | 2 |
| `51-block-longpress-drag.png` | **长按拖动**：08:00–09:50 → 09:00–10:50；底部「已移到 09:00，但与「C 语言课程设计选题上报」时间重叠——两块会并排显示，你可以再挪一次或改那条的时间」 | 1 |
| `52-detail-after-drag.png` | 点开同一块：详情「时间 09:00 - 10:50」 | 1 |
| `53-day-swipe-next.png` | 日视图左滑到 11/19（英语四级模拟考 09:00–11:20） | 2 |
| `54-task-block-dragged.png` | 长按拖动**任务派生**的块：20:00 → 21:00 | 1 |
| `55-task-time-synced.png` | 任务页里同一条变成「明天 21:00」 | 1 |
| `56-day-view-with-date.png` | 复验：日视图顶部出现「11月18日 周三」 | 2 |

## 六、走查中发现并修掉的问题

1. **日视图看不出是哪一天**。顶部只有「2026年11月」，滑到别的日子之后没有
   任何地方写着具体日期。修复：`TimelineBoard` 在单列模式（日视图）下，
   时间轴上方加一行 `AppDateUtils.dayLabel`（「11月18日 周三」）。
   截图 `50`（修前）→ `56`（修后）。
2. **拖动越界到 24:00 会回绕成 00:00**。原实现的起点上界是
   `24:00 − 时长`，正好落在 1440 时 `ClockLabel.of` 回绕成 `00:00`，
   于是块高又按「结束早于开始」退回 30 分钟——位置和高度一起乱。
   改为 `24:00 − 时长 − 1 分钟`，并用 `math.max` 兜住「时长超过 18 小时」
   的异常数据（否则 `clamp` 的上界会小于下界而抛异常）。
3. **单点事件拖动后凭空长出 30 分钟**。原 `_applyMove` 一律
   `endLabel = start + duration`，而「23:59 交作业」这种没有结束时刻的条目
   `durationMinutes` 只是用来算块高的 30 分钟。改为：`endLabel` 原本为空就
   保持为空。

## 七、本版**仍然没有**验证的部分

1. **真机**（用户自用手机）。长按 500ms 的手感、抖动幅度、触觉强度只有真机能判断。
2. **TalkBack 走时间块**。`Semantics` 标签里没有「长按可拖动」的提示，
   无障碍用户目前无法拖动改时间。
3. **跨日期拖动**（把块拖到次日）本版没有实现，也没有假装支持。
4. **深色主题下的长按态**。测试里只用浅色主题跑了拖动，深色只保证不崩
   （`contrast_test` 覆盖配色，不覆盖拖动视觉）。
5. **小屏**（360dp 宽）下的周视图长按拖动：用例视口是 1000dp 宽，
   真机 360dp 时 7 列每列只有 ~45dp，长按目标更小，未实测。

## 八、本版已知限制

- 拖动只改当天时刻，不跨日期；跨天请用任务详情里的日期控件。
- 拖任务派生的块会真的改任务截止时间，任务可能因此从「今天」变「逾期」。
  这是「三处一致」的必然结果。
- 演示数据只存在内存，退出应用即恢复（包括本次拖动）。
- 拖动中的块提到最上层，但底下的块仍可能被压住一角；没有「目标位置高亮框」。

---

# 附录：V2.7 最终一轮（B8，2026-11-21）

> 本附录是**当前版本**的测试结果。上面一到八章是 V2.6 的记录，保留历史事实。

## 一、环境

```bash
env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
  "C:/Users/Mensa/dev/toolchain/flutter/bin/flutter.bat" analyze lib test
env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY \
  "C:/Users/Mensa/dev/toolchain/flutter/bin/flutter.bat" test
```

摘代理是必须的：本机 `HTTP_PROXY` 常驻，会让 `flutter_tester` 连不上
127.0.0.1 的 WebSocket，表现为**所有用例在 loading 阶段失败**（一行都没跑）。

## 二、静态分析

```
Analyzing 2 items...
No issues found! (ran in 5.5s)
```

## 三、全量测试

```
00:38 +533: All tests passed!
```

| 阶段 | 条数 | 文件数 |
|---|---|---|
| V2.6 交付 | 335 | 约 35 |
| B6 后 | 474 | — |
| B7 后 | 527 | 52 |
| **B8（最终）** | **533** | **53** |

B8 唯一新增文件：`test/final_consistency_test.dart`（6 条，端到端一致性）。

## 四、B8 新增用例

| 用例 | 守的是什么 |
|---|---|
| 场景一：消息转为考试 → 已处理 / 清单 / 概览 / 日历四处同一 id | 四端同一行记录，原文与来源不变 |
| 场景一续：三类各转一条，日历投影的 id 与类型都对得上 | 三类都能落库、投影不重不丢 |
| 场景二：消息进回收站 → 安排仍在；永久删除后成为无来源安排 | 两条状态轴互不牵连 |
| 场景三：清单勾选完成 → 概览 / 日历 / 消息关联安排同步 | 完成态只有一个来源 |
| 场景四：日历拖动改时间 → 三处时间一致，原文 / 来源 / 完成态不变 | 改时间不撤销完成 |
| 场景四续：详情里改时间 → 清单 / 概览 / 日历同步，原文与来源不变 | 改标题后旧标题在概览消失（没有第二份记录） |

## 五、这一轮踩到的坑（写给下一次）

1. **测试视口 800×600 里，底部按钮会「静默点空」**。`AppBottomSheet` 与导入页都是
   `SingleChildScrollView`，按钮文字中心正好压在 y=600 的边界上，`tester.tap`
   只产生 warning 不报错 → 用例看似通过、数据没变。统一先
   `ensureVisible` / `scrollUntilVisible` 再点。
2. **`ClockLabel.of` 输出补零的「09:00」**，不是「9:00」。断言写错会白跑一轮。
3. **`store.convert` 是幂等的**：同一条消息第二次调用返回原记录、不覆盖类型。
   要测「三类都能转」必须用三条不同的消息。
4. **`find.byType(TextField)` 只返回当前路由的**（下层路由 offstage 被跳过），
   所以弹面板后拿到的仍是 3 个：内容 / 群名 / 发送人。
5. **模拟器同时在跑会拖慢测试**：本轮先跑完测试再启模拟器，没有出现
   `did not complete`。

## 六、这一轮改过的既有断言（只有一条）

`test/time_and_sync_test.dart` 里原有一条「消息页不含任何 AI 字样」——
B7 新增了「AI 接管」入口，原断言的对象已经不存在。改成了**逐条点名** 7 个旧过程态
文案（待识别 / 待确认消息 / AI 提取中 / AI 已识别 / AI 已转化 / 疑似重复 / 已生成任务），
比原来更严格。**没有任何业务断言被删除或放宽。**

## 七、APK 与设备

| 项 | 值 |
|---|---|
| 产物 | `dist/TaskFlow-v2.7.0-internal.apk`（54,308,046 字节） |
| SHA-256 | `8B9411D21866573DE2A2C633BFF5446395385A4E3BD11F583AA9187ECF33A05F` |
| versionName / Code | `2.7.0` / `21` |
| 签名 | debug 证书，APK Signature v2 |
| 权限 | 仅 `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`，**无 INTERNET** |
| 设备 | Android 14 模拟器（API 34，1080×2400 / 420dpi，AVD `tf_test`） |
| 安装 | `adb install -r` → `Success`；2.6.0 → 2.7.0 覆盖升级成功 |
| 截图 | 25 张（`docs/screenshots/b8_*.png`） |

**物理真机仍未验证**，原因与补做计划见 `docs/v2.7_final_delivery.md` 第十四节。


---

## 附录：V2.7 B9（入口改名 + 快速添加识别，2026-11-21）

- 环境：`env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY flutter test`
- 静态分析：`flutter analyze lib test` → No issues found
- 全量：`00:40 +572: All tests passed!`（55 个测试文件；B8 的 533 → 572，净增 39 条）
- 新增 `test/type_rule_engine_test.dart`（22 条）：指令第八节 12 条必测 + 优先级 /
  上下文 / 歧义 / 来源 / 时间字段。
- 新增 `test/b9_quick_add_and_naming_test.dart`（8 条）：三类按识别结果落库、
  三端同条、原文来源不伪造、手选优先、入口文案与语义标签、任务类型标签保留。
- 既有测试更新：工作台 Tab 文案批量改「清单」（`openWorkbenchTab` 辅助函数统一），
  AI 种子分类预期按更准的规则更新（全自动转 4 → 6 条，理由写进测试注释），
  未放宽任何业务断言。


---

## 附录：V2.7 B10（三端展示统一，2026-11-22）

- 环境：`env -u http_proxy -u https_proxy -u HTTP_PROXY -u HTTPS_PROXY flutter test`
- 静态分析：`flutter analyze lib test` → No issues found
- 全量：`00:43 +588: All tests passed!`（56 个测试文件；B9 的 572 → 588，净增 16 条）
- 新增 `test/three_end_sync_test.dart`（16 条）：正式集合口径、AI 建议隔离、
  无日期安排三端可见与「不编造时间」、设置/清空日期的往返、
  三端完成/编辑/拖动/删除/撤销同步、日历类型胶囊不变。
- 本次只有一处产品代码改动：`lib/features/calendar/presentation/calendar_page.dart`
  —— 正式区拆成「有日期（进列表与统计）」+「无日期（未安排时间区域）」两个 getter；
  月度视图、拖动、类型胶囊、消息页、回收站、AI 接管一行未改。
- 踩坑：日历下方列表只列**选中日**的安排，测试里拿前天/明天的种子去断言
  「今天看得见」会假失败；胶囊文字带计数（「考试 4」），`find.text('考试')`
  匹配不到，要按 `AppFilterChip.label` 定位。
