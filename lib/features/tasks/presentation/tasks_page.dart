import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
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
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import 'arrangement_presentation.dart';
import 'widgets/arrangement_card.dart';

/// 清单筛选维度。
///
/// 这五个筛选项对三类安排**都成立**：考试也能「已完成」（考过了），
/// 个人安排也能「已逾期」（约好的事时间过了）。所以 B4 没有按类型再加
/// 一排筛选，那会让「今天要做什么」被拆成三个互不相看的抽屉。
enum TaskFilter {
  all('全部'),
  today('今日'),
  pending('待完成'),
  completed('已完成'),
  overdue('已逾期');

  const TaskFilter(this.label);

  final String label;
}

/// 清单的四个时间分组，顺序即渲染顺序。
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
  /// 五组来自验收清单 4.3：「已逾期 / 今日 / 即将到期 / 未来 / 无截止时间」。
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

/// 清单页（V2.7 B4 起直接读 [ArrangementStore]）。
///
/// ## 数据源换了什么
///
/// 以前读 `DemoTaskStore.items`，那只是「类型 = 任务」的投影——考试与
/// 个人安排在日历里、在清单里没有。B4 起直接读中央 Store 的
/// [ArrangementStore.confirmedArrangements]（**正式的** active 三类，
/// 不含未确认的 AI 建议），所以：
/// - 清单里能看见考试和个人安排；
/// - 三类都能勾完成、看详情、编辑、删除；
/// - 不再经过 `TaskItem` 这层投影，考试不会被硬塞进「作业」分类。
///
/// ## 仍然是真的交互
///
/// - 搜索：只筛选，不创建任何东西；
/// - 快速添加：写中央数据源，概览与日历同步；
/// - 勾选：真正改完成状态，走「原地确认 → 收起 → 归入已完成」三段动效；
/// - 左滑：滑到触发位弹确认，确认后从列表移除，提示条上可撤销。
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
  final ArrangementStore _store = ArrangementStore.instance;
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _quickAddController = TextEditingController();
  final FocusNode _quickAddFocus = FocusNode();

  String _query = '';
  TaskFilter _filter = TaskFilter.all;
  bool _searching = false;

  /// 勾选后「原地停留」的卡片。key 是安排 id。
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

  /// 清单里的安排：**正式的 active 安排**（考试 / 任务 / 个人安排）。
  ///
  /// 用 [ArrangementStore.confirmedArrangements] 而不是自己在页面里
  /// `.where((a) => !a.isAiSuggested)`：这条规则只该有一个出处。
  /// 日历上那些虚线事件是模型提的建议，用户还没点「确认加入」，
  /// 塞进清单等于替用户把建议当成了待办；AI 与清单怎么协作是 B7 的题目。
  List<Arrangement> get _items => _store.confirmedArrangements;

  @override
  void initState() {
    super.initState();
    // 消息页、详情页、日历改了数据时，这里也要跟着重建。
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
  /// 不清理会怎样：详情页把已经勾过的安排改回未完成，列表里那张停留卡还停在
  /// 「已完成」样式上，几百毫秒后才收起来——中间这段时间界面在说假话。
  void _reconcileHeld() {
    if (_held.isEmpty) {
      return;
    }
    final List<String> stale = <String>[];
    _held.forEach((String id, _HeldCompletion entry) {
      final Arrangement? current = _store.byId(id);
      if (current == null ||
          !current.isActive ||
          current.isCompleted != entry.item.isCompleted) {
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

  bool _matches(Arrangement a) {
    final ArrangementStatus status = arrangementStatusOf(a, now);
    switch (_filter) {
      case TaskFilter.all:
        break;
      case TaskFilter.today:
        final DateTime? due = a.dueAt;
        if (due == null ||
            !AppDateUtils.isSameDay(due, now) ||
            status == ArrangementStatus.completed) {
          return false;
        }
      case TaskFilter.pending:
        if (status != ArrangementStatus.pending) {
          return false;
        }
      case TaskFilter.completed:
        if (status != ArrangementStatus.completed) {
          return false;
        }
      case TaskFilter.overdue:
        if (status != ArrangementStatus.overdue) {
          return false;
        }
    }
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    // 搜索范围：名称、备注、原文、来源四件套。
    // 「这条是谁发的」是用户真实会用的检索线索，只搜名称会让他以为
    // 消息转过来的安排不存在。
    return <String>[
      a.arrangementTitle ?? '',
      a.messageSummary,
      a.originalText,
      a.note,
      a.origin?.app?.label ?? '',
      a.origin?.type?.label ?? '',
      a.origin?.groupName ?? '',
      a.origin?.sender ?? '',
    ].join(' ').toLowerCase().contains(q);
  }

  void _openDetail(Arrangement arrangement) {
    Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: arrangement.id),
    );
  }

  /// 快速添加：只在内存里加一条任务，不写数据库。
  ///
  /// **不设置截止时间**：用户只输入了名称，我们没有任何理由替他编一个
  /// 「一小时后」出来。这类安排会显示「未设置截止时间」，
  /// 也不会被判成逾期。
  ///
  /// 快速路径固定建「任务」：输入框上写的就是「任务名称」。要建考试或
  /// 个人安排走下面的「添加任务 · 设置时间等」，那里有三类选择。
  void _quickAdd() {
    final String text = _quickAddController.text.trim();
    if (text.isEmpty) {
      // 空输入不创建任何东西，只提示一次，避免“点了没反应”。
      AppFeedback.message(context, '先输入任务名称再添加');
      return;
    }
    final Arrangement created = _store.createArrangement(
      type: ArrangementType.task,
      title: text,
    );
    // 新安排加进来后若当前筛选/搜索看不到它，就一起清掉，
    // 保证「加了却看不见」这种事不会发生。
    if (!_matches(created)) {
      setState(() {
        _filter = TaskFilter.all;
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
  /// 为什么复用 [openQuickAdd] 而不是另写一套表单：面板里已经有类型 / 截止 /
  /// 耗时 / 备注，另建一套必然长出两套不一致的行为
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
      sheetTitle: '添加安排',
      // 三类都能建，这一行不能省：从清单页进来的用户经常是要加考试。
      showKindSelector: true,
    );
    if (!mounted || !saved) {
      return;
    }
    // 面板里已经把这条安排写进中央数据源；这里只负责清空草稿、
    // 并把可能挡住它的筛选条件撤掉（否则用户会以为没加成功）。
    _quickAddController.clear();
    setState(() {
      _filter = TaskFilter.all;
      _query = '';
      _searchController.clear();
    });
  }

  /// 勾选 / 取消勾选：数据立即改，视图晚一步动。
  ///
  /// 三段节奏：
  /// 1. 0ms：圆环弹一下（[ArrangementCard] 内部 200ms），卡片留在原位换样式；
  /// 2. 600ms：高度压到 0 + 淡出，后面的卡片自然往上补位；
  /// 3. 840ms：落到「已完成」分组，200ms 展开淡入。
  ///
  /// 全程不碰滚动位置：用户在哪就在哪，不把他拽到列表底部。
  void _toggle(Arrangement arrangement) {
    final _HeldCompletion? held = _held[arrangement.id];
    if (held != null) {
      // 停留期内再点一次 = 反悔，等同撤销；收起动画已经开始就忽略，
      // 避免半张卡片突然弹回来。
      if (held.timer != null) {
        _cancelHeld(arrangement.id, revert: true);
      }
      return;
    }

    final bool toCompleted = !arrangement.isCompleted;
    // 记下切换前的落点，稍后把卡片放回同一位置。
    final List<Arrangement> before =
        _items.where(_matches).toList(growable: false);
    final _Anchor? anchor = _anchorOf(before, arrangement.id);

    if (context.reduceMotion || anchor == null) {
      // 系统开了「减少动画」：跳过位移动效，但完成状态与文字反馈一样不少。
      _store.toggle(arrangement.id);
      _showToggleSnack(arrangement, toCompleted);
      return;
    }

    final AnimationController collapse = AnimationController(
      vsync: this,
      duration: _collapseDuration,
    );
    final _HeldCompletion entry = _HeldCompletion(
      // 用**切换后**的快照画卡片：停留期间它必须已经显示删除线与「已完成」。
      item: arrangement.copyWith(isCompleted: toCompleted),
      group: anchor.group,
      index: anchor.index,
      nextId: anchor.nextId,
      collapse: collapse,
    );

    setState(() => _held[arrangement.id] = entry);
    _store.toggle(arrangement.id);
    _showToggleSnack(arrangement, toCompleted);

    entry.timer = Timer(_holdDuration, () {
      if (!mounted || !identical(_held[arrangement.id], entry)) {
        return;
      }
      // 停留结束：从这里开始才允许「反悔按钮」失效，收起是不可逆的一小段。
      entry.timer = null;
      entry.collapse.forward().whenComplete(() {
        if (!mounted || !identical(_held[arrangement.id], entry)) {
          return;
        }
        // 收起完成 → 交给新分组，并给它一段展开动画。
        final AnimationController entrance = AnimationController(
          vsync: this,
          duration: _entranceDuration,
        );
        setState(() {
          _held.remove(arrangement.id);
          _entering[arrangement.id] = entrance;
        });
        entrance.forward().whenComplete(() {
          if (!mounted) {
            return;
          }
          setState(() => _entering.remove(arrangement.id));
          _disposeAfterFrame(entrance);
        });
        _disposeAfterFrame(collapse);
      });
    });
  }

  /// 撤销：把停留中的卡片直接取消，或把已经落进「已完成」的安排翻回去。
  void _undoToggle(Arrangement arrangement) {
    if (_held.containsKey(arrangement.id)) {
      // 还没走完动画：撤掉停留卡片 + 回滚数据，卡片原地复活，视觉上不跳。
      _cancelHeld(arrangement.id, revert: true);
    } else {
      _store.toggle(arrangement.id);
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
  void _showToggleSnack(Arrangement arrangement, bool completed) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(completed ? '已标记完成' : '已恢复为待完成'),
        // 4 秒：够看清、够点「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 4),
        // ⚠️ 与删除撤销同一条坑：带 action 的 SnackBar 默认 `persist = true`，
        // 不显式关掉，duration 会被静默忽略，提示条永远挂在那儿。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _undoToggle(arrangement),
        ),
      ),
    );
  }

  /// 左滑到触发位的二次确认。
  ///
  /// 返回 false 的三种情况都算取消：点「取消」、系统返回键、点弹窗外部。
  /// 卡片由 `SwipeConfirmCard` 自己平滑滑回原位，这里只回答"删不删"。
  Future<bool> _confirmDelete(Arrangement arrangement) async {
    final bool fromMessage = arrangement.hasMessage;
    final bool? confirmed = await ConfirmDialog.show(
      context,
      title: '删除这条安排？',
      message: fromMessage
          // 从消息转来的安排删掉后，原消息还在——这一点必须提前说，
          // 否则用户会以为消息也没了，或者反过来以为安排还在。
          ? '「${arrangement.displayTitle}」将从清单移除，原消息会保留并标注'
              '「关联安排已删除」。'
          : '「${arrangement.displayTitle}」将从清单移除。',
      footnote: '演示数据：只从当前列表移除，不会写入真实数据库。',
      confirmLabel: '删除',
      cancelLabel: '取消',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
    return confirmed ?? false;
  }

  /// 确认之后的真正删除：可撤销。
  ///
  /// 用 [ArrangementStore.removeArrangementSnapshot] 而不是「先记 TaskItem
  /// 再恢复」：考试与个人安排没有 `TaskItem` 形态，走那条路撤销回来会退化成
  /// 任务型。快照里带着原样的类型、时间、来源和原文。
  void _dismiss(Arrangement arrangement) {
    final ({Arrangement snapshot, int index})? removed =
        _store.removeArrangementSnapshot(arrangement.id);
    if (removed == null) {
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
        content: Text('已删除「${arrangement.displayTitle}」'),
        // 3 秒：够看清、够点上「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 3),
        // ⚠️ 必须显式写 false：这个 Flutter 版本里 `SnackBar.persist`
        // 默认等于 `action != null`，也就是**带「撤销」按钮的提示条默认永不
        // 自动消失**。不写这一行，duration 会被静默忽略。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _store.restoreRemoved(
            removed.snapshot,
            index: removed.index,
          ),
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
    final List<Arrangement> all = _items;
    final List<Arrangement> visible =
        all.where(_matches).toList(growable: false);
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
              hintText: '搜索名称、备注、原文或来源',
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
          // 第 12 节：通栏快速添加。这里只负责「新建任务」，不参与搜索。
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
          // 需求：除了「只填名称直接添加」，清单页还要有一个**看得见**的
          // 详细入口。它打开的是全局统一的快速添加面板（同一个组件、同一套
          // 时间语义），只是标题写成「添加安排」，并把输入栏里的名字带进去。
          const SizedBox(height: AppSpacing.s),
          SecondaryButton(
            label: '添加安排 · 考试 / 任务 / 个人',
            icon: Icons.tune_rounded,
            onPressed: _openDetailedAdd,
          ),
          const SizedBox(height: AppSpacing.s),
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(
              '回车 = 只记一条任务名称（显示「未设置截止时间」，不算逾期）；'
              '点「添加安排」可以选考试 / 任务 / 个人安排，并设时间、耗时和备注。'
              '清单里三类都会出现，卡片上标着类型。'
              '演示模式：改动只存在内存（概览、日历会同步变化），退出应用后恢复初始数据。',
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
          const SizedBox(height: AppSpacing.sectionGap),
          if (showEmpty)
            EmptyState(
              icon: Icons.task_alt_rounded,
              title: _query.isEmpty ? '没有符合条件的安排' : '没有找到「$_query」',
              message: _query.isEmpty
                  ? '换个筛选条件，或在上方快速添加一条'
                  : '换个关键词试试，或清除筛选条件',
              actionLabel: '清除筛选条件',
              onAction: () => setState(() {
                _filter = TaskFilter.all;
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

  /// 按时间分组——已逾期 / 今天 / 即将到期 / 未来 / 无截止时间；
  /// 已完成单独成组，不再混进时间分组里（否则“今天”里躺着已完成安排会误导）。
  ///
  /// 三类混排：考试、任务、个人安排按同一套时间桶归组，卡片上的类型标签
  /// 负责区分。**不按类型分区**——「今天要做什么」被切成三个抽屉之后，
  /// 用户还得自己把三张单子拼起来看。
  ///
  /// 停留中的卡片按切换前的落点插回原分组，**不按当前状态重新分组**。
  /// 否则勾完的那一帧它就被算进「已完成」，等于没做原地反馈。
  Widget _buildGroupedList(BuildContext context, List<Arrangement> visible) {
    final AppPalette palette = context.palette;
    final Map<_TaskGroup, List<Arrangement>> groups = _splitGroups(
      visible.where((Arrangement a) => !_held.containsKey(a.id)),
    );

    // 按原来的下标排序后依次插回：同一分组里连点两张卡时，顺序不会颠倒。
    final List<_HeldCompletion> ghosts = _held.values.toList()
      ..sort((_HeldCompletion a, _HeldCompletion b) => a.index.compareTo(b.index));
    for (final _HeldCompletion ghost in ghosts) {
      final List<Arrangement> bucket = groups[ghost.group]!;
      // 用「原来跟在它后面的那张卡」定位，而不是用下标：
      // 期间若有别的卡片收起或被删掉，下标早就偏了。
      final int at = ghost.nextId == null
          ? bucket.length
          : bucket.indexWhere((Arrangement a) => a.id == ghost.nextId);
      bucket.insert(at < 0 ? bucket.length : at, ghost.item);
    }

    final List<Widget> children = <Widget>[];
    for (final _TaskGroup group in _TaskGroup.values) {
      final List<Arrangement> bucket = groups[group]!;
      if (bucket.isEmpty) {
        continue;
      }
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: AppSpacing.sectionGap));
      }
      children.add(
        _groupHeader(
          context,
          _groupLabel(group, bucket),
          _groupColor(palette, group),
          bucket.length,
        ),
      );
      for (final Arrangement arrangement in bucket) {
        children.add(_buildCard(context, arrangement));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Map<_TaskGroup, List<Arrangement>> _splitGroups(Iterable<Arrangement> items) {
    final Map<_TaskGroup, List<Arrangement>> groups =
        <_TaskGroup, List<Arrangement>>{
      for (final _TaskGroup group in _TaskGroup.values) group: <Arrangement>[],
    };
    for (final Arrangement a in items) {
      final ArrangementStatus status = arrangementStatusOf(a, now);
      if (status == ArrangementStatus.completed) {
        groups[_TaskGroup.completed]!.add(a);
        continue;
      }
      if (status == ArrangementStatus.overdue) {
        groups[_TaskGroup.overdue]!.add(a);
        continue;
      }
      final DateTime? due = a.dueAt;
      if (due == null) {
        // 没定时间的安排永远不会「过期」，也不该混进「未来」——
        // 它连"哪天做"都还没定。
        groups[_TaskGroup.noDue]!.add(a);
        continue;
      }
      if (AppDateUtils.isSameDay(due, now)) {
        groups[_TaskGroup.today]!.add(a);
        continue;
      }
      // ⚠️ 参数顺序是 (value, now)。B4 之前这里写反了（传的是 `now, due`），
      // 得到的天数恒为负，「未来」分组永远是空的——所有远期安排都被塞进
      // 「即将到期（3 天内）」。属于长期潜伏的显示错误，顺手修掉。
      final int days = AppDateUtils.daysUntil(due, now);
      if (days <= 3) {
        groups[_TaskGroup.soon]!.add(a);
      } else {
        groups[_TaskGroup.future]!.add(a);
      }
    }
    // 组内排序：默认按时间，没设时间的排最后。
    for (final List<Arrangement> bucket in groups.values) {
      bucket.sort(_compare);
    }
    return groups;
  }

  /// 组内排序：按时间升序，没设时间的排最后。
  ///
  /// 没设时间的安排**永远排在后面**：它们没有"到点"的概念，
  /// 插在 08:00 和 09:00 之间会让用户以为它们是今天要做的。
  /// 同一时刻按标题排，保证顺序稳定——否则新增一条就可能让两条同时间的
  /// 卡片互换位置，看起来像列表在乱跳。
  int _compare(Arrangement a, Arrangement b) {
    final DateTime? da = a.dueAt;
    final DateTime? db = b.dueAt;
    if (da == null && db == null) {
      return a.displayTitle.compareTo(b.displayTitle);
    }
    if (da == null) {
      return 1;
    }
    if (db == null) {
      return -1;
    }
    final int byDue = da.compareTo(db);
    return byDue != 0 ? byDue : a.displayTitle.compareTo(b.displayTitle);
  }

  /// 找出某条安排分组里的落点（哪一组、第几个、后面跟着谁）。
  _Anchor? _anchorOf(List<Arrangement> items, String id) {
    final Map<_TaskGroup, List<Arrangement>> groups = _splitGroups(items);
    for (final _TaskGroup group in _TaskGroup.values) {
      final List<Arrangement> bucket = groups[group]!;
      final int index = bucket.indexWhere((Arrangement a) => a.id == id);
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

  /// 组头文字。
  ///
  /// 「已逾期 / 已过期」按这一组里实际有什么来定（B4 验收第 2 条拍板）：
  /// - 全是任务 → 「已逾期」（该交没交）；
  /// - 全是考试 / 个人安排 → 「已过期」（时间过去了，没有「逾期」这回事）；
  /// - 三类混在一起 → 「已逾期／已过期」，谁都不得罪，也不骗人。
  ///
  /// 卡片上仍然显示自己的准确状态（考试说「已过期」，任务说「已逾期」），
  /// 组头只是这一组的概览，不替卡片改词。
  String _groupLabel(_TaskGroup group, List<Arrangement> bucket) {
    if (group != _TaskGroup.overdue) {
      return group.label;
    }
    final int taskCount = bucket
        .where((Arrangement a) => a.arrangementType == ArrangementType.task)
        .length;
    if (taskCount == bucket.length) {
      return '已逾期';
    }
    if (taskCount == 0) {
      return '已过期';
    }
    return '已逾期／已过期';
  }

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

  Widget _buildCard(BuildContext context, Arrangement arrangement) {
    final _HeldCompletion? held = _held[arrangement.id];
    final AnimationController? entering = _entering[arrangement.id];

    Widget card = ArrangementCard(
      arrangement: arrangement,
      now: now,
      onTap: () => _openDetail(arrangement),
      onToggle: () => _toggle(arrangement),
      onConfirmDelete: () => _confirmDelete(arrangement),
      onDismissed: () => _dismiss(arrangement),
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
      label: _searching ? '关闭搜索' : '搜索安排',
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
    required this.item,
    required this.group,
    required this.index,
    required this.nextId,
    required this.collapse,
  });

  /// 切换**之后**的快照（已带完成标记），用来画原位的已完成样式。
  final Arrangement item;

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
