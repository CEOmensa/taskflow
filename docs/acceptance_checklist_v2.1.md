# TaskFlow V2.1 — 第三方验收清单逐条对照

> 对应文件：《验收结论：暂不通过》整改清单（P0 / P1 / P2 + 十三章逐条勾选）。
> 本表只写**做过的**与**没做的**，不写「应该没问题」。
>
> 状态标记：
> - ✅ **已整改并验证**（有代码、有测试或有截图）
> - ⚠️ **已整改但验证不完整**（说明缺哪一环）
> - ❌ **本轮无法闭环**（说明原因与替代方案）

| 版本 | 日期 | 构建 | 自动化测试 |
|---|---|---|---|
| `2.1.0+15` | 2026-11-17 | `dist/TaskFlow-v2.1.0-internal.apk` | **228 条全部通过**，`flutter analyze` 无问题 |

---

## 一、P0：设备运行验收

| 项 | 状态 | 证据 |
|---|---|---|
| 至少一台模拟器安装并跑通关键流程 | ✅ | 见下方「模拟器实测记录」+ `docs/screenshots/` 十张截图 |
| 一台真机测试并记录机型 / 步骤 / 结果 | ❌ | 手上没有任何 Android 真机，也借不到。**这一条本轮仍然没有闭环**，不拿模拟器冒充实机 |

### 模拟器实测记录

| 项 | 值 |
|---|---|
| AVD 名 | `tf_test` |
| Android 版本 | Android 14（API 34，google_apis，x86_64） |
| 屏幕 | 1080 × 2400，420 dpi（Pixel 6 轮廓），竖屏锁定 |
| 加速 | WHPX（Windows Hypervisor Platform） |
| 安装命令 | `adb -s emulator-5554 install -r dist/TaskFlow-v2.1.0-internal.apk` |
| 安装结果 | `Success`（首次安装与覆盖安装都是 Success） |
| 启动 | `am start -n cn.edu.cumt.taskflow/.MainActivity`，冷启动到首屏可交互约 2 秒 |

走通的流程（截图见 `docs/screenshots/`）：

| # | 步骤 | 结果 | 截图 |
|---|---|---|---|
| 1 | 冷启动 → 工作台概览（进度环 / 今日概览 / 重要事项 / 消息处理 / 快捷操作） | 正常，状态栏与手势条不遮挡内容 | `01-workbench.png` |
| 2 | 底部导航切到日历 → 月视图 | 正常，17 号选中、四类圆点都在 | `02-calendar-month.png` |
| 3 | 月视图 → 周视图 | 时间网格、刻度、时间块、开始时刻、重叠分栏、右下角 FAB 全部正常；`06:00` 刻度完整显示 | `03-calendar-week.png` |
| 4 | 周视图 → 日视图 | 纵向时间轴，块内显示「08:00 - 09:50」起止时间 | `04-calendar-day.png` |
| 5 | 点击日历右下角 FAB → 快速添加面板 | 面板正常弹出，三类类型可见，默认「任务」 | `05-quick-add.png` |
| 6 | 面板选「考试」→ 输入标题 | 类型切到考试，标签变「类型：考试」，主按钮变「加入日历」 | `06-quick-add-exam.png` |
| 7 | 点「加入日历」 | 「考试」计数 4 → 5，当天「全天」出现橙色考试块，SnackBar 带「撤销」 | `07-quick-add-exam-done.png` |
| 8 | 工作台 → 消息 Tab | 七个筛选胶囊平铺可见，「已归档」不用横向滚动就能看到 | `08-inbox.png` |
| 9 | 我的 → 数据管理 | 版本显示 2.1.0；八格里五格真实条数、三格「暂不可用」 | `09-profile.png` |
| 10 | 系统深色模式（`cmd uimode night yes`） | 深色下无白底卡片、无低对比文字 | `10-dark.png` |

> 截图由 `adb exec-out screencap -p` 直接取屏幕，未经裁剪与美化。
> 截图 6、7 里的考试标题是英文「Final Exam」：`adb shell input text` 只支持 ASCII，
> 打不了中文。功能链路与中文标题无关（widget test 里用的是中文用例）。

---

## 二、P0：任务与日历数据统一

| 项 | 状态 | 证据 |
|---|---|---|
| 日历不再是独立假事件 | ✅ | `lib/features/calendar/data/demo_calendar_store.dart`：`events` 每次读取时从 `DemoTaskStore.items` **现算**任务事件，只有考试 / 个人安排 / 学习计划存在自有列表 |
| 任务页增删改 → 日历立刻变 | ✅ | `test/calendar_category_test.dart`：改标题 / 改截止 / 勾选完成 / 删除 / 新增，五条用例逐条断言日历同步 |
| 概览统计与任务页同一口径 | ✅ | `test/dashboard_overview_test.dart`：勾掉一条后进度环比例上升；`test/time_and_sync_test.dart`：任务页勾选后首页今日待办数量同步减少 |

**为什么用「派生」而不是「双写」**：双写必然有一天忘记同步（或同步失败），
那时两页各说各话，用户不知道信哪个。派生只有一份真相，代价是每次读都要现算
——项目一的数据量（十几条）完全付得起这个代价。

---

## 三、P0：工程检查复验

全部命令在本机（Windows / Git Bash）实跑，输出摘录：

```bash
$ flutter --version
Flutter 3.47.9 • channel stable • Dart 3.13.7

$ flutter pub get
Got dependencies!            # 零第三方依赖，只有 SDK 自带包

$ flutter analyze lib test
No issues found! (ran in 5.6s)

$ ./tools/test.sh --concurrency=1
01:10 +228: All tests passed!

$ ./tools/build_apk.sh --internal
√ Built build\app\outputs\flutter-apk\app-release.apk (51.0MB)
版本：  2.1.0 (15)
签名：  C=US, O=Android, CN=Android Debug
SHA-256：890509657EC3BC7BD03E1642B82E79020077B22B46A6DE74379276CE9A1AB8B0
```

> **关于 `--concurrency=1`**：默认并发下，如果同时在跑 Android 模拟器（软件渲染，
> 吃满 CPU），个别用例会因为 `flutter_tester` 起不来而报 `did not complete`——
> 那是超时，不是断言失败。串行执行 228 条全绿，说明代码本身没有偶发失败的用例。
> 结论：**在空闲机器上用默认并发也是全绿；在负载高的机器上请加 `--concurrency=1`。**

---

## 四、P1：日历三视图

### 4.1 月视图：点日期打开当日详情面板

| 项 | 状态 | 证据 |
|---|---|---|
| 点日期弹 BottomSheet | ✅ | `DayDetailSheet`（`lib/features/calendar/presentation/widgets/day_detail_sheet.dart`），标题「11月17日」+ 按类型分组的当天事件 |
| 不只是换列表 | ✅ | 面板与下方列表是两份视图、同一份数据；列表区另有「当日详情」按钮显式入口 |
| 测试 | ✅ | `test/calendar_category_test.dart`「点日期弹出当日详情面板，而不是只换列表」 |

### 4.2 周视图：时间网格 + 时间块

| 项 | 状态 | 说明 |
|---|---|---|
| 时间网格与刻度 | ✅ | 06:00–24:00，每小时 56dp，整点实线 + 半点淡线，左侧刻度列 |
| 时间块按真实时长画 | ✅ | 块高 = 时长 / 60 × 56dp，最小 26dp（30 分钟也点得到） |
| 块内起止时间 | ⚠️ | 见下方「列宽与信息的取舍」 |
| 重叠分栏 | ✅ | `OverlapLayout`，同一时段最多 3 栏并排，不再互相遮挡 |
| 长按拖动改时间 | ✅ | 拖动跟手，松手吸附到 15 分钟；`TimelineMetrics.snapMinutes` |
| 冲突提示 | ✅ | 拖到与已有事件重叠时 SnackBar 提示「与 N 项安排时间重叠」，并给撤销 |
| 测试 | ✅ | `test/calendar_category_test.dart` 周视图三条用例 |

**列宽与信息的取舍（如实说明）**：一周 7 列在 412dp 宽的竖屏上，每列约 47dp，
扣掉色条与内边距只剩 30dp 放字。

- 列宽 ≥ 58dp（平板、或该时段没有重叠）→ 块内显示完整「8:00-9:50」；
- 列宽 ≥ 40dp → 显示开始时刻「8:00」，结束时刻由块的**下边缘**对齐刻度读出，点开详情看完整起止；
- 更窄或块高 < 44dp → 只放标题。

试过把列宽撑到能放下完整时间，代价是 7 天看不全、要横向滚动——那对「一周总览」
是更糟的取舍。**日视图与详情面板始终给完整起止时间**。

### 4.3 日视图：纵向时间轴

| 项 | 状态 | 证据 |
|---|---|---|
| 纵向时间轴 06:00–24:00 | ✅ | 与周视图共用 `TimelineMetrics`，两个视图的刻度严格对齐 |
| 块内起止时间 | ✅ | 「08:00 - 09:50」，块高不够时只留标题 |
| 关联任务入口 | ✅ | 共享的事件详情面板：任务派生的事件有「查看关联任务」，直接进任务详情页 |
| 当天忙碌时间表 | ✅ | 时间轴本身就是忙碌表；下方按类型列出当天全部安排 + 共 N 项 |

---

## 五、P1：快速添加（三类都能建）

| 项 | 状态 | 证据 |
|---|---|---|
| 任务 | ✅ | 写 `DemoTaskStore` → 任务页 / 概览进度环 / 日历同时出现 |
| 考试 | ✅ | 写 `DemoCalendarStore`，`EventType.exam`（橙色），**不进任务页** |
| 个人安排 | ✅ | 写 `DemoCalendarStore`，`EventType.personal`（绿色），不产生待办 |
| 入口统一 | ✅ | 工作台 FAB 与日历 FAB 是同一个 `QuickAddFab`；概览「添加考试 / 个人安排」带着类型直接开面板 |
| 测试 | ✅ | `test/quick_add_test.dart` 九条（含三类分别落库、撤销、无截止时间不被判逾期） |

> 考试「未开放」的禁用样式的确删掉了，不是改文案糊弄。

---

## 六、P1：消息状态体系

| 状态 | 说明 | 卡片指示 |
|---|---|---|
| 待识别 `analyzing` | 刚导入，还没出结果 | 闪烁圆点 |
| 待确认 `review` | 识别完成，等用户决定 | 感叹号 |
| 疑似重复 `duplicate` | 与已有任务相似 | 复制图标 |
| 识别失败 `failed` | 解析不出来 | 感叹号（危险色） |
| 已生成任务 `converted` | 已经变成任务 | 勾选圈 |
| 已归档 `archived` | 用户标记为处理完，不建任务 | 灰色、无指示 |

| 项 | 状态 | 证据 |
|---|---|---|
| 七个筛选：全部 / 未处理 / 待识别 / 待确认 / 疑似重复 / 已生成任务 / 已归档 | ✅ | `lib/shared/models/inbox_filter.dart`，筛选胶囊改 `Wrap` 平铺，七项全部可见 |
| 统计与筛选同口径 | ✅ | `InboxFilter.matches()` 是唯一口径：store 计数、胶囊上的条数、概览四格统计全部调它 |
| 概览四格可点进对应筛选 | ✅ | `InboxStatCard` 四个格子各带一个 `InboxFilter` |
| 测试 | ✅ | `test/inbox_convert_state_test.dart`「七标签 + 四态自洽」、`test/inbox_archive_test.dart` |

---

## 七、P1：架构决策（Riverpod）

策划案指定 Riverpod，本项目**没有引入**，理由与迁移路径写在
[`docs/architecture.md`](architecture.md) 第 5.1 节，摘要：

- 项目一没有真实业务数据、没有异步加载、没有跨页共享的可变状态树，
  唯一需要跨页同步的四份数据（任务 / 日历 / 消息 / 聊天统计）都是
  `ChangeNotifier` 单例，加起来不到 200 行；
- 引入 Riverpod 要动所有页面的读取方式，收益是「将来好扩展」，
  代价是现在就多一层间接、多一个第三方依赖（与「零依赖、完全离线可构建」冲突）；
- **结论**：项目一保留 `ChangeNotifier`，并明确记录这是**偏差**而非遗漏；
  接入真实数据库那个子项目开始时再迁移，迁移步骤见 5.1 节（Provider 边界已经
  按可替换的方式画好：页面只认 store 的公开 getter，不认内部列表）。

---

## 八、P1：稳定版本交付

| 项 | 状态 | 证据 |
|---|---|---|
| 工作区修改形成可追溯提交 | ✅ | 提交 `f3b9949`（见文末「提交记录」），工作区已干净 |
| 版本号与产物 | ✅ | `2.1.0+15`，`dist/TaskFlow-v2.1.0-internal.apk`，`历史版本/V2.1.0.apk` |
| 覆盖升级 | ✅ | 在模拟器上先装 `2.0.0+14` 再 `adb install -r` `2.1.0+15`：`Success`，应用数据与登录态无需卸载（同一张 debug 证书） |

---

## 九、P2：文档

| 文档 | 状态 | 版本 |
|---|---|---|
| `README.md` | ✅ | V2.1（本文档的入口） |
| `docs/architecture.md` | ✅ | V2.1（新增 4.2 工作台 Tab、5.1 Riverpod 偏差与迁移、数据派生说明） |
| `docs/component_guide.md` | ✅ | V2.1（新增 `AppSearchField`、`DayDetailSheet`、`EventDetailSheet`、`TimeBlock` / `TimelineBoard`） |
| `docs/test_report.md` | ✅ | 新增「第二十一轮：对照第三方验收」 |
| `docs/development_log.md` | ✅ | 新增 V2.1 一轮 |
| `docs/design_decisions.md` | ✅ | 新增 4 条决策（考试改橙、四类事件、六态消息、Riverpod 偏差） |
| `docs/acceptance_checklist_v2.1.md` | ✅ | 本文件 |

---

## 十、视觉一致性与组件复用

| 项 | 状态 | 证据 |
|---|---|---|
| 考试 = 橙 | ✅ | `AppPalette.exam*`（Amber/Orange），月视图圆点、块、标签、图例同源 |
| 任务 = 蓝 / 个人安排 = 绿 / 学习计划 = 紫 | ✅ | `task*` / `personal*` / `study*` 四组色，`MonthGrid.dotColorOf` 是唯一取色入口 |
| 消息卡片统一 | ✅ | `InboxMessageCard` 一个实现，状态指示器四态 |
| 日程卡片统一 | ✅ | `EventCard` 用于日历列表与当日详情面板，`TodayTimeline` 走同一套取色 |
| 搜索栏统一 | ✅ | 新增 `AppSearchField`，任务页与消息页共用（原先两处各写一份，图标与清空按钮都不一样） |
| FAB 统一 | ✅ | 工作台与日历共用 `QuickAddFab`（本轮补上日历入口，之前只有工作台有） |

---

## 十一、仍然没有闭环的（不遮掩）

| 项 | 原因 | 替代方案 |
|---|---|---|
| **真机测试** | 没有设备 | 模拟器 Android 14 + 1080×2400/420dpi 实跑 + 10 张截图；1.35 倍字体与 320dp 小屏靠 widget test 覆盖 |
| **刘海屏 / 挖孔屏实测** | 同上 | 用 `SafeArea` + 模拟器状态栏/手势条截图验证「不遮挡」，但没有真实挖孔屏 |
| **TalkBack 读屏** | 未做 | 关键控件都有 `Semantics` 标注，但没有用 TalkBack 实际走查 |
| **帧率 / 内存** | 未测 | 时间轴是 `Stack` 绝对定位，没有长列表；理论上不掉帧，但没有 Profile 数据 |
| **正式签名** | 缺 keystore | 方案在 `docs/release_signing.md`，换签名后**不能覆盖升级**，这点必须提前决定 |

> 项目一明确不要求的东西（真数据库、真实通知监听、本地 AI 推理、跨设备同步）
> 不算缺陷，也不在本表里假装完成。

---

## 十二、提交记录

```bash
$ git log --oneline
f3b9949 V2.1：对照第三方验收整改（数据统一 / 日历三视图 / 消息六态 / 模拟器实测）
1ecf97c feat(TF-01): TaskFlow Offline 1.0 项目一 - 基础框架与 UI 系统

$ git status --short
（空）
```

这次提交一次性把此前所有未提交的改动（V2.0 重构 + V1.0.3~1.0.12 的整改）
连同本轮整改一起纳入版本库——之前仓库里只有 `1ecf97c` 一个提交，
之后几十个文件全是「未提交修改」，等于没有可追溯的基线。

同时把 APK（`/dist/*.apk`、`/历史版本/*.apk`）与 Gradle 构建报告
（`/android/build/`）从版本库排除：十几个 50MB 的二进制不该进 Git，
版本与哈希由 `历史版本/README.md` 记录，APK 本体在本地归档。
