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
import '../../../design_system/components/arrangement_group_header.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_progress.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import 'arrangement_presentation.dart';
import 'widgets/arrangement_card.dart';
import 'widgets/arrangement_completion_motion.dart';
import 'widgets/today_progress_summary.dart';

/// 批量选择模式是否开启（项目三）。
///
/// 工作台的全局 FAB 在清单页上层，批量模式下必须与批量操作条让位——
/// 用一个轻量 ValueNotifier 让 FAB 感知，而不把批量状态塞进 Store
/// （批量是纯 UI 状态，不是业务数据，不该污染唯一数据源）。
final ValueNotifier<bool> checklistBatchMode = ValueNotifier<bool>(false);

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
/// **类名保留 `TasksPage` 是历史包袱**：B9 把入口与标题改成「清单」，
/// 但类名被 20 多个测试文件按类型查找（`find.byType(TasksPage)`），
/// 改名要牵动一整批断言，收益为零。看到 `TasksPage` 就理解成「清单页」。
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
/// - 快速添加：写中央数据源，日历同步；
/// - 勾选：真正改完成状态，走「原地确认 → 收起 → 归入已完成」三段动效；
/// - 左滑：滑到触发位弹确认，确认后从列表移除，提示条上可撤销。
///
/// ## V2.10：概览页合并进来
///
/// 顶部多了一块**今日进度**（[TodayProgressSummary]），统计口径仍是概览原来
/// 的 [todayProgress]：按三类正式安排算今天的完成 / 待完成 / 逾期，
/// **不受本页搜索词和筛选影响**。它只展示、不点击、不改变列表状态。
/// 概览的「近期安排」不再另建一份列表，本页的分组就是唯一的列表。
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

  // ---- 批量选择模式（项目三 P3-2）----

  /// 是否处于批量选择模式。进入/退出都不改任何数据。
  bool _selecting = false;

  /// 当前选中的安排 id。用 Set 保证不会重复；退出模式时清空。
  final Set<String> _selectedIds = <String>{};

  /// 批量操作进行中：锁住所有按钮，禁止重复点击（指令第四节 7）。
  bool _batchBusy = false;

  /// 当前搜索 + 筛选后的结果（全选范围只作用在这里，指令第三节 3.2）。
  ///
  /// 与 build 里的 `visible` 同源：所有"可见"判断都走 [_matches]，
  /// 全选不会偷偷选到被搜索/筛选隐藏的记录。
  List<Arrangement> get _visibleItems =>
      _items.where(_matches).toList(growable: false);

  /// 当前结果里选中的数量（用于判断"全选"还是"取消全选"）。
  int get _selectedInVisibleCount =>
      _visibleItems.where((Arrangement a) => _selectedIds.contains(a.id)).length;

  /// 完成动效（B5 起抽成共享组件，与概览页同一套时序）。
  ///
  /// 原来这段逻辑（停留 / 收起 / 展开 / 反悔）整个长在本页里，概览页要复用得
  /// 抄一遍——两套抄写迟早会在某次调时长时只改一边，于是同一件事在两个页面
  /// 完成的手感不一样。
  late final ArrangementCompletionMotion<_TaskGroup> _motion;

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
    _motion = ArrangementCompletionMotion<_TaskGroup>(
      vsync: this,
      store: _store,
      onFeedback: _showCompletionSnack,
      onStorageError: _showStorageError,
    )..addListener(_onMotionChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _motion.dispose();
    _searchController.dispose();
    _quickAddController.dispose();
    _quickAddFocus.dispose();
    // 页面销毁时若还在批量模式，必须把 FAB 恢复，否则工作台会永久没了添加入口。
    if (checklistBatchMode.value) {
      checklistBatchMode.value = false;
    }
    super.dispose();
  }

  void _onStoreChanged() {
    if (!mounted) {
      return;
    }
    _motion.reconcile();
    setState(() {
      // 单条完成/删除后，原本选中的项可能已不符合当前筛选。
      _pruneSelectionToVisible();
    });
  }

  void _onMotionChanged() {
    if (mounted) {
      setState(() {});
    }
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
  Future<void> _quickAdd() async {
    final String text = _quickAddController.text.trim();
    if (text.isEmpty) {
      // 空输入不创建任何东西，只提示一次，避免“点了没反应”。
      AppFeedback.message(context, '先输入任务名称再添加');
      return;
    }
    // 提交中不接受第二次点击：连点两下会变成两条一模一样的安排。
    if (_store.hasPendingWrites) {
      return;
    }
    final Arrangement created;
    try {
      created = await _store.createArrangement(
        type: ArrangementType.task,
        title: text,
      );
    } on LocalWriteException {
      // 写库失败：输入框里的字**不清空**，用户可以直接再点一次重试。
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (!mounted) {
      return;
    }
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
    // 这里的「已添加」是**提交成功之后**才说的（V2.8 R1）。
    AppFeedback.message(
      context,
      '已添加「$text」· 未设截止时间 · 已保存到本机',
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
  /// 三段节奏由 [ArrangementCompletionMotion] 提供（B5 起与概览页共用）：
  /// 1. 0ms：圆环弹一下，卡片留在原位换样式；
  /// 2. 600ms：高度压到 0 + 淡出，后面的卡片自然往上补位；
  /// 3. 840ms：落到「已完成」分组，200ms 展开淡入。
  ///
  /// 本页只负责算「切换前它在哪一组、第几个、后面跟着谁」——
  /// 分组规则是清单自己的事（六组），动效层不掺和。
  ///
  /// 全程不碰滚动位置：用户在哪就在哪，不把他拽到列表底部。
  void _toggle(Arrangement arrangement) {
    final List<Arrangement> before =
        _items.where(_matches).toList(growable: false);
    final _Anchor? anchor = _anchorOf(before, arrangement.id);
    unawaited(_motion.toggle(
      arrangement,
      // 找不到落点（当前筛选下看不见它）时退回「直接改状态」，
      // 不硬塞一个假位置让卡片跳到别的组里。
      group: anchor?.group ?? _TaskGroup.noDue,
      index: anchor?.index ?? 0,
      nextId: anchor?.nextId,
      reduceMotion: context.reduceMotion || anchor == null,
    ));
  }

  /// 勾选反馈：短句 + 4 秒内可撤销。
  ///
  /// 撤销动作由共享动效层给（[ArrangementCompletionMotion.undo]），
  /// 这里只负责画提示条。
  void _showCompletionSnack(String message, VoidCallback? onUndo) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        // 4 秒：够看清、够点「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 4),
        // ⚠️ 与删除撤销同一条坑：带 action 的 SnackBar 默认 `persist = true`，
        // 不显式关掉，duration 会被静默忽略，提示条永远挂在那儿。
        persist: false,
        action: onUndo == null
            ? null
            : SnackBarAction(label: '撤销', onPressed: onUndo),
      ),
    );
  }

  /// 本地保存失败的统一出口。
  ///
  /// 这条提示与「已标记完成」**互斥**：动效层只有提交成功才会回调 [onFeedback]，
  /// 失败时走这里。两者同时出现就说明又退回了 write-behind 那套假成功。
  void _showStorageError() {
    if (!mounted) {
      return;
    }
    AppFeedback.writeFailed(context);
  }

  /// 撤销删除（提示条上的按钮）。
  ///
  /// 撤销同样要落库：写失败就说「没生效」，不能只是把提示条换成「已撤销」。
  Future<void> _restoreRemoved(Arrangement snapshot, int index) async {
    try {
      await _store.restoreRemoved(snapshot, index: index);
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
    }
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
          // V2.11：关联消息不再「留在已处理里标注已删除」，而是成对进回收站。
          // 这一点必须提前说清，否则用户会以为消息还在、或者以为会删掉别的东西。
          ? '「${arrangement.displayTitle}」和它对应的原消息会一起移入回收站，'
              '清单和消息列表都不再显示。'
          : '「${arrangement.displayTitle}」会移入回收站，从清单消失。',
      footnote: '回收站里保留 7 天，期间可原样恢复；也可在提示条上撤销。',
      confirmLabel: '删除',
      cancelLabel: '取消',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
    return confirmed ?? false;
  }

  /// 确认之后的真正删除：进回收站，提示条上可撤销。
  ///
  /// 用 [ArrangementStore.removeArrangementSnapshot]（内部统一走
  /// `recycleArrangementSnapshot`）而不是「先记 TaskItem 再恢复」：
  /// 快照里带着原样的类型、时间、来源、完成态和原文，撤销不会退化成任务型。
  Future<void> _dismiss(Arrangement arrangement) async {
    final ({Arrangement snapshot, int index})? removed;
    try {
      removed = await _store.removeArrangementSnapshot(arrangement.id);
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
      return;
    }
    if (removed == null) {
      return;
    }
    if (!mounted) {
      return;
    }
    final ({Arrangement snapshot, int index}) result = removed;
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          arrangement.hasMessage
              ? '「${arrangement.displayTitle}」与原消息已一起移入回收站'
              : '「${arrangement.displayTitle}」已移入回收站',
        ),
        // 3 秒：够看清、够点上「撤销」，又不至于挡着列表太久。
        duration: const Duration(seconds: 3),
        // ⚠️ 必须显式写 false：这个 Flutter 版本里 `SnackBar.persist`
        // 默认等于 `action != null`，也就是**带「撤销」按钮的提示条默认永不
        // 自动消失**。不写这一行，duration 会被静默忽略。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () => _restoreRemoved(result.snapshot, result.index),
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
      _pruneSelectionToVisible();
    });
  }

  // ---------------------------------------------------------------------------
  // 批量选择（项目三 P3-2）
  // ---------------------------------------------------------------------------

  /// 进入批量选择模式。不改数据；从当前可见结果开始，默认一个都不选。
  void _enterSelection() {
    if (_visibleItems.isEmpty) {
      AppFeedback.message(context, '当前没有可选择的安排');
      return;
    }
    setState(() {
      _selecting = true;
      _selectedIds.clear();
    });
    checklistBatchMode.value = true;
  }

  /// 退出批量选择模式。清空选中态，**不写任何数据**（指令第三节 3.2）。
  void _exitSelection() {
    if (_batchBusy) {
      return;
    }
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
    checklistBatchMode.value = false;
  }

  /// 逐项切换选中。
  void _toggleSelected(String id) {
    if (_batchBusy) {
      return;
    }
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
    });
  }

  /// 搜索/筛选变化时，取消已经不在当前结果里的选中项。
  ///
  /// 采用"直接清除隐藏选中"而不是"显示隐藏数量"：批量操作的影响范围
  /// 永远等于用户此刻能看到的结果，不需要用户额外核对隐藏项。
  void _pruneSelectionToVisible() {
    if (!_selecting || _selectedIds.isEmpty || _batchBusy) {
      return;
    }
    final Set<String> visibleIds = _items.where(_matches).map((Arrangement a) => a.id).toSet();
    _selectedIds.retainWhere(visibleIds.contains);
  }

  /// 全选 / 取消全选**当前搜索/筛选结果**（指令第三节 3.2）。
  ///
  /// 只作用于 [_visibleItems]——搜索或筛选后，看不到的数据绝不会被暗中选中。
  /// 顶部文案明确写"全选当前结果"，与行为一致。
  void _toggleSelectAll() {
    if (_batchBusy) {
      return;
    }
    _pruneSelectionToVisible();
    final List<Arrangement> visible = _visibleItems;
    setState(() {
      if (_selectedInVisibleCount == visible.length && visible.isNotEmpty) {
        // 当前结果已全选 → 只取消当前结果，不动范围外的选中项。
        for (final Arrangement a in visible) {
          _selectedIds.remove(a.id);
        }
      } else {
        for (final Arrangement a in visible) {
          _selectedIds.add(a.id);
        }
      }
    });
  }

  /// 批量完成：一次提交，不逐条弹提示。
  ///
  /// 复用 Store 的 [ArrangementStore.completeAll]（幂等、单事务）。
  /// 成功后退出批量模式；失败显示写失败提示，**不**退出并保留选中，
  /// 让用户可以重试（指令第四节 6）。
  Future<void> _batchComplete() async {
    if (_batchBusy || _selectedIds.isEmpty) {
      return;
    }
    setState(() => _batchBusy = true);
    try {
      final BatchResult result =
          await _store.completeAll(_selectedIds.toList(growable: false));
      if (!mounted) {
        return;
      }
      _exitAfterBatch();
      // 一条提示覆盖整批，绝不逐条弹（指令第六节 3）。
      final String suffix = result.skipped > 0
          ? '，${result.skipped} 项已是完成态，未重复写入'
          : '';
      AppFeedback.message(
        context,
        '已完成 ${result.succeeded} 项$suffix · 已保存到本机',
      );
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
    } finally {
      if (mounted) {
        setState(() => _batchBusy = false);
      }
    }
  }

  /// 批量删除：二次确认 → 单事务进回收站。
  ///
  /// 确认文案显示选中数量、说明进回收站保留 7 天（项目三 D1）。
  /// 取消确认时任何数据不变；确认后复用 Store 的 [recycleAll]，
  /// 不重新设计删除语义（消息关联、附件、回收站状态全部沿用既有规则）。
  Future<void> _batchRecycle() async {
    if (_batchBusy || _selectedIds.isEmpty) {
      return;
    }
    final int count = _selectedIds.length;
    final bool? confirmed = await ConfirmDialog.show(
      context,
      title: '删除选中的 $count 项安排？',
      message: '这 $count 项安排会移入回收站，'
          '从清单和日历中消失；其中有消息来源的，原消息会一起进回收站。',
      footnote: '回收站里保留 7 天，期间可原样恢复；取消则不会改动任何数据。',
      confirmLabel: '删除 $count 项',
      cancelLabel: '取消',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
    if (confirmed != true || !mounted) {
      // 取消：什么都不做，保持批量模式与选中态。
      return;
    }

    setState(() => _batchBusy = true);
    try {
      final BatchResult result =
          await _store.recycleAll(_selectedIds.toList(growable: false));
      if (!mounted) {
        return;
      }
      _exitAfterBatch();
      final String suffix = result.skipped > 0
          ? '，${result.skipped} 项已不在清单中，已跳过'
          : '';
      AppFeedback.message(
        context,
        '已将 ${result.succeeded} 项移入回收站$suffix',
      );
    } on LocalWriteException {
      if (mounted) {
        AppFeedback.writeFailed(context);
      }
    } finally {
      if (mounted) {
        setState(() => _batchBusy = false);
      }
    }
  }

  /// 批量操作成功后退出批量模式（指令第六节 4）。
  void _exitAfterBatch() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
    checklistBatchMode.value = false;
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<Arrangement> all = _items;
    final List<Arrangement> visible =
        all.where(_matches).toList(growable: false);
    // 今日进度：**全部正式安排**里 dueAt 落在今天的那些，与当前搜索/筛选无关。
    // 这是概览页原来的口径，合并后原样保留，不拿 visible 冒充全部统计。
    final ({int completed, int pending, int overdue}) progress =
        todayProgress(all, now);
    // 停留中的卡片已经不符合筛选条件（勾完就不再是「待完成」），但它还得
    // 留在屏幕上把动画播完，所以「空列表」要连它一起算。
    final bool showEmpty = visible.isEmpty && _motion.isEmpty;

    final Widget list = ListView(
      // 普通模式底部 96 给 FAB 让位；批量模式底部 200 给批量操作条让位，
      // 保证最后一张卡片不被遮挡（指令第六节 7）。
      padding: EdgeInsets.only(bottom: _selecting ? 200 : 96),
      children: <Widget>[
          // 概览并进来后，今日进度放在列表最上面：一眼看到「今天还剩几件」，
          // 再往下才是可操作的安排。统计用全部正式安排，不看当前筛选。
          TodayProgressSummary(
            completed: progress.completed,
            pending: progress.pending,
            overdue: progress.overdue,
          ),
          const SizedBox(height: AppSpacing.m),
          if (_searching) ...<Widget>[
            AppSearchField(
              controller: _searchController,
              autofocus: true,
              hintText: '搜索名称、备注、原文或来源',
              onChanged: (String value) => setState(() {
                    _query = value;
                    _pruneSelectionToVisible();
                  }),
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
              '改动会写入本机加密数据库：日历同步变化，关掉应用再打开也还在。',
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
                  onTap: () => setState(() {
                    _filter = filter;
                    _pruneSelectionToVisible();
                  }),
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
                _pruneSelectionToVisible();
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

    // 顶层工具条：批量模式 vs 普通浏览。两者视觉明确区分（指令第六节 1）。
    final Widget toolbar = _selecting
        ? _batchToolbar(context, palette, visible.length)
        : (widget.embedded
            ? Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '共 ${all.length} 项 · ${AppStrings.demoBadge}',
                      style: AppTypography.caption(context),
                    ),
                  ),
                  // 显式"选择"入口 + 长按卡片，两种方式都能进批量（指令 3.1）。
                  IconButton(
                    tooltip: '批量选择',
                    onPressed: all.isEmpty ? null : _enterSelection,
                    icon: const Icon(Icons.checklist_rounded),
                    color: palette.textSecondary,
                  ),
                  _searchButton(context, palette),
                ],
              )
            : const SizedBox.shrink());

    // 批量操作条固定在列表下方，不遮挡 FAB / 底部导航 / 末卡。
    final Widget body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        toolbar,
        if (toolbar is Row || _selecting) const SizedBox(height: AppSpacing.m),
        Expanded(child: list),
        if (_selecting) _batchActionBar(context, palette),
      ],
    );

    return AppScaffold(
      showHeader: !widget.embedded,
      useSafeArea: !widget.embedded,
      title: AppStrings.checklist,
      subtitle: '共 ${all.length} 项 · ${AppStrings.demoBadge}',
      // 非嵌入模式（独立整页）时，右上角放选择 + 搜索；
      // 批量模式改由页内工具条承担；嵌入模式的工具条已在 body 顶部。
      trailing: widget.embedded || _selecting
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: '批量选择',
                  onPressed: all.isEmpty ? null : _enterSelection,
                  icon: const Icon(Icons.checklist_rounded),
                  color: palette.textSecondary,
                ),
                _searchButton(context, palette),
              ],
            ),
      body: body,
    );
  }

  /// 批量模式顶部工具条：显示"已选择 N 项"、全选/取消全选、退出。
  Widget _batchToolbar(
    BuildContext context,
    AppPalette palette,
    int visibleCount,
  ) {
    final int inVisible = _selectedInVisibleCount;
    final bool allVisibleSelected =
        visibleCount > 0 && inVisible == visibleCount;
    return Row(
      children: <Widget>[
        IconButton(
          tooltip: '退出批量模式',
          onPressed: _batchBusy ? null : _exitSelection,
          icon: const Icon(Icons.close_rounded),
          color: palette.textPrimary,
        ),
        const SizedBox(width: 2),
        Expanded(
          child: Text(
            '已选择 ${_selectedIds.length} 项',
            style: AppTypography.bodyStrong(context),
          ),
        ),
        // 批量模式下仍可搜索：变化会立即清掉不再可见的选中项，
        // 用户能在同一屏里核对"我要操作的就是这些"。
        _searchButton(context, palette),
        TextButton(
          onPressed: _batchBusy || visibleCount == 0 ? null : _toggleSelectAll,
          child: Text(allVisibleSelected ? '取消全选' : '全选当前结果'),
        ),
      ],
    );
  }

  /// 批量操作条：批量完成 + 批量删除；未选中任何项时全部禁用。
  Widget _batchActionBar(BuildContext context, AppPalette palette) {
    final bool hasSelection = _selectedIds.isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider, width: 1)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        AppSpacing.s,
        AppSpacing.page,
        AppSpacing.m,
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            Expanded(
              child: PrimaryButton(
                label: '批量完成',
                icon: Icons.check_circle_outline_rounded,
                onPressed: hasSelection && !_batchBusy ? _batchComplete : null,
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: PrimaryButton(
                label: '批量删除',
                icon: Icons.delete_outline_rounded,
                dangerous: true,
                onPressed: hasSelection && !_batchBusy ? _batchRecycle : null,
              ),
            ),
          ],
        ),
      ),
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
    final Map<_TaskGroup, List<Arrangement>> groups = _splitGroups(
      visible.where((Arrangement a) => !_motion.contains(a.id)),
    );

    // 按原来的下标排序后依次插回：同一分组里连点两张卡时，顺序不会颠倒。
    _motion.insertGhosts(groups);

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
          _groupTone(group),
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
  /// 逾期组的措辞跟着组内实际类型走（B4 验收第 2 条拍板，B5 抽成
  /// [overdueGroupLabel] 供概览页共用）：全任务说「已逾期」、全考试与
  /// 个人安排说「已过期」、混排说「已逾期／已过期」。
  ///
  /// 卡片上仍然显示自己的准确状态（考试说「已过期」，任务说「已逾期」），
  /// 组头只是这一组的概览，不替卡片改词。
  String _groupLabel(_TaskGroup group, List<Arrangement> bucket) {
    if (group != _TaskGroup.overdue) {
      return group.label;
    }
    return overdueGroupLabel(bucket);
  }

  ArrangementGroupTone _groupTone(_TaskGroup group) {
    switch (group) {
      case _TaskGroup.overdue:
        return ArrangementGroupTone.overdue;
      case _TaskGroup.today:
        return ArrangementGroupTone.today;
      case _TaskGroup.soon:
        return ArrangementGroupTone.soon;
      case _TaskGroup.future:
      case _TaskGroup.noDue:
        return ArrangementGroupTone.neutral;
      case _TaskGroup.completed:
        return ArrangementGroupTone.completed;
    }
  }

  Widget _groupHeader(
    BuildContext context,
    String label,
    ArrangementGroupTone tone,
    int count,
  ) {
    // 组头组件与概览页共用一份：圆点大小、间距、字号只有一个出处。
    return ArrangementGroupHeader(
      label: label,
      color: arrangementGroupColor(context.palette, tone),
      count: count,
    );
  }

  Widget _buildCard(BuildContext context, Arrangement arrangement) {
    final Widget card = ArrangementCard(
      arrangement: arrangement,
      now: now,
      onTap: () => _openDetail(arrangement),
      onToggle: () => _toggle(arrangement),
      // 提交中：转圈 + 禁点。状态来自数据层，不是页面自己猜的。
      pending: _store.isWriting(arrangement.id),
      onConfirmDelete: () => _confirmDelete(arrangement),
      onDismissed: () => _dismiss(arrangement),
      // 批量选择：长按进入；选择态下点击/滑动/详情全部由卡片内部屏蔽。
      onLongPress: _enterSelection,
      selectionMode: _selecting,
      selected: _selectedIds.contains(arrangement.id),
      onSelect: () => _toggleSelected(arrangement.id),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.itemGap),
      // 批量模式不套完成动效：选中态切换走的是选择逻辑，不是单条完成动画。
      child: _selecting
          ? card
          : _motion.wrap(card, arrangement.id),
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
