# V2.6 基线清单（B0 产物）

> 目的：在 V2.7 数据底座迁移之前，把工作区里 90 个未提交改动**归类、核对、固化成一次可回滚的提交**。
> 生成时间：2026-11-19
> 起点提交：`467b6ff`（V2.4：任务编辑闭环 + 首页直达详情）
> 基线提交：见本文末尾「提交记录」

---

## 一、总量与分类

| 类别 | 数量 | 说明 |
|---|---|---|
| 源码修改（`lib/`） | 21 | V2.5 / V2.6 的功能改动 |
| 源码新增（`lib/`） | 3 | `focus_section.dart`、`focus_entry.dart`、`keep_alive_page.dart` |
| 源码删除（`lib/`） | 3 | 三块合一后无人引用的旧组件 |
| 测试修改（`test/`） | 14 | 行为随需求改写 + 测试夹具 |
| 测试新增（`test/`） | 8 | V2.5 / V2.6 新行为用例 |
| 文档修改 | 8 | `README` / `PRD` / `pubspec` / 5 份 docs |
| 文档新增 | 32 | 2 份验收清单 + 4 份计划/说明 + 29 张截图 |
| **合计** | **90** | 43 改 + 44 增 + 3 删 |

### 明确排除的（不进提交）

| 项 | 原因 |
|---|---|
| `dist/*.apk`（53 MB） | 二进制不入库，`.gitignore` 已排除；清单与 SHA-256 在 `历史版本/README.md` |
| `历史版本/*.apk`（20 个） | 同上 |
| `build/`、`.dart_tool/`、`/android/build/`、`/android/.gradle/` | Flutter / Gradle 构建产物，`.gitignore` 已排除 |
| `C:/Users/Mensa/WorkBuddy/.../TaskFlow-v2.6.0-internal.apk` | 上一轮为方便下载复制到工作区外，不在本仓库内 |

> 核对结论：本次提交**不含任何 APK、构建产物或临时文件**；未跟踪文件里体积最大的是 305 KB 的截图 PNG。

---

## 二、源码修改（21）

| 文件 | 对应改动 |
|---|---|
| `lib/app/app_config.dart` | 版本 2.5.0+19 → 2.6.0+20 |
| `lib/design_system/components/ai_response_card.dart` | 移除优先级字段展示 |
| `lib/design_system/components/task_card.dart` | 移除分类/优先级标签；耗时行 |
| `lib/features/ai_assistant/mock/ai_mock_data.dart` | 演示文案跟进（去掉分类/优先级） |
| `lib/features/ai_assistant/presentation/ai_assistant_page.dart` | 同上 |
| `lib/features/calendar/data/demo_calendar_store.dart` | `moveEvent()` 写回；反推起点 clamp |
| `lib/features/calendar/presentation/calendar_page.dart` | 三视图共用 `_withHorizontalSwipe`；`_shiftDays`；`_switchView`；写回替代 `_moved` |
| `lib/features/calendar/presentation/widgets/time_grid.dart` | 长按拖动（抖动/缩放/连续拖/中断兜底） |
| `lib/features/calendar/presentation/widgets/timeline_board.dart` | 拖动层级 `_draggingId`；`ValueKey`；日视图日期头 |
| `lib/features/dashboard/mock/dashboard_mock_data.dart` | 三块合一的候选数据 |
| `lib/features/dashboard/presentation/dashboard_page.dart` | 概览重排（今日概览 / 重点与今日安排 / 快捷操作） |
| `lib/features/inbox/mock/inbox_mock_data.dart` | 种子消息跟进 |
| `lib/features/inbox/presentation/inbox_page.dart` | 详情只显示原文；状态行恒定 |
| `lib/features/quick_add/presentation/quick_add_fab.dart` | 耗时/备注透传 |
| `lib/features/quick_add/presentation/quick_add_sheet.dart` | 耗时改小时+分钟自定义；分类控件删除 |
| `lib/features/tasks/data/demo_task_store.dart` | 新增 `reschedule()` |
| `lib/features/tasks/presentation/task_detail_page.dart` | 耗时行；已无分类/优先级 |
| `lib/features/tasks/presentation/tasks_page.dart` | 分组/排序固定规则；分类筛选删除 |
| `lib/features/workbench/presentation/workbench_page.dart` | `PageView` + `KeepAlivePage` + 可见性跳转 |
| `lib/shared/models/inbox_message.dart` | `rawText` / `hasRawText` |
| `lib/shared/models/task_item.dart` | 优先级/分类降级为只存数据 |

### 源码新增（3）

| 文件 | 作用 |
|---|---|
| `lib/features/dashboard/presentation/widgets/focus_section.dart` | 「重点与今日安排」板块 |
| `lib/shared/models/focus_entry.dart` | 合并后的统一行模型 |
| `lib/features/workbench/presentation/widgets/keep_alive_page.dart` | PageView 子页保状态 |

### 源码删除（3）

| 文件 | 原因 |
|---|---|
| `lib/features/dashboard/presentation/widgets/highlight_rail.dart` | 并入 `focus_section` |
| `lib/features/dashboard/presentation/widgets/today_timeline.dart` | 并入 `focus_section` |
| `lib/shared/models/dashboard_highlight.dart` | 被 `focus_entry` 取代 |

---

## 三、测试（修改 14 / 新增 8）

### 修改

`dashboard_overview_test.dart`、`design_system_test.dart`、`features_interaction_test.dart`、
`home_to_detail_test.dart`、`inbox_archive_test.dart`、`inbox_convert_state_test.dart`、
`inbox_convert_test.dart`、`inbox_due_suggest_test.dart`、`message_origin_test.dart`、
`quick_add_test.dart`、`support/workbench_nav.dart`、`task_add_flow_test.dart`、
`task_edit_test.dart`、`time_and_sync_test.dart`

### 新增

| 文件 | 条数 | 覆盖 |
|---|---|---|
| `calendar_block_drag_test.dart` | 15 | 长按才拖 / 点击与滑动不改时间 / 写回冲突 / 减少动画 / 抖动 |
| `calendar_swipe_week_day_test.dart` | 19 | 周视图 3 / 日视图 6 / 三视图共用 / 不该触发 / 连续操作 |
| `calendar_swipe_month_test.dart` | — | 月视图切月（V2.5） |
| `workbench_swipe_test.dart` | — | 工作台 PageView（V2.5） |
| `dashboard_focus_test.dart` | — | 概览合并与勾选（V2.5） |
| `duration_custom_test.dart` | — | 耗时小时+分钟（V2.5） |
| `message_detail_raw_test.dart` | — | 详情只显示原文（V2.5） |
| `task_no_category_priority_test.dart` | — | 分类/优先级退场（V2.5） |

> 当前总量：**335 条全绿**（V2.5 前 264 → V2.5 后 301 → V2.6 后 335）。

---

## 四、文档（修改 8 / 新增 32）

### 修改

| 文件 | 改了什么 |
|---|---|
| `README.md` | 版本/APK/哈希/测试条数/截图数；新增「一、本版（V2.6）改了什么」；已知限制 12/13 |
| `PRD.md` | 新增周/日滑动与长按拖动两条口径；标注「考试二次确认」与实现差异 |
| `pubspec.yaml` | `version: 2.6.0+20` |
| `docs/component_guide.md` | 新增 §6.3 `TimeBlock` 手势契约 |
| `docs/design_decisions.md` | 决策 51–55（长按才拖 / 抖动参数 / 写回 / 三视图共用 / 切视图对齐月份） |
| `docs/development_log.md` | 第十九轮（V2.5）、第二十轮（V2.6） |
| `docs/test_report.md` | V2.6 验证记录（环境 / analyze / 335 条 / 构建 / 截图 / 未验证项） |
| `历史版本/README.md` | 二十个包；V2.6.0 行与哈希；`adb install` 指向 V2.6.0 |

### 新增

| 文件 | 作用 |
|---|---|
| `docs/acceptance_checklist_v2.5.md` | V2.5 验收对账 |
| `docs/acceptance_checklist_v2.6.md` | V2.6 验收对账（任务 1 的 17 条 + 任务 2 的 16 条） |
| `docs/v2.5_change_plan.md` | V2.5 改前方案与 4 处待拍板 |
| `docs/v2.7_change_plan.md` | 本次 V2.7 总行动清单 |
| `docs/baseline_v2.6_manifest.md` | 本文件 |
| `.workbuddy/memory/2026-11-18.md` | 项目记忆（V2.5→V2.6 要点与踩坑） |
| `docs/screenshots/28`–`46`（18 张） | V2.5 走查截图 |
| `docs/screenshots/47`–`56`（10 张） | V2.6 走查截图 |

> 截图共 29 张，约 5.6 MB。仓库里已有前 27 张同类截图，本次沿用同一约定。
> 如需缩小仓库体积，可在提交后把它们移出 Git（不影响代码），但那会让历史验收记录断档——我不建议。

---

## 五、提交前验证

| 项 | 结果 |
|---|---|
| `flutter analyze lib test` | No issues found |
| `./tools/test.sh` | 335 条全绿 |
| APK | `dist/TaskFlow-v2.6.0-internal.apk`，53,619,058 字节，SHA-256 `F738FD88…DEC2A38`，已归档 |
| 工作区之外 | 无构建产物误入暂存区 |

---

## 六、提交记录

- 基线提交：**`36c6a25`** —— `V2.5+V2.6：真机反馈七改 + 日历手势两项改造（V2.7 基线）`
- 标签：**`baseline-v2.6.0`**（附注标签，指向 `36c6a25`）
- 提交规模：91 files changed, 6,336 insertions(+), 1,133 deletions(-)
- 回滚方式：`git reset --hard 36c6a25`（B1 之前任何一步出问题都回到这里，V2.6 成果不受影响）
- 工作区状态：提交后 `git status --porcelain` 为空
