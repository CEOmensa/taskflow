# TaskFlow 项目三：批量操作交付记录（P3-2）

- 项目编号：TF-P03 / P3-2
- 版本：**V2.13.0（build 37）**
- 基线：`2.12.0+36` / commit `ae27bbb`
- 交付时间：2026-11-28
- 关联文档：`项目三差异清单.md`（P3-0 盘点）、`docs/architecture.md`

> 原则：本轮只做项目三批量操作与已确认的回收站 7 天口径变更。未修改项目一/项目二
> 的数据底座、SQLCipher / Keystore / 附件加密实现、既有详情页结构；未新增第四类安排；
> 未恢复优先级与额外分类界面。所有未验证事项在第九节如实记录。

---

## 1. 项目三差异清单

已单独提交为 `项目三差异清单.md`（P3-0）。结论摘要：
- 三类安排 CRUD / 完成 / 回收站 / 附件 / 详情 / 搜索筛选 / 三端同步 / 消息关联 /
  撤销 / write-through / 冲突保护——**全部已实现且测试覆盖充分，本轮未重写**；
- 批量选择 / 批量完成 / 批量删除——**本轮新增**；
- 差异 D1（回收站保留期）经产品确认：**清单侧从 30 天统一为 7 天**（与本轮批量删除口径一致）。

## 2. 修改文件列表

### 新增文件
| 文件 | 用途 |
|---|---|
| `test/batch_operations_test.dart` | 批量数据层契约测试（14 项） |
| `test/batch_selection_ui_test.dart` | 批量选择 UI 测试（10 项） |
| `项目三差异清单.md` | P3-0 现状盘点 |

### 修改文件
| 文件 | 改动 |
|---|---|
| `lib/shared/data/arrangement_store.dart` | 新增 `BatchResult`、`completeAll()`、`recycleAll()`、`repositoryBatchSave()`；更新保留期注释 |
| `lib/shared/models/arrangement.dart` | `recycleRetentionDays` 统一 7 天；更新来源枚举注释 |
| `lib/features/tasks/presentation/tasks_page.dart` | 清单页批量选择模式（入口、全选、逐选、批量完成/删除、操作条）；删除确认文案 7 天 |
| `lib/features/tasks/presentation/widgets/arrangement_card.dart` | 卡片选择态（复选框 / 描边 / 屏蔽点击与滑动）、长按入口、稳定测试锚点 |
| `lib/features/tasks/presentation/arrangement_detail_page.dart` | 删除确认文案 30 天 → 7 天 |
| `lib/features/recycle/presentation/recycle_bin_page.dart` | 回收站文案统一 7 天 |
| `lib/data/local/database_schema.dart` | v3 注释说明来源列用途（迁移逻辑未改） |
| `lib/data/local/migrations.dart` | v2→v3 注释说明（迁移逻辑未改） |
| `lib/app/app_config.dart` / `pubspec.yaml` | 版本 2.12.0+36 → 2.13.0+37 |
| `README.md` | 删除规则、批量操作说明、7 天口径 |
| `test/recycle_sync_delete_test.dart` | 保留期断言 30 天 → 7 天（随 D1 决策） |

> `PRD.md` 在会话开始时已是修改状态（历史遗留），本轮未触碰。

## 3. 批量操作交互说明

**进入批量模式**：清单页卡片长按，或点工具条的「批量选择」图标。进入后顶部显示
「已选择 N 项」，卡片变为复选框 + 品牌色描边，长按与普通点击都被接管为"切换选中"，
左右滑删除被禁用（不会误删，也不干扰工作台翻页）。

**选择**：逐项点卡片或复选框切换选中；「全选当前结果」只作用于当前搜索 / 筛选后
**可见**的记录，文案与行为一致，不会暗中选到被隐藏的数据。未选中任何项时，批量完成 /
删除按钮禁用。退出批量模式不改动任何数据。

**批量完成**：一次提交，已完成的安排保持原样不重复写入；成功后退出批量模式，
给出一条汇总提示（含跳过数量），不逐条弹提示。

**批量删除**：二次确认弹窗显示选中数量、说明进回收站与 7 天保留期。取消则数据不变、
保持选中态；确认后按既有删除语义成组进回收站（消息派生安排与原消息成对处理），
成功后退出批量模式。

**细节**：批量模式顶部工具条与普通浏览视觉明确区分；底部批量条避开 FAB 与底部导航，
列表底部留出空间保证末卡不被遮挡；支持深色 / 小屏 / 放大字体 / 长标题；
确认弹窗遵循系统「减少动画」设置。

## 4. 事务与失败处理策略

**写入边界**：批量完成 / 删除都走 `ArrangementStore` 的批量业务接口，在**一次**
`_run` 串行写入 + **一个** `DataTransaction` 里写 N 条记录 + N 条操作日志（删除再多一次
重排），提交成功才发布内存状态并 `notifyListeners()`。**没有循环调用单条 UI 动作**
（那样会产生 N 次通知和 N 个可中断点，做不到全成或全不成）。

**为什么无需新增事务接口**：仓储层已有 `runInTransaction(DataTransaction)`，
其 `saveArrangement / appendLog / reorder` 都在同一个 SQLite 事务内；`FailingArrangementRepository`
的测试事务在副本上执行、成功才合并，从仓储语义上保证失败整批回滚。

**失败表现**：写库失败抛 `LocalWriteException`，Store 的 `_items` 与数据库都不变，
页面显示「本地保存失败」，不显示「已完成 N 项 / 已删除 N 项」。没有"部分成功"的中间态，
因此也没有"部分成功列表 / 重试"UI——本轮采用**真事务、全有或全无**策略。

**重复点击**：Store 的 `_pending` 写锁 + 页面 `_batchBusy` 双重保护；id 去重保证同一 id
只写一次日志。

## 5. 测试清单与结果

新增 24 项批量测试，逐项对应指令第七节 20 项要求：

| 指令项 | 用例 | 文件 |
|---|---|---|
| 1 进入/退出批量模式 | 进入退出、退出不改数据 | batch_selection_ui_test |
| 2 逐选/取消/全选当前结果 | 逐项选择计数、全选按钮 | batch_selection_ui_test |
| 3 搜索/筛选下全选只作用当前结果 | 筛选态全选 | batch_selection_ui_test |
| 4 三类混选 | 批量删除三类混选 | batch_operations_test |
| 5 批量完成全部未完成 | 三类都完成 | batch_operations_test |
| 6 批量完成含已完成 | 幂等、跳过、二次调用 | batch_operations_test / ui |
| 7 批量删除确认 | 文案含数量与回收站 | batch_selection_ui_test |
| 8 批量删除取消 | 取消后数据不变 | batch_selection_ui_test |
| 9 删除后进回收站 | 三类进站、数据源同步 | batch_operations_test |
| 10 消息派生删除关联状态 | 原文/来源/时间不变、成对进站 | batch_operations_test |
| 11 手动/考试/个人删除 | 三类各自删除 | batch_operations_test |
| 12 附件与清理规则 | 既有 `recycle_attachment_safety_test` 等守护（未改） | 既有测试 |
| 13 数据库写入失败 | 完成/删除失败整体回滚 | batch_operations_test |
| 14 中途/部分失败 | 不存在 id + 失败 → 全回滚 | batch_operations_test |
| 15 重复点击不重复写 | id 去重、UI 连点锁 | batch_operations_test / ui |
| 16 页面关闭后写入仍正确 | write-through（既有契约测试守护） | 既有测试 |
| 17 清单/概览/日历同步 | 统一数据源断言 | batch_operations_test |
| 18 重启后结果保留 | 重新 load 后完成态保留 | batch_operations_test |
| 19 深色/小屏/大字/长标题 | 小屏长标题、深色模式 | batch_selection_ui_test |
| 20 原消息正文/来源/时间不变 | 消息派生删除断言 | batch_operations_test |

- 采用真事务策略，已补充事务回滚测试（见 13、14）。
- **最终全量 `flutter test`（FAB 修复后）：822 项全部通过**（含本轮新增 24 项）。

## 6. 模拟器走查记录

- 环境：`emulator-5554`，Android 14，1080×2400，已装内部测试 APK（v2.13.0 / build 37）。
- 走查 1（首屏）：清单页正常，顶部计数、今日进度、搜索/选择入口、三类卡片、
  筛选 chips、底部导航、FAB 全部就位，无溢出。
- 走查 2（进入批量）：长按卡片进入批量模式，顶部变为「✕ 已选择 0 项 / 全选当前结果」，
  卡片变复选框，底部出现批量完成 / 删除（禁用态）。
- 走查 3（逐选）：选中一张卡后顶部变「已选择 1 项」，复选框变蓝勾，
  批量完成变蓝、批量删除变红（启用）。
- 走查 4（删除确认）：弹窗显示「删除选中的 1 项安排？」、7 天保留期说明、
  取消与「删除 1 项」按钮；点取消后数据与选中态均不变。
- 走查 5（全选）：点「全选当前结果」后变「已选择 25 项 / 取消全选」，可见卡片全选中。
- **走查发现的问题（已修复）**：首批 APK 上 FAB 与批量操作条重叠。已改为
  「清单页进入批量模式时隐藏 FAB」，并加 `batch_selection_ui_test` 之外的
  `workbench_swipe_test` 回归（16 项通过）；修复后重新构建并复测。
- 修复后复测：批量模式下 FAB 已隐藏、批量条完整；退出批量模式后 FAB 恢复、
  界面回到普通浏览。截图见 `docs/screenshots/project3_step1_launch.png`、
  `project3_step2c.png`、`project3_step3_selected.png`、`project3_step4_confirm.png`、
  `project3_step5_selectall.png`、`project3_final_fabcheck.png`、`project3_final_fabrestore.png`。
- 说明：走查为人工点击 + 截图核对；未 automating 完整手势回归（见未验证事项）。

## 7. 未验证事项与已知限制

- **真机未验证**：仅在 Android 14 模拟器走查，未在真机（尤其低内存、不同 DPI /
  系统字体缩放、深色模式系统级开关）实测。
- **低内存 / 断电未验证**：write-through 契约与崩溃安全有单元测试守护
  （`write_through_contract_test.dart`），但未在真机做 `am force-stop` / 断电复现。
- **系统级无障碍**：减少动画 / 放大字体的系统开关只在 widget 测试里用尺寸与
  `MediaQuery` 模拟，未在真机系统设置下走查。
- **批量撤销**：按项目三确认（D2）不提供，删错走回收站恢复；这是产品决定，不是遗漏。
- **附件验证**：批量删除复用既有删除语义，附件的 `orphaned_at` 清理由既有
  `recycle_attachment_safety_test` 守护；本轮未新增专门的"批量删除附件"E2E 用例。
- 采用真事务（全有或全无）策略，无"部分成功"中间态，因此无逐条重试 UI；
  这是经确认的实现选择，不是未完成功能。

## 8. flutter analyze 结果

`flutter analyze lib test` → **No issues found!**

## 9. 内部测试 APK

| 项 | 值 |
|---|---|
| 版本 | `2.13.0`（versionCode `37`） |
| 提交号 | `15cff8582489e39fd00c16b13563be79ccf1aafa`（短号 `15cff85`） |
| 文件名 | `dist/TaskFlow-v2.13.0-internal.apk` |
| 文件大小 | `71,328,693` 字节（约 68.0 MB） |
| SHA-256 | `41370d13d62b9b8d869154b979fd30e32ae4abc2a0ea6a7503535a81dc76cd22` |
| 签名 | debug 证书（内部测试，不可用于发布；与历史 v2.x 内部包一致） |

APK 由 `flutter build apk --release --android-project-arg allowDebugSigning=true`
产出（等价于 `tools/build_apk.sh --internal`）。提交号为本轮两个 commit 的第二个
（含 FAB 修复），APK 内容与该提交一致。
