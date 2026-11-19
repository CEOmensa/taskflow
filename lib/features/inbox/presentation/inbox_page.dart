import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/app_clock.dart';
import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/app_search_field.dart';
import '../../../design_system/components/confirm_dialog.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/message_origin_view.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/state_views.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/inbox_filter.dart';
import '../../../shared/models/inbox_message.dart';
import '../../../shared/models/task_item.dart';
import '../../tasks/data/demo_task_store.dart';
import '../data/demo_inbox_store.dart';
import 'widgets/convert_to_task_sheet.dart';
import 'widgets/inbox_message_card.dart';

/// 详情面板里能做的两件事。
///
/// 面板只负责把用户的选择 pop 出来，真正的状态变更都由页面完成：两层路由
/// 同时在场时，系统返回键会先关掉上面那层（面板），页面拿不到结果反而更安全。
enum _DetailAction { convert, archive }

/// 收集箱：项目一不监听通知、不接收分享、不做 AI 识别。
///
/// 但搜索、筛选、卡片详情、左滑删除（可撤销）都是真实交互；
/// 统计口径与筛选口径严格一致：顶部「待处理」= 未处理筛选里的条数。
class InboxPage extends StatefulWidget {
  const InboxPage({
    super.key,
    this.archiveWriter,
    this.embedded = false,
    this.filterNotifier,
  });

  /// 是否作为工作台的内部 Tab 展示。
  ///
  /// 为 true 时不再画自己的大标题（顶部已经有胶囊 Tab），改用一行紧凑工具条；
  /// SafeArea 也交给工作台统一处理，避免顶部多出一截空白。
  final bool embedded;

  /// 外部持有的筛选条件。
  ///
  /// 概览页点「待处理消息」要直接落到「未处理」，工作台把这个 notifier
  /// 传进来即可；独立使用（单页测试）时页面自己建一个并自己释放。
  final ValueNotifier<InboxFilter>? filterNotifier;

  /// 归档时的「写入」钩子。
  ///
  /// 演示版本没有数据库，默认（null）只改内存里的对象；留着这个口子是为了让
  /// **失败路径可测**——测试可以注入一个会抛异常的实现，验证「归档失败时消息
  /// 状态不变、并给出失败提示」，而不是只能看代码里的 `catch`。
  final Future<void> Function(InboxMessage message)? archiveWriter;

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> with TodayAwareMixin<InboxPage> {
  final TextEditingController _searchController = TextEditingController();

  /// 消息列表来自共享源：概览页的「待处理消息」统计读的也是这一份。
  DemoInboxStore get _store => DemoInboxStore.instance;

  List<InboxMessage> get _messages => _store.items;

  String _query = '';

  late final ValueNotifier<InboxFilter> _filter =
      widget.filterNotifier ?? ValueNotifier<InboxFilter>(InboxFilter.all);

  /// 是否正在走「转为任务」的确认流程（弹面板 → 写数据源 → 改状态）。
  ///
  /// 面板是模态的，正常情况下只可能有一个；这个标记兜住极端情况：面板的关闭
  /// 动画还没播完、状态还没落地时又被触发，避免叠出第二个面板或建出两条任务。
  bool _converting = false;

  /// 是否正在归档。归档是同步的内存操作，这个标记只兜住连点：
  /// 面板关闭动画还没播完时又点一次，不会重复弹提示、也不会把状态改两遍。
  bool _archiving = false;

  /// 「未处理」列表里转化成功后，留给卡片回弹归位的节拍。
  ///
  /// 与 [SwipeConfirmCard] 的归位动画（220ms）对齐：先滑回原位，再移出列表。
  static const Duration _leaveBeat = Duration(milliseconds: 260);

  @override
  void initState() {
    super.initState();
    _filter.addListener(_onFilterChanged);
    _store.addListener(_onStoreChanged);
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _filter.removeListener(_onFilterChanged);
    _store.removeListener(_onStoreChanged);
    // 只释放自己建的：外部传进来的归外部管。
    if (widget.filterNotifier == null) {
      _filter.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  void _onFilterChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 当前筛选是否命中这条消息。
  ///
  /// **不在页面里重写一遍 if**：口径统一放在 [InboxFilter.matches]。
  /// 曾经页面自己写了一套「未处理 = 待处理 + 已识别」，和概览统计那套
  /// 差了一个「疑似重复」，于是概览说 5 条、筛出来 4 条。
  bool _matches(InboxMessage message) {
    if (!_filter.value.matches(message)) {
      return false;
    }
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    // 搜索命中范围包含来源：用户记得「谁发的」但忘了原话时也能搜到，
    // 例如搜「张三」直接出张三那条。来源串与卡片上显示的是同一份。
    return '${message.summary} ${message.detail} '
            '${message.origin.compactLabel}'
        .toLowerCase()
        .contains(q);
  }

  /// 筛选标签上的计数：跟着消息状态实时变，切换筛选时不会出现数字对不上。
  ///
  /// 同样直接复用 [InboxFilter.matches]，保证「标签上的数字」与
  /// 「点进去看到的条数」永远相等——这两个数只要差一次，用户就不再信它。
  int _countOf(InboxFilter filter) =>
      _messages.where(filter.matches).length;

  /// 只有用户明确点「清除全部筛选」时才把所有条件一起重置。
  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _filter.value = InboxFilter.all;
    });
  }

  bool get _hasAnyFilter =>
      _query.isNotEmpty || _filter.value != InboxFilter.all;

  /// 消息详情面板。
  ///
  /// 面板里的「转为任务」「归档」都不在弹窗上再叠弹窗，而是 pop 一个
  /// [_DetailAction]，等这层关掉之后再执行——两层路由同时在场时，系统返回键
  /// 会先关错的那一层。
  Future<void> _openDetail(InboxMessage message) async {
    final AppPalette palette = context.palette;
    // 按 id 取最新状态：列表里的对象可能已经被标成「已转化 / 已归档」了。
    final InboxMessage latest = _messages.firstWhere(
      (InboxMessage m) => m.id == message.id,
      orElse: () => message,
    );
    final String? taskId = latest.convertedTaskId;
    final TaskItem? linked =
        taskId == null ? null : DemoTaskStore.instance.byId(taskId);
    final bool converted = latest.isConverted;
    final bool archived = latest.isArchived;
    final _DetailAction? action = await AppBottomSheet.show<_DetailAction>(
      context,
      title: latest.sourceLabel,
      subtitle: latest.receivedLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 只显示原文。列表卡片上的 summary 是给「扫一眼」用的短标题，
          // 详情里再放一遍等于同一句话说两次；原文缺失时如实写「暂无原文」，
          // 也不能拿摘要冒充（V2.5，真机反馈第 1 条）。
          Text(
            '原文',
            style: AppTypography.overline(context).copyWith(letterSpacing: 0),
          ),
          const SizedBox(height: AppSpacing.s),
          if (latest.hasRawText)
            SelectableText(
              latest.rawText,
              style: AppTypography.body(context),
            )
          else
            Text(
              '暂无原文',
              style: AppTypography.body(context)
                  .copyWith(color: palette.textHint),
            ),
          const SizedBox(height: AppSpacing.l),
          // 完整来源（应用 / 类型 / 群名 / 发送人）。
          // 卡片上被省略号截掉的长群名在这里换行显示全，缺字段如实写「未知」。
          Text(
            '来源信息',
            style: AppTypography.overline(context).copyWith(letterSpacing: 0),
          ),
          const SizedBox(height: AppSpacing.s),
          MessageOriginBlock(origin: latest.origin),
          // 处理状态恒定出现：三种情况都写清楚，用户不用猜「这条还在不在待办里」。
          //
          // V2.5 之前这行只在「已转化 / 已归档」时才出现，待处理的消息整块是空的，
          // 看上去像「没有这个字段」。真机反馈第 1 条明确要求详情里保留处理状态，
          // 所以改成三种状态都有一行，措辞与卡片上的状态标签口径一致。
          const SizedBox(height: AppSpacing.m),
          _StatusLine(
            icon: converted
                ? Icons.task_alt_rounded
                : (archived
                    ? Icons.inventory_2_outlined
                    : Icons.radio_button_unchecked_rounded),
            color: converted
                ? palette.brandInk
                : (archived ? palette.successInk : palette.textSecondary),
            text: converted
                ? (linked == null
                    ? '已转化为任务（演示数据，未关联具体任务）'
                    : '已转化为任务「${linked.title}」')
                : (archived ? '已归档，未创建任务' : '待处理（未转化、未归档）'),
          ),
          const SizedBox(height: AppSpacing.l),
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '转为任务',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: () =>
                      Navigator.of(context).pop(_DetailAction.convert),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  // 处理过的消息把按钮换成结果本身：既说明现状，也顺手堵住
                  // 「重复归档」——按钮是禁用的，点了不会有任何动作。
                  label: archived
                      ? '已归档'
                      : (converted ? '已转化为任务' : '归档'),
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: archived || converted
                      ? null
                      : () => Navigator.of(context).pop(_DetailAction.archive),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Text(AppStrings.demoOnly, style: AppTypography.caption(context)),
        ],
      ),
    );
    if (!mounted || action == null) {
      return;
    }
    switch (action) {
      case _DetailAction.convert:
        // _handleConvert 会再按 id 取一次最新状态，这里传原始对象即可。
        await _handleConvert(message);
      case _DetailAction.archive:
        await _archive(message);
    }
  }

  /// 归档：把消息从「未处理」改成「已归档」，**不创建任务、不改写原文**。
  ///
  /// 顺序只有一步（改状态），但仍然坚持「先写、成功才改界面」的老规矩：
  /// 写入抛异常时消息保持原状态，并给出失败提示——不能出现「提示说归档了、
  /// 列表里却还在未处理」。
  ///
  /// 返回是否真的归档成功，方便调用方 / 测试判断。
  Future<bool> _archive(InboxMessage message) async {
    if (_archiving) {
      return false;
    }
    _archiving = true;
    try {
      final int index =
          _messages.indexWhere((InboxMessage m) => m.id == message.id);
      final InboxMessage? current = index < 0 ? null : _messages[index];
      if (current == null) {
        // 消息已经不在了（例如刚被左滑删除）：归档失败，什么也不改。
        _notifyArchiveFailed();
        return false;
      }
      if (current.isArchived) {
        AppFeedback.message(context, '该消息已归档，无需重复归档');
        return false;
      }
      if (current.isConverted) {
        // 已经建过任务的消息归档会把它从「已转化」里挪走，等于把任务关联藏起来。
        AppFeedback.message(context, '该消息已转化为任务，不能再归档');
        return false;
      }
      final Future<void> Function(InboxMessage message)? write =
          widget.archiveWriter;
      if (write != null) {
        try {
          await write(current);
        } catch (_) {
          if (mounted) {
            _notifyArchiveFailed();
          }
          return false;
        }
      }
      if (!mounted) {
        return false;
      }
      _store.setAt(index, current.archive());
      _showArchivedSnackBar(original: current);
      return true;
    } finally {
      _archiving = false;
    }
  }

  void _notifyArchiveFailed() {
    AppFeedback.message(context, '归档失败，消息状态未改变');
  }

  /// 归档成功的提示条。
  ///
  /// 主提示严格用「消息已归档，未创建任务。」——归档与转化最容易混淆的地方
  /// 就是「有没有建任务」，这句话必须直接说清楚。
  /// 「撤销」按 id 找回原位，列表在此期间被删改也不会串行。
  void _showArchivedSnackBar({required InboxMessage original}) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('消息已归档，未创建任务。'),
        duration: const Duration(seconds: 4),
        // 带 action 的 SnackBar 默认永不自动消失（`persist` 缺省等于
        // `action != null`），这里显式关掉。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (!mounted) {
              return;
            }
            final int i =
                _messages.indexWhere((InboxMessage m) => m.id == original.id);
            if (i < 0) {
              return;
            }
            _store.setAt(i, original);
          },
        ),
      ),
    );
  }

  /// 右滑「转为任务」的入口：已转化的消息不重复创建，只给一句提示。
  ///
  /// 这里同时兜住「重复进入」：面板还没关、任务还在写的时候第二次触发直接返回，
  /// 不会叠出第二个面板，也不会创建出两条任务。
  Future<void> _handleConvert(InboxMessage message) async {
    if (_converting) {
      return;
    }
    // 以列表里的最新状态为准：闭包里拿到的可能是转化之前的快照。
    final InboxMessage latest = _messages.firstWhere(
      (InboxMessage m) => m.id == message.id,
      orElse: () => message,
    );
    if (latest.isConverted) {
      AppFeedback.message(context, '该消息已转化为任务，不能重复创建');
      return;
    }
    await _convert(latest);
  }

  /// 打开确认面板 → 用户确认后创建任务 → 把原消息标成「已转化」。
  ///
  /// 任务写进 [DemoTaskStore]（全应用唯一一份演示任务），所以任务页和首页
  /// 会立刻看到它。`dueAt` 只来自用户的确认结果（预填值由本地规则识别，
  /// 用户可以在面板里改或清除），页面这里不会再补任何时间。
  ///
  /// 顺序很重要：**先建任务、成功了才改消息状态**。创建过程抛异常时消息仍是
  /// 「未处理」，不会出现「消息标了已转化、任务却没建成」。
  ///
  /// 消息本身不移除——保留原文，加「已转化」标记和任务 id，用户仍能点开看原文；
  /// 从「未处理」列表里消失是由筛选逻辑完成的，不是删数据。
  Future<void> _convert(InboxMessage message) async {
    _converting = true;
    try {
      final TaskDraft? draft =
          await ConvertToTaskSheet.show(context, message: message);
      if (!mounted || draft == null) {
        return;
      }
      final String name = draft.title.trim();
      if (name.isEmpty) {
        return;
      }
      final TaskItem draftTask = TaskItem(
        id: 'msg-task-${message.id}-${AppClock.now().microsecondsSinceEpoch}',
        title: name,
        dueAt: draft.dueAt,
        dueHasTime: draft.dueHasTime,
        category: ConvertToTaskSheet.guessCategory(message),
        // 来源**整块**传过去（不是把应用名抄进备注）：
        // 任务卡片和详情读的就是消息上这一份 `MessageOrigin`，
        // 四个字段永远和消息端一致，不会出现「消息显示张三、任务显示李四」。
        // 备注里不再重复写来源，避免同一件事有两个会漂移的说法。
        origin: message.origin,
        note: '由收集箱消息生成的演示任务',
      );
      final TaskItem? created;
      try {
        // 传 messageId：中央 Store 会**复用这条消息的 id** 作为安排主键，
        // 于是「消息与安排同一个主键」，重复点转也不会建出第二条。
        // 返回的是最终落库的那条（id 可能与 draftTask 不同）；
        // 返回 null 表示状态门禁拒绝（安排已删除 / 已在回收站 / 已是普通已处理），
        // 此时一条数据都没写，消息原样留在列表里。
        created = DemoTaskStore.instance.add(draftTask, messageId: message.id);
      } catch (_) {
        if (!mounted) {
          return;
        }
        // 状态一个字不动：消息仍在「未处理」里，也不会留下半个任务。
        DemoTaskStore.instance.removeById(draftTask.id);
        AppFeedback.message(context, '创建失败，消息仍标记为未处理');
        return;
      }
      if (created == null) {
        if (!mounted) {
          return;
        }
        AppFeedback.message(
          context,
          '这条消息已经有安排（或安排已删除），不能重复生成——请到已处理里查看',
        );
        return;
      }
      final TaskItem task = created;
      if (!mounted) {
        return;
      }
      final int index =
          _messages.indexWhere((InboxMessage m) => m.id == message.id);
      final InboxMessage? original = index >= 0 ? _messages[index] : null;

      // 停在「未处理」筛选里时，卡片马上会因为状态变化被筛掉。让面板关闭之后
      // 先留一个回弹的节拍（与 SwipeConfirmCard 的归位动画 220ms 对齐），
      // 卡片滑回原位、然后再移出列表——不然面板一关卡片就凭空消失。
      if (_filter.value == InboxFilter.pending) {
        await Future<void>.delayed(_leaveBeat);
      }

      // 落库**不依赖 widget 是否还活着**：这 260ms 里用户可能切页、退后台、
      // 或者整个页面被 dispose。早先这里先 `if (!mounted) return;`，
      // 结果安排已经建好、消息却还挂着「待处理」标记——下次进来会看到
      // 一张「待处理但已有安排」的僵尸卡片。数据操作在前，界面提示在后。
      final int at = _store.indexOfId(message.id);
      if (at >= 0) {
        _store.setAt(
          at,
          _store.items[at].copyWith(
            status: MessageStatus.converted,
            convertedToTask: true,
            convertedTaskId: task.id,
          ),
        );
      }
      if (!mounted) {
        return;
      }
      _showConvertedSnackBar(
        task: task,
        index: at,
        original: original ?? message,
      );
    } finally {
      _converting = false;
    }
  }

  /// 转化成功的底部提示条。
  ///
  /// 「撤销」要成对回滚：删掉刚建的任务，再把消息状态退回「未处理」——
  /// 只回一半会出现「消息说已转化、任务页里却没有」。
  void _showConvertedSnackBar({
    required TaskItem task,
    required int index,
    required InboxMessage? original,
  }) {
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('已创建演示任务，消息标记为已转化（退出应用后不保存）'),
        duration: const Duration(seconds: 4),
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            DemoTaskStore.instance.removeById(task.id);
            if (!mounted || original == null || index < 0) {
              return;
            }
            _store.setAt(index, original);
          },
        ),
      ),
    );
  }

  /// 左滑到触发位的二次确认。
  ///
  /// 返回 false 的三种情况都算取消：点「取消」、系统返回键、点弹窗外部。
  /// 卡片由 [SwipeConfirmCard] 负责平滑滑回原位，这里只回答"删不删"。
  ///
  /// 文案（V2.7 B2）：删除**不再**是彻底移除，所以主说明必须写明去向——
  /// 「删除后将移入回收站」比「将从收集箱移除」准确，后者会让用户以为没救了。
  Future<bool> _confirmDelete() async {
    final bool? confirmed = await ConfirmDialog.show(
      context,
      title: '删除这条消息？',
      message: '删除后将移入回收站，保留 7 天，期间可以恢复到清单。',
      footnote: '本地演示数据：只在当前运行会话里保留，退出应用后恢复初始状态。',
      confirmLabel: '删除',
      cancelLabel: '取消',
      dangerous: true,
      icon: Icons.delete_outline_rounded,
    );
    return confirmed ?? false;
  }

  /// 确认之后的删除：进回收站，可撤销。
  ///
  /// 「撤销」走 [DemoInboxStore.undoRecycle]——把记录从回收站拿回删除前的状态，
  /// **不是**重新插一条新记录。重新插一条会在库里留下同 id 的两行，
  /// 那是 B1 那条「同一 messageId 只有一条记录」的底线。
  void _delete(InboxMessage message) {
    final bool moved = _store.moveToRecycle(message.id);
    if (!moved) {
      AppFeedback.message(context, '删除失败，消息未改变');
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
        content: const Text('已移入回收站，7 天后自动清除（演示数据）'),
        duration: const Duration(seconds: 4),
        // `SnackBar.persist` 默认等于 `action != null`：带「撤销」的提示条
        // 默认永不自动消失，duration 会被忽略。这里显式关掉。
        persist: false,
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            if (!mounted) {
              return;
            }
            _store.undoRecycle(message.id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<InboxMessage> visible =
        _messages.where(_matches).toList(growable: false);
    final int pendingCount = _countOf(InboxFilter.pending);

    return AppScaffold(
      showHeader: !widget.embedded,
      useSafeArea: !widget.embedded,
      title: AppStrings.inbox,
      subtitle: '把散落的信息先收进来',
      trailing: _importButton(context, palette),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: <Widget>[
          if (widget.embedded) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '共 ${_messages.length} 条 · 待处理 $pendingCount 条',
                    style: AppTypography.caption(context),
                  ),
                ),
                _importButton(context, palette),
              ],
            ),
            const SizedBox(height: AppSpacing.m),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: _StatTile(
                  label: '消息总数',
                  value: '${_messages.length}',
                  icon: Icons.all_inbox_rounded,
                ),
              ),
              const SizedBox(width: AppSpacing.cardGap),
              Expanded(
                child: _StatTile(
                  label: '待处理',
                  value: '$pendingCount',
                  icon: Icons.markunread_outlined,
                  accent: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '演示数据：消息来自本地模拟，通知监听尚未接入。'
            '右滑可把消息转为演示任务（名称和截止时间都会先让你核对）；'
            '点开消息可「归档」，只标记为已处理、不创建任务。'
            '转化和归档都不会删除消息，原文随时能回看；'
            '左滑删除需二次确认。',
            style: AppTypography.caption(context),
          ),
          const SizedBox(height: AppSpacing.l),
          AppSearchField(
            controller: _searchController,
            hintText: '搜索消息内容或来源',
            onChanged: (String value) => setState(() => _query = value),
          ),
          const SizedBox(height: AppSpacing.m),
          // 用 Wrap 而不是横向滚动的 Row：V2.1 起筛选有七项（全部 / 未处理 /
          // 待识别 / 待确认 / 疑似重复 / 已生成任务 / 已归档），横排一定超出屏宽，
          // 而「已归档」正好排在最后——横向滚动时它默认在屏幕外，
          // 用户根本不知道还有这个筛选。换行多占 30dp，但七项都看得见。
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (final InboxFilter filter in InboxFilter.chips)
                AppFilterChip(
                  label: filter.label,
                  count: _countOf(filter),
                  selected: _filter.value == filter,
                  onTap: () => setState(() => _filter.value = filter),
                ),
              if (_hasAnyFilter)
                AppFilterChip(
                  label: '清除全部筛选',
                  selected: false,
                  onTap: _clearAllFilters,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: '消息列表',
            subtitle: '当前显示 ${visible.length} 条',
          ),
          const SizedBox(height: AppSpacing.m),
          if (visible.isEmpty)
            AppCard(
              child: EmptyState(
                compact: true,
                icon: Icons.search_off_rounded,
                title: '没有匹配的消息',
                message: '换个关键词，或清除筛选条件',
                actionLabel: '清除筛选',
                onAction: _clearAllFilters,
              ),
            )
          else
            Column(
              children: <Widget>[
                for (int i = 0; i < visible.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                  InboxMessageCard(
                    message: visible[i],
                    now: now,
                    onTap: () => _openDetail(visible[i]),
                    onDelete: () => _delete(visible[i]),
                    onConfirmDelete: _confirmDelete,
                    onConvert: () => _handleConvert(visible[i]),
                  ),
                ],
              ],
            ),
          const SizedBox(height: AppSpacing.xl),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
              compact: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _importButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '手动导入消息',
      child: InkWell(
        onTap: () =>
            Navigator.of(context).pushNamed(AppRoutes.importMessage),
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(Icons.add_rounded,
              size: AppSpacing.icon, color: palette.brandInk),
        ),
      ),
    );
  }
}

/// 详情面板里的一行处理结果（已转化 / 已归档）。
///
/// 只做「图标 + 一句话」：面板已经够长，状态说明不该再占一段版面。
class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: AppSpacing.iconSmall + 2, color: color),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            text,
            style: AppTypography.caption(context).copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
    this.accent = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color color = accent ? palette.warningInk : palette.brandInk;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.caption(context),
            ),
          ),
          Text(
            value,
            style: AppTypography.numberSmall(context).copyWith(color: color),
          ),
        ],
      ),
    );
  }
}
