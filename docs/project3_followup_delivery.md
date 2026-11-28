# 项目三补验交付记录（V2.14.0）

## 1. 交付范围与版本

- 版本：`2.14.0`（versionCode `38`）
- 代码提交：`ac467626359280e59b61e234ab7d718616145189`（`ac46762`）
- 过渡方案文档提交：`39e1aca`
- 内部测试 APK：`dist/TaskFlow-v2.14.0-internal.apk`
- 大小：`71,328,693` 字节
- SHA-256：`6164dc2a6bec2d152c6673b7a8a009110924038507fc28b55b9457a635a988e2`
- 本轮只做项目三补验；没有进入项目四、五、八。

## 2. 旧数据过渡策略

策略全文见 `docs/project3_recycle_transition_plan.md`。实际落库规则：

| 类别 | 判定 | 策略 | 自动清理 |
|---|---|---|---|
| 新删除项 | V2.14 起清单/详情/批量删除或消息页删除 | `current7` | 7 天 |
| v3 已标来源项 | `recycle_source IN ('checklist','message')` | `current7` | 7 天 |
| 旧清单回收项 | `legacy` + 回收中 + 安排已删 + 有删除时间 | `legacyChecklist30` | **原 30 天**，按原 `deletedAt` |
| 旧消息回收项 | `legacy` + 回收中 + 安排未删 + 有删除时间 | `legacyMessage7` | 7 天 |
| 来源不明历史项 | 以上条件都不满足 | `unknown` | **不自动清理** |

实现要点：

- schema `3 → 4`，新增 `arrangements.recycle_policy` 及索引；不改 `deleted_at`，
  不重写原文、来源字段、接收时间、附件行或日志。
- 迁移在 sqflite `onUpgrade` 事务内；注入 v4 中途失败后整版回滚到 v3，
  原数据、索引与 sidecar 均保持升级前状态，升级前备份仍在。
- 启动清理改为按每条记录的策略取期限，并在附件对账之前显式 `await`，
  消除“清理还没写孤儿痕迹、密文先被扫掉”的竞态。
- 回收站界面说明与卡片同步显示三类口径：新项 7 天 / 旧清单 30 天 /
  来源不明不自动清理。

## 3. 批量选择与筛选

采用方案：**搜索或筛选变化时立即清除不再显示的选中项**。

- 批量工具条新增搜索入口；搜索、筛选切换、清除筛选条件都会调用
  `_pruneSelectionToVisible()`。
- 全选/取消全选只作用于 `_visibleItems`；因为隐藏选中项已被清除，
  批量操作范围永远等于用户当前能看到的结果。
- Store 数据变更时也会重新裁剪，避免单条完成/删除后留下不可见选中项。
- 失败后保留选中态、不退出批量模式，便于重试；成功后退出并给一条汇总提示。

## 4. 事务与失败策略

继续使用真事务、全有或全无，不实现部分成功 UI：

- `ArrangementStore.completeAll/recycleAll` 在一个 `DataTransaction` 中写
  N 条安排 + N 条日志 + 一次重排。
- 用包装真实 SQLite 事务的仓储注入失败：第一条已写进事务后，第二条记录
  或第一条日志抛错；实测安排、日志、排序全部回滚，内存未被发布。
- 界面失败时只提示“本地保存失败”，不出现“已完成 N 项”等成功文案；
  失败后记录原状态与选中态保留。

## 5. 测试清单与结果

- 相关测试集（10 个文件）：**106 项全部通过**。
- 最终全量 `flutter test --concurrency=2 --reporter compact`：
  **831 项全部通过**（`All tests passed!`）。
- `flutter analyze lib test`：`No issues found!`

本轮新增/补强的测试证据：

| 验证项 | 测试文件 |
|---|---|
| 旧清单回收项 6/8/29/30 天、消息 7 天、legacy、升级前后清理 | `test/recycle_policy_migration_test.dart` |
| v4 迁移中途失败回滚到 v3，原数据不损坏 | `test/recycle_policy_migration_test.dart` |
| v2→v4 旧清单项按 30 天策略 | `test/db_migration_test.dart` |
| 筛选/搜索切换清除隐藏选中项、全选/取消全选后实际操作 | `test/batch_selection_ui_test.dart` |
| 真 SQLite 事务第二条/日志失败，全回滚、无成功提示 | `test/batch_transaction_failure_test.dart` |
| 批量删除带图片手动安排 + 消息派生安排，恢复与附件清理 | `test/recycle_attachment_safety_test.dart` |
| 既有 7 天/回收站/消息关联/写入失败/write-through 回归 | 既有测试集 |

## 6. 模拟器走查

环境：`emulator-5554`，Android 14，1080×2400；只使用模拟器演示数据，
没有在含真实重要数据的设备上覆盖安装。

| 步骤 | 结果 | 证据 |
|---|---|---|
| 安装 v2.14.0 APK 并启动 | 清单页正常，共 25 项 | `docs/screenshots/v214_step1_launch.png` |
| 长按卡片进入批量模式 | 顶部“已选择 0 项”，FAB 隐藏，按钮禁用 | `v214_step2_batchmode.png` |
| 勾选一项 | 顶部“已选择 1 项”，两个批量按钮启用 | `v214_step3_selected.png` |
| 批量完成 | 退出批量模式，提示“已完成 1 项 · 已保存到本机”，条数减 1 | `v214_step4_batch_complete.png` |
| 再次批量删除 | 二次确认显示“删除选中的 1 项安排？”与 7 天说明 | `v214_step5_delete_confirm.png` |
| 确认删除 | 退出批量模式，提示“已将 1 项移入回收站”，条数减至 24 | `v214_step6_deleted.png` |
| 重启后进入回收站 | 条目仍在，顶部说明显示新 7 天/旧清单 30 天/历史不明不清 | `v214_step7_restart_profile.png`、`v214_step9_recycle.png` |
| 回收站恢复到清单 | 提示“已恢复到清单：沿用原来的安排，没有新建第二条”，回收站变空 | `v214_step10_recycle_detail.png`、`v214_step11_restored.png` |
| 再次重启 | 清单恢复为 25 项，完成的安排状态保留 | `v214_step12_final_restart.png` |

## 7. 未验证事项与已知限制

- **模拟器内未注入写库故障**，所以“失败提示”的界面表现只由自动化测试
  （`batch_transaction_failure_test.dart`、`write_failure_ui_test.dart`）覆盖，
  没有在模拟器上人工制造磁盘失败再截图。
- 物理真机、低内存、断电/强杀、SQLCipher 密钥异常未在本轮验证。
- 旧版升级验证是在测试中用真实 SQLite 库回退到 v3 形状后走 `onUpgrade`，
  没有拿真实用户旧库做覆盖安装；按用户要求，未在有重要数据的设备上覆盖安装。
- 部分成功/逐条重试 UI 没有实现，因为采用真事务全有或全无策略；
  失败时用户重新选择后再操作即可。

## 8. 修改文件摘要

- 数据层：`database_schema.dart`、`migrations.dart`、`app_database.dart`、
  `arrangement_mapper.dart`、`arrangement.dart`、`arrangement_store.dart`
- 界面：`tasks_page.dart`、`recycle_bin_page.dart`、`recycle_card.dart`、
  `app_bootstrap.dart`
- 文档：`README.md`、本文件、过渡方案文档
- 测试：`recycle_policy_migration_test.dart`（新）、
  `batch_transaction_failure_test.dart`（新）、
  `batch_selection_ui_test.dart`、`db_migration_test.dart`、
  `recycle_attachment_safety_test.dart`
- 版本：`app_config.dart`、`pubspec.yaml` → `2.14.0+38`
