# TaskFlow Offline 1.0 — 项目一：基础框架与 UI/UX 视觉交互系统（V2.2）

> 一个**完全离线**的 Android 效率工具基础工程。本项目交付基础工程 + UI/UX 视觉交互系统：
> **没有任何联网权限**，任务/消息/考试全部是本机内存里的演示数据。
> 不做真实数据库、不做通知监听、不接本地 AI 模型——这些属于后续子项目。

| 项 | 值 |
|---|---|
| 项目名 | `taskflow` |
| APP 显示名 | `TaskFlow` |
| Android 包名 | `cn.edu.cumt.taskflow` |
| 版本 | **`2.2.0+16`**（内部测试包） |
| 设计规范 | TF-01 UI/UX V2.0（主色 `#2563EB`） |
| Flutter | `3.47.9`（stable）/ Dart `3.13.7` |
| JDK | Eclipse Temurin `17.0.21+9` |
| Android SDK | compile 36 / min 24 / target 36 |
| 第三方依赖 | **0 个**（只用 Flutter SDK 自带包） |
| 交付产物 | `dist/TaskFlow-v2.2.0-internal.apk`（51.0 MB / 53,504,654 字节） |
| SHA-256 | `4BB42DDE588CBC3B9A98DC27AEDCD82B4250C7DA3C62998A837D9A003CFED0AD` |
| 签名 | Android debug 证书（内部测试用，正式方案见 `docs/release_signing.md`） |
| 自动化测试 | **247 条全部通过**；`flutter analyze` 无问题 |
| 设备验证 | Android 14 模拟器（1080×2400 / 420dpi）实装跑通，16 张截图见 `docs/screenshots/` |
| 构建日期 | 2026-11-17 |

> **本版（V2.2）做的是「消息来源」**：每条消息带来源应用 / 类型 / 群名 / 发送人，
> 由消息生成的任务也带着同一份来源。逐条对照见
> [`docs/acceptance_checklist_v2.2.md`](docs/acceptance_checklist_v2.2.md)。
>
> 上一版（V2.1）是对照第三方《验收结论：暂不通过》的整改，记录保留在第二节。
> 逐条对照表在 [`docs/acceptance_checklist_v2.1.md`](docs/acceptance_checklist_v2.1.md)，
> 包括仍然没有闭环的 4 项，不遮掩。

---

## 一、本版（V2.2）改了什么：消息与任务的来源

### 1. 一条消息现在知道自己从哪来

原来是「微信」两个字就完了。现在每条消息带四个独立字段：

```dart
MessageOrigin(app: 微信, type: 群聊, groupName: '2024级高数A班学习交流群', sender: '李静')
```

卡片顶部一行：`微信 · 2024级高数A班学习交流群 · 李静`（应用名加粗，放不下就省略）
详情面板四行：来源应用 / 来源类型 / 群名称 / 发送人（长群名换行，不截断）

### 2. 缺字段就说「未知」，绝不从正文猜

| 情况 | 显示 |
|---|---|
| 群聊缺发送人 | `微信 · 高数学习群 · 发送人未知` |
| 群聊缺群名 | `微信 · 群聊名称未知 · 张三` |
| 私聊 | `微信 · 李四` |
| 什么都没有 | `来源未知` |

`msg-008` 的正文写着「辅导员：奖学金材料下周一前交到办公室」，但它的发送人字段
是空的，界面就写「发送人未知」——**不会**把「辅导员」三个字当人名。
占位词用斜体，是「这不是读到的内容」的视觉信号。

### 3. 转成任务后，来源跟着走

`TaskItem.origin` 是 `MessageOrigin?`：

- 由消息转化而来 → 整块传 `message.origin`，任务卡片末行、任务详情「来源信息」
  显示的是**同一个值对象**，不可能出现「消息显示张三、任务显示李四」；
- 手动创建（快速添加 / 任务页输入框 / AI 页新建）→ `origin == null`，
  界面**整块不出现**，不会凭空冒出一个「来源未知」。

勾选完成、改优先级都走 `copyWith`，`origin` 用 `?? this.origin` 兜底，不会丢。

### 4. 演示数据覆盖九种来源形态

10 条消息里：群聊齐全 / 超长群名 / 缺发送人 / 缺群名 / 私聊 / 短信 / 只有应用 /
手动录入 / 完全没来源，各有一条。三条新增的都带明确目的，不是凑数。

---

## 二、上一版（V2.1）改了什么（保留记录）

### 1. 日历和任务页共用一份数据（P0）

之前日历有自己的假事件，任务页改了日历没反应——两页各说各话。
现在 `DemoCalendarStore.events` **每次读取时从任务列表现算**任务事件，
只有考试 / 个人安排 / 学习计划存在自己的列表里：

```
任务页改标题 / 改截止 / 勾完成 / 删除 / 新增  →  日历立刻跟着变（不用刷新）
```

**为什么派生而不是双写**：双写总有一天会漏同步，漏的那天用户不知道信哪边。
派生只有一份真相，代价是每次读要现算——十几条数据完全付得起。

### 2. 日历四类事件，配色与策划案对齐

| 类型 | 颜色 | 来源 | 能勾完成吗 |
|---|---|---|---|
| 考试 | **橙** | 日历自有 | 不能（考试不是待办） |
| 任务 | **蓝** | 任务页派生 | 能，改的是同一份任务 |
| 个人安排 | **绿** | 日历自有 | 不能 |
| 学习计划 | **紫** | 日历自有（AI 建议用虚线框） | 不能 |

之前考试是紫色、个人安排根本没区分出来，这次从色板（`AppPalette`）到
圆点、时间块、标签、图例全部换成同源取色（`MonthGrid.dotColorOf` 是唯一入口）。

### 3. 日历三视图

| 视图 | 内容 |
|---|---|
| **月** | 圆点显示四类事件（每天最多 4 个），点日期**弹出当日详情面板**（按类型分组），不再只换列表 |
| **周** | 06:00–24:00 时间网格 + 每小时刻度 + 时间块（块高按真实时长）+ 重叠分栏 + **长按拖动改时间（15 分钟吸附）** + 撞车提示 |
| **日** | 纵向时间轴，块内显示「08:00 - 09:50」；点块开**共享详情面板**：查看关联任务 / 启动专注（标注后续版本）/ 标记执行结果 / 看备注 |

顶部一排类型胶囊既是**筛选**也是**图例**（带条数：「考试 4」「任务 9」）。

### 4. 消息状态体系：六态 + 七个筛选

| 状态 | 含义 |
|---|---|
| 待识别 | 刚进来，还没出结果 |
| 待确认 | 识别完成，等用户决定 |
| 疑似重复 | 与已有任务相似 |
| 识别失败 | 解析不出来 |
| 已生成任务 | 已经变成任务 |
| 已归档 | 用户标记处理完，不建任务 |

筛选胶囊：全部 / 未处理 / 待识别 / 待确认 / 疑似重复 / 已生成任务 / 已归档。
**统计和筛选共用同一个 `InboxFilter.matches()`**，不会出现「概览说 5 条、点进去 4 条」。
概览页的「消息处理」是四格可点统计，每格带着自己的筛选跳过去。

### 5. 快速添加：三类都能建

之前只有任务能建、考试是「未开放」。现在任务 / 考试 / 个人安排三类都真实可写：

- 任务 → 任务列表（同时出现在概览进度环与日历）
- 考试 → 日历（橙色块，**不进任务页**——考试不是待办）
- 个人安排 → 日历（绿色块）

工作台的 FAB 和日历的 FAB 是**同一个组件**（`QuickAddFab`），保存后都给「撤销」。

### 6. 任务页：五组分组 + 两种排序

逾期 / 今天 / 即将 / 以后 / 无截止，另加「已完成」；
排序可选「按截止时间」或「按优先级」。空分组不占位，避免一屏都是标题。

### 7. 我的页面：数据管理八格

任务 / 考试 / 消息 / 聊天记录 / 偏好记忆 / 附件空间 / 回收站 / App 数据。
真实条数显示真数；四项做不到的明确写「暂不可用」，不编数字。

### 8. 组件复用（验收清单点名的一条）

新增 `AppSearchField`：任务页与消息页原本各写一个「搜索框」，图标大小、
清空按钮、提示语全不一样；现在共用一个。日历补上了 `QuickAddFab` 入口
（之前只有工作台有，与文档不符）。

### 9. 模拟器实测（本轮新增）

装上 Android 14 模拟器实跑，覆盖启动、四个栏目、日历三视图、快速添加、
消息筛选、我的页、深色模式、覆盖升级。截图在 `docs/screenshots/`。
**真机仍然没有**——这条不糊弄，见第七节。

### 10. 架构：明确记录与策划案的偏差

策划案指定 Riverpod，本项目用的是 `ChangeNotifier` + `ValueNotifier`。
理由与迁移路径写在 [`docs/architecture.md`](docs/architecture.md) 5.1 节——
这是**偏差声明**，不是「忘了」。

---

## 三、怎么运行（Windows / Git Bash）

### 1. 先设置环境变量

```bash
export JAVA_HOME="C:/Users/Mensa/dev/toolchain/jdk17"
export ANDROID_HOME="C:/Users/Mensa/dev/toolchain/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export PATH="/c/Users/Mensa/dev/toolchain/flutter/bin:$JAVA_HOME/bin:$PATH"

cd "/c/Users/Mensa/Desktop/taskflow"
```

> 工具链在 `C:\Users\Mensa\dev\toolchain\`，**没写入系统 PATH、没改注册表**，
> 删掉该目录即可完整移除。

### 2. 常用命令

```bash
flutter doctor -v                  # 环境体检
flutter pub get                    # 解析依赖（零第三方包）
flutter analyze lib test           # 静态分析
./tools/test.sh                    # 跑全部测试（已处理代理问题，见下）
./tools/build_apk.sh --internal    # 构建内部测试包
```

> **必须用 `./tools/test.sh` 而不是直接 `flutter test`**：本机 `HTTP_PROXY` 常驻，
> 会让 `flutter_tester` 连 127.0.0.1 的 WebSocket 失败，报
> `WebSocketException: Invalid WebSocket upgrade request`——表现是**所有用例都在
> loading 阶段失败**，看着像代码崩了，实际一行都没跑。脚本会摘掉代理变量并设 `NO_PROXY`。

> **机器同时在跑模拟器时**，测试请加 `--concurrency=1`：软件渲染的模拟器会吃满 CPU，
> 默认并发下 `flutter_tester` 可能起不来，报 `did not complete`（超时，不是断言失败）。
> 空闲机器上默认并发同样全绿。

> **`flutter build apk --release` 会直接失败**，这是刻意的：缺少 `android/key.properties`
> 时不允许产出 release 包，避免 debug 证书签发的包被当成正式包分发。

### 3. 安装 APK

```bash
adb install -r dist/TaskFlow-v2.1.0-internal.apk
```

### 4. 校验包没被替换

```bash
sha256sum dist/TaskFlow-v2.1.0-internal.apk
```

应为 `890509657EC3BC7BD03E1642B82E79020077B22B46A6DE74379276CE9A1AB8B0`。对不上就不要安装。

### 5. 关于升级

`versionCode` 15；14 是 V2.0.0，1–13 是 V1.0.x。都用**同一张 debug 证书**，
所以可以直接覆盖升级（模拟器上实测：先装 2.0.0 再 `install -r` 2.1.0，`Success`）。
换成正式签名后就不再具备这个条件。

---

## 四、目录结构

```text
taskflow/
├── android/                      # Android 原生工程（Flutter 生成 + 品牌化配置）
├── assets/{images,icons,fonts}/   # 资源目录占位（后续项目使用）
├── docs/
│   ├── acceptance_checklist_v2.1.md  # ★ 对照第三方验收的逐条整改表
│   ├── screenshots/               # ★ 模拟器实拍截图（10 张）
│   └── …                          # 架构 / 组件 / 测试 / 决策 / 签名文档
├── lib/
│   ├── main.dart                  # 入口：绑定引擎、锁定竖屏
│   ├── app/                       # App 根组件、静态配置、全局主题、AppPalette
│   ├── core/                      # 常量、日期工具、应用级时钟、错误抽象
│   ├── navigation/                # 路由表、AppShell（4 栏）、导航配置
│   ├── design_system/             # 色板 / 字体 / 间距 / 圆角 + 23 个通用组件
│   ├── features/
│   │   ├── workbench/             # 工作台容器（概览 / 任务 / 消息三 Tab）
│   │   ├── dashboard/             # 概览页 + 六部分组件
│   │   ├── ai_assistant/          # AI 助手（模型 / 演示数据 / 页面 / 卡片）
│   │   ├── quick_add/             # 全局快速添加（FAB + 面板，三类可建）
│   │   ├── calendar/              # ★ 三视图 + 数据源（派生式）+ 三个面板
│   │   ├── inbox/                 # 消息（工作台的「消息」Tab）
│   │   ├── tasks/                 # 任务（分组 + 排序 + 勾选三段式动效）
│   │   └── profile/
│   └── shared/                    # 跨模块模型（TaskItem / CalendarEvent / InboxFilter…）
├── test/                          # 23 个测试文件，228 条用例
│   └── support/workbench_nav.dart # 统一的工作台 Tab 打开方式
├── tools/
│   ├── build_apk.sh               # 构建：判断签名模式、核对证书、算哈希
│   └── test.sh                    # 测试：摘掉代理变量后跑 flutter test
├── dist/                          # 构建产物
├── 历史版本/                       # 十五个版本的 APK 归档 + 哈希清单
├── pubspec.yaml
└── analysis_options.yaml
```

---

## 五、完全离线与权限策略

Release APK 实际核对（`aapt2 dump permissions`）：

```
package: cn.edu.cumt.taskflow
permission: cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION
uses-permission: name='cn.edu.cumt.taskflow.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'
```

**没有 `INTERNET` 权限**——这是「完全离线」最硬的证据：装上去之后这个包在系统层面
就没有联网能力。`debug/` 与 `profile/` 里的 `INTERNET` 是 Flutter 模板为热重载加的，
不进 Release 包。

所有任务/消息/日程都来自内存里的演示数据（`features/*/data/demo_*_store.dart`），
不持久化，界面上有「演示数据」标识；AI 回复由关键词规则生成，不联网。

---

## 六、项目一做了什么 / 没做什么

**已完成**：环境搭建、工程目录、设计系统（浅色 + 深色 + 减少动画）、四栏导航、
工作台三 Tab、概览页六部分、AI 助手（结构化卡片 + 模拟流式 + 三级确认）、
我的页面（模型状态 / 数据管理八格 / 设置 / 关于）、全局快速添加（三类）、
日历（月/周/日三视图 + 四类事件 + 拖动 + 冲突提示 + 两个面板）、
消息（六态 + 七筛选 + 转化 / 归档 / 撤销 / 左滑删除二次确认）、
任务（增删改查 / 勾选三段式动效 / 五组分组 / 两种排序 / 筛选搜索）、
空/加载/错误状态、Android 适配、228 条自动化测试、模拟器实机验证、APK、文档。

**明确不做**（属于后续子项目）：SQLite 业务数据库、真实任务数据、课程表管理、
真实考试数据、Android 通知监听、跨应用消息收集、系统分享接收、本地 AI 模型与真实推理、
本地文件知识库、真实后台提醒调度、数据导出与云同步。

---

## 七、已知限制（如实说明）

1. **真机没测过**。这台机器没有 Android 设备，也没有第二个能借的。已经做的是：
   Android 14 模拟器（1080×2400 / 420dpi）实装、跑通全流程并截图。
   没做的是：真机手感、真实刘海/挖孔、手势条实拍、厂商 ROM 差异。
2. Release APK 仍是 **debug 签名**（`CN=Android Debug`），只能内部测试。
   正式签名方案见 `docs/release_signing.md`——注意「换签名后无法覆盖升级」
   这个必须提前决定的点。
3. 演示数据以「首次访问当天」为基准相对生成，进程存活期间**不会重置**；
   想回到初始数据，用「我的 → 数据管理 → 清理演示数据」，或结束进程再打开。
4. AI 助手的回复是**关键词规则**，不是模型推理。问超出四条固定指令的话，它会直说
   「这句话我还处理不了」，不会硬编一个答案。
5. 快速添加的截止时间识别是本地正则（`DueParser`），只覆盖常见的日期/时间说法；
   认不出就留空，需要手动选。
6. **周视图里不是每个块都写得出起止时间**：一周 7 列在竖屏上每列只有 47dp，
   扣掉色条与内边距只剩 30dp 放字。规则是：列宽够就写「8:00-9:50」，
   只够一半就写开始时刻「8:00」，块太矮就只留标题——完整起止时间在日视图、
   详情面板里一定有。详见 `docs/design_decisions.md` 决策 30。
7. **日历的 FAB 会盖住周/日视图右下角一小块时间轴**（约 56dp 见方）。
   时间轴随页面滚动，把那一块滚上来即可；没有做成自动避让，因为周视图的列宽
   本来就紧张，再让出 56dp 会让 7 天彻底挤不下。
8. **消息来源全是模拟数据**。项目一不监听通知、不读聊天记录，所以「微信 ·
   高数群 · 李静」里的每一个字都来自演示数据，不是真的从系统里读到的。
   真实来源要在通知监听子项目里接（届时扩 `MessageSource` / `MessageSourceType`
   即可，`switch` 是穷尽的，编译器会拦住漏改）。
9. **任务的「编辑」仍是占位**：详情页点「编辑任务」只提示开发中。因此
   「编辑后来源不变」目前由 `TaskItem.copyWith` 兜底保证，没有端到端链路可验。

---

## 八、文档索引

| 文档 | 内容 |
|---|---|
| [PRD.md](PRD.md) | TaskFlow Offline 1.0 产品范围、功能规则和验收基准 |
| [PROJECT_GUIDE.md](PROJECT_GUIDE.md) | 十个子项目的目录、实施顺序与阶段交付导引 |
| **`docs/acceptance_checklist_v2.2.md`** | **本版（消息来源）逐条对照与证据，含没做到的边界** |
| `docs/acceptance_checklist_v2.1.md` | 上一版：对照第三方验收清单的逐条整改与证据 |
| `docs/architecture.md` | 分层架构、技术选型理由、导航与状态方案（含 Riverpod 偏差决策） |
| `docs/ui_design_system.md` | 色板、字体、间距、圆角、组件规范、深浅色与适配 |
| `docs/component_guide.md` | 全部通用组件的参数、用法与复用关系（含 V2.2 来源组件） |
| `docs/development_log.md` | 十六轮开发记录（第十六轮 = V2.2 消息来源） |
| `docs/test_report.md` | 实际执行过的命令与测试结果（含 V2.2 章节） |
| `docs/design_decisions.md` | 规范冲突的逐条裁定（33 条决策） |
| `docs/release_signing.md` | 正式签名方案：keystore 生成、备份、升级策略 |
| `历史版本/README.md` | 十六个版本的版本号、日期、改动与 SHA-256 |
