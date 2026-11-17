import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_search_field.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/components/task_card.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/task_item.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../data/demo_task_store.dart';

/// 任务筛选维度。
enum TaskFilter {
  all('全部'),
  today('今日'),
  pending('待完成'),
  completed('已完成'),
  overdue('已逾期');

  const TaskFilter(this.label);

  final String label;
}

/// 任务列表的四个分组，顺序即渲染顺序。
///
/// 抽成枚举是为了让「勾选后卡片原来在哪一组」这件事能被记录下来：
/// 卡片收起的那几百毫秒里，它必须还待在**原分组**里，否则用户看到的是
/// 「点了一下就跳到底部」，而不是「这件事完成了」。
enum _TaskGroup {
  overdue,
  today,
  soon,
  future,
  noDue,
  completed;

  /// 组头文字。
  ///
  /// 拆成五组（原先是「接下来」一组）是验收清单 4.3 的明确要求：
  /// 「已逾期 / 今日 / 即将到期 / 未来 / 无截止时间」。
  /// 原来的「接下来」把「明天交」和「下个月再看」放在一起，
  /// 用户扫一遍分不出哪件事真的急。
  String get label => switch (this) {
        _TaskGroup.overdue => '已逾期',
        _TaskGroup.today => '今天',
        _TaskGroup.soon => '即将到期（3 天内）',
        _TaskGroup.future => '未来',
        _TaskGroup.noDue => '无截止时间',
        _TaskGroup.completed => '已完成',
      };
}

/// 列表排序方式。
///
/// 分组是「先按紧急程度分堆」，排序是「堆内怎么排」——两件事。
/// 默认按截止时间：用户打开任务页最常问的是「下一步做什么」。
enum TaskSort {
  due('按截止时间'),
  priority('按优先级');

  const TaskSort(this.label);

  final String label;
}

/// 任务页。
///
/// 项目一不接入真实任务数据库，但以下交互是**真的**：
/// - 搜索：只筛选，不创建任何东西；
/// - 快速添加：写入共享演示数据源，首页会同步看到；
/// - 勾选：真正改变内存中的完成状态，并走「原地确认 → 收起 → 归入已完成」三段动效；
/// - 左滑：滑到触发位弹确认，确认后从列表移除，3 秒内可撤销。
///
/// 数据来自 [DemoTaskStore]（全应用唯一一份演示任务），
/// 因此首页的「今日待办」和概览统计会跟着一起变。
class TasksPage extends StatefulWidget {
  const TasksPage({super.key, this.embedded = false});

  /// 是否作为工作台的内部 Tab 展示。
  ///
  /// 为 true 时隐藏自己的大标题（顶部已有胶囊 Tab），改成一行紧凑工具条，
  /// SafeArea 也交给工作台统一处理。
  final bool embedded;

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage>
    with TodayAwareMixin<TasksPage>, TickerProviderStateMixin {
  final DemoTaskStore _store = DemoTaskStore.instance;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _quickAddController = TextEditingController();
  final FocusNode _quickAddFocus = FocusNode();

  String _query = '';
  TaskFilter _filter = TaskFilter.all;
  TaskSort _sort = TaskSort.due;
  TaskCategory? _category;
  bool _searching = false;

  /// 勾选后「原地停留」的卡片。key 是任务 id。
  ///
  /// 为什么要有这个东西：勾选会立刻改数据源，而分组是从数据源算出来的，
  /// 于是卡片会在**同一帧**里跳到「已完成」——用户根本来不及看见自己点中了。
  /// 这里把刚被勾选的卡片暂时留在原分组里（数据已经改了，只是渲染位置还留在
  /// 原处），等停留时间过去、收起动画播完，再从这张表里删掉，让它自然落到
  /// 新分组。数据与视图因此可以「先改数据，后动视图」。
  final Map<String, _HeldCompletion> _held = <String, _HeldCompletion>{};

  /// 刚刚落进新分组的卡片，给它 200ms 的淡入 + 高度展开，避免凭空出现。
  final Map<String, AnimationController> _entering =
      <String, AnimationController>{};

  /// 原位停留时长：勾选圆环自己弹一下是 200ms，再留 400ms 让人看清
  /// 删除线与「已完成」标签。
  static const Duration _holdDuration = Duration(milliseconds: 600);

  /// 收起（高度压到 0 + 淡出）时长。短一点，避免连续勾选时列表一直「抖」。
  static const Duration _collapseDuration = Duration(milliseconds: 240);

  /// 落进新分组时的展开时长。
  static const Duration _entranceDuration = Duration(milliseconds: 200);

  List<TaskItem> get _tasks => _store.items;

  @override
  void initState() {
    super.initState();
    // 首页/其他页面改了演示数据时，这里也要跟着重建。
    _store.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    for (final _HeldCompletion entry in _held.values) {
      entry.timer?.cancel();
      entry.collapse.dispose();
    }
    _held.clear();
    for (final AnimationController controller in _entering.values) {
      controller.dispose();
    }
    _entering.clear();
    _searchController.dispose();
    _quickAddController.dispose();
    _quickAddFocus.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) {
      return;
    }
    _reconcileHeld();
    setState(() {});
  }

  /// 数据源被别处改动（详情页勾选、删除、撤销）时，把对不上的「停留卡片」丢掉。
  ///
  /// 不清理会怎样：详情页把已经勾过的任务改回未完成，列表里那张停留卡还停在
  /// 「已完成」样式上，几百毫秒后才收起来——中间这段时间界面在说假话。
  void _reconcileHeld() {
    if (_held.isEmpty) {
      return;
    }
    final List<String> stale = <String>[];
    _held.forEach((String id, _HeldCompletion entry) {
      final TaskItem? current = _store.byId(id);
      if (current == null || current.isCompleted != entry.task.isCompleted) {
        stale.add(id);
      }
    });
    for (final String id in stale) {
      final _HeldCompletion? entry = _held.remove(id);
      if (entry == null) {
        continue;
      }
      entry.timer?.cancel();
      _disposeAfterFrame(entry.collapse);
    }
  }

  /// 控制器可能还被树上的 [SizeTransition] 引用着，等这一帧画完再释放。
  void _disposeAfterFrame(AnimationController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  bool _matches(TaskItem task) {
    if (_category != null && task.category != _category) {
      return false;
    }
    final TaskStatus status = task.status(now);
    switch (_filter) {
      case TaskFilter.all:
        break;
      case TaskFilter.today:
        if (!task.isToday(now) || status == TaskStatus.completed) {
          return false;
        }
      case TaskFilter.pending:
        if (status != TaskStatus.pending) {
          return false;
        }
      case TaskFilter.completed:
        if (status != TaskStatus.completed) {
          return false;
        }
      case TaskFilter.overdue:
        if (status != TaskStatus.overdue) {
          return false;
        }
    }
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    return '${task.title} ${task.categoryLabel} ${task.note}'
        .toLowerCase()
        .contains(q);
  }

  void _openDetail(TaskItem task) {
    Navigator.of(context).pushNamed(
      AppRoutes.taskDetail,
      arguments: TaskDetailArgs(task: task),
    );
  }

  /// 快速添加：只在内存里加一条演示任务，不写数据库。
  ///
  /// **不设置截止时间**：用户只输入了名称，我们没有任何理由替他编一个
  /// 「一小时后」出来。这类任务会显示「未设置截止时间」，
  /// 也不会被判成逾期（见 [TaskItem.dueAt] 的说明）。
  void _quickAdd() {
    final String text = _quickAddController.text.trim();
    if (text.isEmpty) {
      // 空输入不创建任何东西，只提示一次，避免“点了没反应”。
      AppFeedback.message(context, '先输入任务名称再添加');
      return;
    }
    final TaskItem task = TaskItem(
      id: 'demo-${AppClock.now().microsecondsSinceEpoch}',
      title: text,
      // dueAt 留空 = 未设置截止时间。
      priority: TaskPriority.medium,
      category: _category ?? TaskCategory.personal,
      // 备注留空：这是「只填名称」的快捷路径，不塞系统文案占着备注位。
      note: '',
    );
    _store.add(task);
    // 新任务加进来后若当前筛选/搜索看不到它，就一起清掉，
    // 保证「加了却看不见」这种事不会发生。
    if (!_matches(task)) {
      setState(() {
        _filter = TaskFilter.all;
        _category = null;
        _query = '';
        _searchController.clear();
      });
    }
    _quickAddController.clear();
    _quickAddFocus.unfocus();
    AppFeedback.message(
      context,
      '已添加「$text」· 未设截止时间 · 退出后不保存',
    );
  }

  /// 「添加任务」：打开全局统一快速添加面板，并带上输入栏里已经写好的名称。
  ///
  /// 为什么复用 [openQuickAdd] 而不是另写一套表单：面板里已经有分类 / 截止 /
  /// 优先级 / 耗时 / 备注，另建一套必然长出两套不一致的行为
  /// ——比如一处「只选日期 = 全天」，另一处补成 00:00。
  ///
  /// **取消时不清理输入栏**：用户写了名字、点开详细设置、发现要填的东西太多
  /// 想退回快捷路径，那句话必须还在原处。
  Future<void> _openDetailedAdd() async {
    final String draft = _quickAddController.text.trim();
    _quickAddFocus.unfocus();
    final bool saved = await openQuickAdd(
      context,
      initialTitle: draft,
      sheetTitle: '添加任务',
      // 从「添加任务」进来就不问「这是任务吗」：省掉一行，主按钮回到首屏。
      showKindSelector: false,
    );
    if (!mounted || !saved) {
      return;
    }
    // 面板里已经把这条任务写进共享数据源；这里只负责清空草稿、
    // 并把可能挡住新任务的筛选条件撤掉（否则用户会以为没加成功）。
    _quickAddController.clear();
    setState(() {
      _filter = TaskFilter.all;
      _category = null;
      _query = '';
      _searchController.clear();
    });
  }

  /// 勾选 / 取消勾选：数据立即改，视图晚一步动。
  ///
  /// 三段节奏：
  /// 1. 0ms：圆环弹一下（[TaskCard] 内部 200ms），卡片**留在原位**换成已完成样式；
  /// 2. 600ms：高度压到 0 + 淡出，后面的卡片自然往上补位；
  /// 3. 840ms：落到「已完成」分组，200ms 展开淡入。
  ///
  /// 全程不碰滚动位置：用户在哪就在哪，不把他拽到列表底部。
  void _toggle(TaskItem task) {
    final _HeldCompletion? held = _held[task.id];
    if (held != null) {
      // 停留期内再点一次 = 反悔，等同撤销；收起动画已经开始就忽略，
      // 避免半张卡片突然弹回来。
      if (held.timer != null) {
        _cancelHeld(task.id, revert: true);
      }
      return;
    }

    final bool toCompleted = !task.isCompleted;
    // 记下切换前的落点，稍后把卡片放回同一位置。
    final List<TaskItem> before = _tasks.where(_matches).toList(growable: false);
    final _Anchor? anchor = _anchorOf(before, task.id);

    if (context.reduceMotion || anchor == null) {
      // 系统开了「减少动画」：跳过位移动效，但完成状态与文字反馈一样不少。
      _store.toggle(task.id);
      _showToggleSnack(task, toCompleted);
      return;
    }

    final AnimationController collapse = AnimationController(
      vsync: this,
      duration: _collapseDuration,
    );
    final _HeldCompletion entry = _HeldCompletion(
      // 用**切换后**的快照画卡片：停留期间它必须已经显示删除线与「已完成」。
      task: task.copyWith(isCompleted: toCompleted),
      group: anchor.group,
      index: anchor.index,
      nextId: anchor.nextId,
      collapse: collapse,
    );

    setState(() => _held[task.id] = entry);
    _store.toggle(task.id);
    _showToggleSnack(task, toCompleted);

    entry.timer = Timer(_holdDuration, () {
      if (!mounted || !identical(_held[task.id], entry)) {
        return;
      }
      // 停留结束：从这里开始才允许「反悔按钮」失效，收起是不可逆的一小段。
      entry.timer = null;
      entry.collapse.forward().whenComplete(() {
        if (!mounted || !identical(_held[task.id], entry)) {
          return;
        }
        // 收起完成 → 交给新分组，并给它一段展开动画。
        final AnimationController entrance = AnimationController(
          vsync: this,
          duration: _entranceDuration,
        );
        setState(() {
          _held.remove(task.id);
          _entering[task.id] = entrance;
        });
        entrance.forward().whenComplete(() {
          if (!mounted) {
            return;
          }
          setState(() => _entering.remove(task.id));
          _disposeAfterFrame(entrance);
        });
        _disposeAfterFrame(collapse);
      });
    });
  }

  /// 撤销：把停留中的卡片直接取消，或把已经落进「已完成」的任务翻回去。
  void _undoToggle(TaskItem task) {
    if (_held.containsKey(task.id)) {
      // 还没走完动画：撤掉停留卡片 + 回滚数据，卡片原地复活，视觉上不跳。
      _cancelHeld(task.id, revert: true);
    } else {
      _store.toggle(task.id);
      AppFeedback.message(context, '已撤销 · 回到原来的分组');
    }
  }

  /// 取消一张停留卡片。[revert] 为 true 时同时把完成状态翻回去。
  void _cancelHeld(String id, {required bool revert}) {
    final _HeldCompletion? entry = _held.remove(id);
    if (entry == null) {
      return;
    }
    entry.timer?.cancel();
    setState(() {});
    _disposeAfterFrame(entry.collapse);
    if (revert) {
      _store.toggle(id);
      AppFeedback.message(context, '已恢复为待完成');
    }
  }

  /// 勾选反馈：短句 + 4 秒内可撤销。
  void _showToggleSnack(TaskItem task, bool completed) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(completed ? '任务已完成' : '已恢复为待完成'),
        // 4 秒：够看清、够点「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 4),
        // ⚠️ 与删除撤销同一条坑：带 action 的 SnackBar 默认 `persist = true`，
        // 不显式关掉，duration 会被静默忽略，提示条永远挂在那儿。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _undoToggle(task),
        ),
      ),
    );
  }

  /// 左滑到触发位的二次确认。
  ///
  /// 返回 false 的三种情况都算取消：点「取消」、系统返回键、点弹窗外部。
  /// 卡片由 [SwipeConfirmCard] 负责平滑滑回原位，这里只回答"删不删"。
  ///
  /// 文案按「任务」起草，不套用收集箱的「这条消息」——同一个动作在不同对象上
  /// 说错名词比不说更让人困惑。
  Future<bool> _confirmDelete(TaskItem task) async {
    final bool? confirmed = await ConfirmDialog.show(
      context,
      title: '删除这条任务？',
      message: '删除后将从任务列表移除。',
      footnote: '演示数据：只从当前列表移除，不会写入真实数据库。',
      confirmLabel: '删除',
      cancelLabel: '取消',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
    return confirmed ?? false;
  }

  /// 确认之后的真正删除：可撤销。
  void _dismiss(TaskItem task) {
    final int index = _store.removeById(task.id);
    if (index < 0) {
      return;
    }
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text('已删除「${task.title}」'),
        // 3 秒：够看清、够点上「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 3),
        // ⚠️ 必须显式写 false：这个 Flutter 版本里 `SnackBar.persist`
        // 默认等于 `action != null`，也就是**带「撤销」按钮的提示条默认永不
        // 自动消失**。不写这一行，duration 会被静默忽略。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            _store.restore(index, task);
          },
        ),
      ),
    );
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchController.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<TaskItem> all = _tasks;
    final List<TaskItem> visible = all.where(_matches).toList(growable: false);
    // 停留中的卡片已经不符合筛选条件（勾完就不再是「待完成」），但它还得
    // 留在屏幕上把动画播完，所以「空列表」要连它一起算。
    final bool showEmpty = visible.isEmpty && _held.isEmpty;

    final Widget list = ListView(
      // 底部 96：给右下角快速添加按钮让位。
      padding: const EdgeInsets.only(bottom: 96),
      children: <Widget>[
          if (_searching) ...<Widget>[
            AppSearchField(
              controller: _searchController,
              autofocus: true,
              hintText: '搜索任务名称、分类或备注',
              onChanged: (String value) => setState(() => _query = value),
              trailing: IconButton(
                icon: Icon(Icons.close_rounded,
                    size: 18, color: palette.textHint),
                tooltip: '关闭搜索',
                onPressed: _toggleSearch,
              ),
            ),
            const SizedBox(height: AppSpacing.m),
          ],
          // 第 12 节：通栏快速添加。这里只负责「新建」，不参与搜索。
          AppTextField(
            controller: _quickAddController,
            focusNode: _quickAddFocus,
            hintText: '输入任务名称，按回车直接添加',
            prefixIcon: Icons.add_rounded,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _quickAdd(),
            suffix: IconButton(
              icon: Icon(Icons.arrow_forward_rounded,
                  size: 18, color: palette.brandInk),
              tooltip: '快速添加（不设截止时间）',
              onPressed: _quickAdd,
            ),
          ),
          // 需求：除了「只填名称直接添加」，任务页还要有一个**看得见**的
          // 详细入口。它打开的是全局统一的快速添加面板（同一个组件、同一套
          // 截止时间语义），只是标题写成「添加任务」，并把输入栏里的名字带进去。
          const SizedBox(height: AppSpacing.s),
          SecondaryButton(
            label: '添加任务 · 设置截止时间等',
            icon: Icons.tune_rounded,
            onPressed: _openDetailedAdd,
          ),
          const SizedBox(height: AppSpacing.s),
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(
              '回车 = 只记名称（显示「未设置截止时间」，不算逾期）；'
              '点「添加任务」可以设截止日期、具体时间、优先级、分类、耗时和备注。'
              '演示模式：改动只存在内存（首页、日历会同步变化），退出应用后恢复初始数据；'
              '一直开着跨过午夜不会清空。',
              style: AppTypography.caption(context),
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          _chipRow(
            <Widget>[
              for (final TaskFilter filter in TaskFilter.values) ...<Widget>[
                AppFilterChip(
                  label: filter.label,
                  selected: _filter == filter,
                  onTap: () => setState(() => _filter = filter),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          // 排序是「组内怎么排」，与上面的筛选是两件事，因此单独一行、
          // 前面带一个「排序」提示——混在筛选胶囊里用户会以为又是一条筛选。
          _chipRow(
            <Widget>[
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.swap_vert_rounded,
                        size: 15, color: palette.textHint),
                    const SizedBox(width: 4),
                    Text('排序', style: AppTypography.caption(context)),
                  ],
                ),
              ),
              for (final TaskSort sort in TaskSort.values) ...<Widget>[
                AppFilterChip(
                  label: sort.label,
                  selected: _sort == sort,
                  onTap: () => setState(() => _sort = sort),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          _chipRow(
            <Widget>[
              AppFilterChip(
                label: '全部分类',
                selected: _category == null,
                onTap: () => setState(() => _category = null),
              ),
              for (final TaskCategory category
                  in TaskCategory.values) ...<Widget>[
                AppFilterChip(
                  label: category.label,
                  selected: _category == category,
                  onTap: () => setState(() => _category = category),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          if (showEmpty)
            EmptyState(
              icon: Icons.task_alt_rounded,
              title: _query.isEmpty ? '没有符合条件的任务' : '没有找到「$_query」',
              message: _query.isEmpty
                  ? '换个筛选条件，或在上方快速添加一条任务'
                  : '换个关键词试试，或清除筛选条件',
              actionLabel: '清除筛选条件',
              onAction: () => setState(() {
                _filter = TaskFilter.all;
                _category = null;
                _query = '';
                _searchController.clear();
              }),
            )
          else
            _buildGroupedList(context, visible),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
            ),
          ),
        ],
      );

    return AppScaffold(
      showHeader: !widget.embedded,
      useSafeArea: !widget.embedded,
      title: AppStrings.tasks,
      subtitle: '共 ${all.length} 项 · ${AppStrings.demoBadge}',
      trailing: _searchButton(context, palette),
      body: widget.embedded
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 计数与搜索入口固定在列表上方：滚到很下面时，
                // 用户仍然知道总共多少条、也还能直接搜。
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '共 ${all.length} 项 · ${AppStrings.demoBadge}',
                        style: AppTypography.caption(context),
                      ),
                    ),
                    _searchButton(context, palette),
                  ],
                ),
                const SizedBox(height: AppSpacing.m),
                Expanded(child: list),
              ],
            )
          : list,
    );
  }

  /// 第 12 节：按时间分组——已逾期 / 今天 / 接下来；已完成单独成组，
  /// 不再混进时间分组里（否则“今天”里躺着已完成任务会误导）。
  ///
  /// 没有截止时间的任务归入「接下来」，不会被算成逾期。
  ///
  /// 第 13 节：停留中的卡片按切换前的落点插回原分组，**不按当前状态重新分组**。
  /// 否则勾完的那一帧它就被算进「已完成」，等于没做原地反馈。
  Widget _buildGroupedList(BuildContext context, List<TaskItem> visible) {
    final AppPalette palette = context.palette;
    final Map<_TaskGroup, List<TaskItem>> groups = _splitGroups(
      visible.where((TaskItem t) => !_held.containsKey(t.id)),
    );

    // 按原来的下标排序后依次插回：同一分组里连点两张卡时，顺序不会颠倒。
    final List<_HeldCompletion> ghosts = _held.values.toList()
      ..sort((_HeldCompletion a, _HeldCompletion b) => a.index.compareTo(b.index));
    for (final _HeldCompletion ghost in ghosts) {
      final List<TaskItem> bucket = groups[ghost.group]!;
      // 用「原来跟在它后面的那张卡」定位，而不是用下标：
      // 期间若有别的卡片收起或被删掉，下标早就偏了。
      final int at = ghost.nextId == null
          ? bucket.length
          : bucket.indexWhere((TaskItem t) => t.id == ghost.nextId);
      bucket.insert(at < 0 ? bucket.length : at, ghost.task);
    }

    final List<Widget> children = <Widget>[];
    for (final _TaskGroup group in _TaskGroup.values) {
      final List<TaskItem> bucket = groups[group]!;
      if (bucket.isEmpty) {
        continue;
      }
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: AppSpacing.sectionGap));
      }
      children.add(
        _groupHeader(context, _groupLabel(group), _groupColor(palette, group),
            bucket.length),
      );
      for (final TaskItem task in bucket) {
        children.add(_taskCard(context, task));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Map<_TaskGroup, List<TaskItem>> _splitGroups(Iterable<TaskItem> tasks) {
    final Map<_TaskGroup, List<TaskItem>> groups = <_TaskGroup, List<TaskItem>>{
      for (final _TaskGroup group in _TaskGroup.values) group: <TaskItem>[],
    };
    for (final TaskItem task in tasks) {
      final TaskStatus status = task.status(now);
      if (status == TaskStatus.completed) {
        groups[_TaskGroup.completed]!.add(task);
        continue;
      }
      if (status == TaskStatus.overdue) {
        groups[_TaskGroup.overdue]!.add(task);
        continue;
      }
      final DateTime? due = task.dueAt;
      if (due == null) {
        // 没有截止时间的任务永远不会「逾期」，也不该混进「未来」——
        // 它连"哪天做"都还没定。
        groups[_TaskGroup.noDue]!.add(task);
        continue;
      }
      if (task.isToday(now)) {
        groups[_TaskGroup.today]!.add(task);
        continue;
      }
      final int days = AppDateUtils.daysUntil(now, due);
      if (days <= 3) {
        groups[_TaskGroup.soon]!.add(task);
      } else {
        groups[_TaskGroup.future]!.add(task);
      }
    }
    // 组内排序：默认按截止时间，没有截止时间的排最后。
    for (final List<TaskItem> bucket in groups.values) {
      bucket.sort(_compare);
    }
    return groups;
  }

  /// 组内排序。
  ///
  /// 按截止时间时，**没有截止时间的任务永远排在后面**：它们没有"到点"的概念，
  /// 插在 08:00 和 09:00 之间会让用户以为它们是今天要做的。
  int _compare(TaskItem a, TaskItem b) {
    switch (_sort) {
      case TaskSort.due:
        final DateTime? da = a.dueAt;
        final DateTime? db = b.dueAt;
        if (da == null && db == null) {
          // 都没时间：按优先级兜底，免得顺序随插入顺序乱跳。
          return b.priority.weight.compareTo(a.priority.weight);
        }
        if (da == null) {
          return 1;
        }
        if (db == null) {
          return -1;
        }
        final int byDue = da.compareTo(db);
        if (byDue != 0) {
          return byDue;
        }
        return b.priority.weight.compareTo(a.priority.weight);
      case TaskSort.priority:
        final int byPriority =
            b.priority.weight.compareTo(a.priority.weight);
        if (byPriority != 0) {
          return byPriority;
        }
        final DateTime? da = a.dueAt;
        final DateTime? db = b.dueAt;
        if (da == null && db == null) {
          return 0;
        }
        if (da == null) {
          return 1;
        }
        if (db == null) {
          return -1;
        }
        return da.compareTo(db);
    }
  }

  /// 找出某个任务在分组里的落点（哪一组、第几个、后面跟着谁）。
  _Anchor? _anchorOf(List<TaskItem> tasks, String id) {
    final Map<_TaskGroup, List<TaskItem>> groups = _splitGroups(tasks);
    for (final _TaskGroup group in _TaskGroup.values) {
      final List<TaskItem> bucket = groups[group]!;
      final int index = bucket.indexWhere((TaskItem t) => t.id == id);
      if (index >= 0) {
        return _Anchor(
          group: group,
          index: index,
          nextId: index + 1 < bucket.length ? bucket[index + 1].id : null,
        );
      }
    }
    return null;
  }

  String _groupLabel(_TaskGroup group) => group.label;

  Color _groupColor(AppPalette palette, _TaskGroup group) {
    switch (group) {
      case _TaskGroup.overdue:
        return palette.dangerInk;
      case _TaskGroup.today:
        return palette.brandInk;
      case _TaskGroup.soon:
        return palette.warningInk;
      case _TaskGroup.future:
      case _TaskGroup.noDue:
        return palette.textSecondary;
      case _TaskGroup.completed:
        return palette.successInk;
    }
  }

  Widget _groupHeader(
    BuildContext context,
    String label,
    Color color,
    int count,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.s),
          Text(
            '$label · $count',
            style: AppTypography.sectionTitle(context).copyWith(color: color),
          ),
        ],
      ),
    );
  }

  Widget _taskCard(BuildContext context, TaskItem task) {
    final _HeldCompletion? held = _held[task.id];
    final AnimationController? entering = _entering[task.id];

    Widget card = TaskCard(
      task: task,
      now: now,
      onTap: () => _openDetail(task),
      onToggle: () => _toggle(task),
      onConfirmDelete: () => _confirmDelete(task),
      onDismissed: () => _dismiss(task),
    );

    if (held != null) {
      // 收起：高度 1→0 与淡出同步，下面的卡片因此是一点点往上补位，
      // 而不是等动画结束才整体跳一下。
      card = SizeTransition(
        sizeFactor: Tween<double>(begin: 1, end: 0).animate(
          CurvedAnimation(parent: held.collapse, curve: Curves.easeInOutCubic),
        ),
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0).animate(held.collapse),
          child: card,
        ),
      );
    } else if (entering != null) {
      // 落进新分组：展开 + 淡入，避免凭空出现把下面的内容顶一下。
      card = SizeTransition(
        sizeFactor:
            CurvedAnimation(parent: entering, curve: Curves.easeOutCubic),
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: entering, child: card),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.itemGap),
      child: card,
    );
  }

  Widget _searchButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: _searching ? '关闭搜索' : '搜索任务',
      child: InkWell(
        onTap: _toggleSearch,
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s),
          decoration: BoxDecoration(
            color: _searching ? palette.brandFill : palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(
            _searching ? Icons.close_rounded : Icons.search_rounded,
            size: AppSpacing.icon,
            color: _searching ? palette.onBrand : palette.brandInk,
          ),
        ),
      ),
    );
  }

  Widget _chipRow(List<Widget> chips) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (final Widget chip in chips) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.s),
              child: chip,
            ),
          ],
        ],
      ),
    );
  }
}

/// 勾选后的「原地停留」记录。
class _HeldCompletion {
  _HeldCompletion({
    required this.task,
    required this.group,
    required this.index,
    required this.nextId,
    required this.collapse,
  });

  /// 切换**之后**的快照（已带完成标记），用来画原位的已完成样式。
  final TaskItem task;

  /// 切换**之前**所在的分组，卡片必须回这一组停留。
  final _TaskGroup group;

  /// 切换前在该分组里的下标，仅用于同组多张卡排序。
  final int index;

  /// 切换前跟在它后面的那张卡的 id，null 表示它是该组最后一张。
  final String? nextId;

  final AnimationController collapse;

  /// 停留计时器；已开始收起时为 null（此时不再接受「反悔」）。
  Timer? timer;
}

/// 切换前的位置锚点。
class _Anchor {
  const _Anchor({
    required this.group,
    required this.index,
    required this.nextId,
  });

  final _TaskGroup group;
  final int index;
  final String? nextId;
}
