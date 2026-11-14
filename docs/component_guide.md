# TaskFlow 通用组件使用说明

> 全部组件位于 `lib/design_system/components/`，**不依赖任何页面、不读写数据库**。
> 改组件样式 → 用它的所有页面同时生效；改 `colors.dart` → 所有组件同时生效。

---

## 一、组件清单

| 组件 | 文件 | 职责 | 关键参数 |
|---|---|---|---|
| `AppScaffold` | `app_scaffold.dart` | 主页面统一骨架（非 Scaffold） | `title, subtitle, trailing, body, showHeader` |
| `AppBottomNavigation` | `bottom_navigation.dart` | 全 App 唯一底部导航 | `currentIndex, onTap` |
| `AppCard` | `app_card.dart` | 通用卡片容器 | `child, onTap, padding, backgroundColor` |
| `PrimaryButton` | `app_buttons.dart` | 品牌色主按钮 | `label, onPressed, icon, expand, dangerous` |
| `SecondaryButton` | `app_buttons.dart` | 描边次按钮 | 同上 |
| `AppTextField` | `app_text_field.dart` | 统一输入框 | `controller, hintText, validator, maxLines, suffix` |
| `AppFilterChip` | `filter_chip.dart` | 筛选标签 | `label, selected, onTap, count` |
| `SectionHeader` | `section_header.dart` | 模块标题 | `title, subtitle, actionLabel, onAction` |
| `StatusTag` | `status_tag.dart` | 状态/分类/优先级标签 | `label, tone(StatusTone), icon, compact` |
| `TaskCard` | `task_card.dart` | 任务卡片 | `task, now, onTap, onToggle` |
| `EventCard` | `event_card.dart` | 日历事件卡片 | `event, onTap, showDate` |
| `EmptyState` | `state_views.dart` | 空数据状态 | `title, message, icon, actionLabel, onAction` |
| `LoadingView` | `state_views.dart` | 加载状态 | `message` |
| `ErrorView` | `state_views.dart` | 错误状态 | `message, onRetry` |
| `AppStateView` | `app_state_view.dart` | 四态统一容器 | `state(AppViewState), child, 各状态配置` |
| `ConfirmDialog` | `confirm_dialog.dart` | 操作确认弹窗 | 静态 `show()`，返回 `Future<bool?>` |
| `AppBottomSheet` | `app_bottom_sheet.dart` | 底部弹出面板 | 静态 `show()`，键盘自适应 |
| `PlaceholderPage` | `placeholder_page.dart` | 后续功能占位页 | `title, description, icon` |
| `AppFeedback` | `app_feedback.dart` | 统一 SnackBar / 删除确认 | `comingSoon, demoOnly, message, confirmDelete` |

---

## 二、典型用法

### 2.1 页面骨架

```dart
return AppScaffold(
  title: '任务',
  subtitle: '共 9 项 · 演示数据',
  trailing: _newTaskButton(context, palette),
  body: ListView(
    padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
    children: <Widget>[ /* ... */ ],
  ),
);
```

> 注意：`AppScaffold` 本身**不是 Scaffold**。主页面由 `AppShell` 提供唯一的 Scaffold
> 与底部导航；子页面（详情/表单/设置）自己用普通 `Scaffold`。

### 2.2 卡片与按钮

```dart
AppCard(
  onTap: () => Navigator.of(context).pushNamed(AppRoutes.taskDetail),
  child: Text('任务名称', style: AppTypography.cardTitle(context)),
);

PrimaryButton(label: '创建任务', icon: Icons.add_task_rounded, onPressed: _submit);
SecondaryButton(label: '取消', onPressed: () => Navigator.of(context).pop());
```

### 2.3 输入框与筛选

```dart
AppTextField(
  controller: _searchController,
  hintText: '搜索任务名称或分类',
  prefixIcon: Icons.search_rounded,
  onChanged: (String value) => setState(() => _query = value),
);

AppFilterChip(
  label: '已完成',
  selected: _filter == TaskFilter.completed,
  onTap: () => setState(() => _filter = TaskFilter.completed),
);
```

### 2.4 状态标签

```dart
StatusTag(label: '已逾期', tone: StatusTone.danger, compact: true);
StatusTag(label: task.categoryLabel, tone: StatusTone.brand, compact: true);
```

> 业务枚举 → 色调的映射写在页面或业务组件里（如 `TaskCard._statusStyle()`），
> `StatusTag` 本身只认识 `StatusTone`，不认识"任务"或"消息"。

### 2.5 弹窗与确认

```dart
// 底部面板（自动处理键盘遮挡）
AppBottomSheet.show<void>(
  context,
  title: '高等数学',
  subtitle: '11月14日 周六 · 课程',
  child: Column(children: <Widget>[ /* 详情内容 */ ]),
);

// 删除确认
final bool? ok = await AppFeedback.confirmDelete(
  context, title: '任务', message: '删除后不可恢复，请确认是否继续。',
);
if (ok == true) { /* 后续项目在这里执行真实删除 */ }
```

### 2.6 统一状态容器

```dart
AppStateView(
  state: visible.isEmpty ? AppViewState.empty : AppViewState.normal,
  emptyTitle: '没有符合条件的任务',
  emptyMessage: '换个筛选条件，或清除搜索内容',
  emptyActionLabel: '清除筛选',
  onEmptyAction: _reset,
  child: Column(children: taskCards),
);
```

### 2.7 统一反馈

```dart
AppFeedback.comingSoon(context, feature: 'AI 助手'); // "AI 助手：该功能将在后续版本开放"
AppFeedback.demoOnly(context);                      // "当前为界面演示，尚未接入本地数据库…"
AppFeedback.message(context, '自定义提示');
```

---

## 三、组件复用矩阵（验证通用性）

| 组件 | 首页 | 日历 | 收集箱 | 任务 | 我的 | 子页面 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|
| `AppScaffold` | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ 关于页 |
| `AppCard` | ✅ | ✅ | ✅ | — | ✅ | ✅ |
| `SectionHeader` | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `StatusTag` | ✅ | ✅ | ✅ | ✅ | — | ✅ |
| `EmptyState` | — | ✅ | ✅ | ✅ | — | ✅ |
| `AppTextField` | — | — | ✅ | ✅ | — | ✅ 两个表单 |
| `AppFilterChip` | — | — | ✅ | ✅ | — | ✅ 两个表单 |
| `PrimaryButton` | — | — | ✅ | ✅ | — | ✅ |
| `SecondaryButton` | — | — | ✅ | — | — | ✅ |
| `AppBottomSheet` | — | ✅ | ✅ | — | — | — |
| `ConfirmDialog` | — | — | — | — | — | ✅ 任务详情 |
| `AppStateView` | — | — | — | ✅ | — | ✅ 任务详情 |
| `TaskCard` | — | — | — | ✅ | — | — |
| `EventCard` | — | ✅ | — | — | — | — |
| `AppFeedback` | ✅ | — | ✅ | ✅ | — | ✅ |

**跨页面复用验证**：`AppCard / SectionHeader / StatusTag / AppTextField / AppFilterChip /
AppBottomSheet / EmptyState / PrimaryButton` 等都在 **≥3 个页面**使用。
修改 `colors.dart` 的 `brand` 或 `AppRadius.card`，上述页面与组件会一起变化。

`TaskCard` 与 `EventCard` 是业务型组件，只用于对应页面；但两者内部都复用
`AppCard + StatusTag`，因此依然受设计系统统一控制。首页"重要事项"用私有
`HighlightList` 而不是 `TaskCard`，因为两者的信息结构不同（前者是紧凑提醒条），
强行复用反而会损害信息层次。

---

## 四、组件开发约定

1. 构造函数必须有 `super.key`。
2. 颜色一律 `context.palette.*`，字样式一律 `AppTypography.*`，尺寸一律 `AppSpacing.*` / `AppRadius.*`。
3. 不 `import` 任何 `features/**`；只依赖 `shared/models` 与 `design_system`。
4. 只接收数据与回调，不执行副作用（不写库、不发请求、不弹路由）。
5. 提供合理默认值，可选参数用 `?` + `??` 兜底。
6. 长文本必须 `maxLines` + `TextOverflow.ellipsis`，容器用 `Expanded` / `Flexible` / `Wrap`。
7. 交互元素加 `Semantics`（按钮、选中态），便于无障碍与自动化测试。
8. 新组件登记到本文件，并在 `test/design_system_test.dart` 补一个渲染/点击用例。
