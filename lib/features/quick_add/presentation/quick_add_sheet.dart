import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/task_item.dart';
import '../../inbox/domain/due_parser.dart';

/// 快速添加能创建的三类东西。
///
/// V2.0 初版只开放「任务」，考试标成「未开放」；验收判定这不符合策划案
/// 第八章「任务、考试、个人安排均可通过统一面板创建」。现在三类都真实可写。
enum QuickAddKind {
  task('任务'),
  exam('考试'),
  personal('个人安排');

  const QuickAddKind(this.label);

  final String label;
}

/// 快速添加的结果。调用方（[openQuickAdd]）按 [kind] 写入对应数据源。
class QuickAddResult {
  const QuickAddResult({
    required this.title,
    required this.priority,
    required this.category,
    this.durationMinutes,
    required this.kind,
    this.dueAt,
    this.dueHasTime = true,
    this.note = '',
  });

  final String title;
  final TaskPriority priority;
  final TaskCategory category;

  /// 预计耗时（分钟），可空。
  ///
  /// V2.0 时 [TaskItem] 没有这个字段，只能写进备注；V2.1 给任务加了
  /// `durationMinutes`，它现在是**真字段**，日历时间块的高度也用它。
  ///
  /// V2.4 起允许为空：编辑一条从来没有耗时的任务时，取消选中即可回到空，
  /// 不强迫用户接受一个系统给的 60 分钟。新建时面板默认选中 1 小时。
  final int? durationMinutes;

  final QuickAddKind kind;

  final DateTime? dueAt;
  final bool dueHasTime;

  /// 用户自己写的备注（可空）。
  ///
  /// 以前这个面板没有备注入口，任务落库时备注被写死成「快速添加 · 演示数据」，
  /// 用户想补一句「带计算器」只能去详情页——而详情页的「编辑」还是占位。
  /// 现在这里是真字段，空着就是空着，不塞系统文案。
  final String note;
}

/// 全局快速添加面板（策划案第七章）。
///
/// 三条硬约束：
/// 1. **不调用任何模型**：这里的时间识别走本地规则 [DueParser]，
///    和收集箱共用同一套解析，结果对不上才叫奇怪；
/// 2. **识别一次，不在每次输入时识别**：点「识别」才跑，避免每敲一个字
///    就算一遍（策划案 3.2 明确要求防抖 / 提交后解析）；
/// 3. **模型不可用也能用**：手动表单始终可用，识别只是加速。
///
/// V2.4 起它同时是**任务编辑表单**：传 [editingTask] 进入编辑模式，
/// 字段与规则完全沿用同一套（截止的「只到日」语义、耗时档位、分类枚举），
/// 不另做一套「编辑页」——两套表单最终一定会在逾期判定或文案上分叉。
class QuickAddSheet extends StatefulWidget {
  const QuickAddSheet({
    super.key,
    this.initialKind = QuickAddKind.task,
    this.initialTitle = '',
    this.title = '快速添加',
    this.showKindSelector = true,
    this.editingTask,
  });

  /// 打开时预选的类型。
  ///
  /// 概览页的「添加考试」「个人安排」快捷入口直接带着类型打开，
  /// 用户不用再点一次类型胶囊——按钮上写的是「考试」，点进去却是「任务」，
  /// 那是把选择成本又还给了他。
  final QuickAddKind initialKind;
  final String initialTitle;

  /// 面板标题。
  ///
  /// 任务页的「添加任务」入口打开的是**这同一个面板**（需求要求沿用统一
  /// 快速添加组件，不另建一套表单），但标题还写「快速添加」会让用户以为点错了。
  final String title;

  /// 是否显示顶部的「类型」三选一（任务 / 考试 / 个人安排）。
  ///
  /// 从任务页「添加任务」进来时关掉：用户点的就是「添加任务」，
  /// 再让他确认一遍「这是任务吗」纯属浪费一屏高度——关掉这一行后，
  /// 主按钮才回得到首屏（否则内容超长，要滚一下才能点到「加入任务列表」）。
  final bool showKindSelector;

  /// 非空表示**编辑这条任务**，而不是新建。
  ///
  /// 编辑模式下的差异只有四处，其余全部共用：
  /// 1. 所有字段按这条任务预填（[initialTitle] 让位给它）；
  /// 2. 不显示「识别」按钮——识别是新增时的加速器，编辑时重跑一遍
  ///    会拿一句话把用户辛苦改好的字段冲掉；
  /// 3. 不显示「类型」三选一——这条任务已经是任务了，「编辑成考试」
  ///    是另一件事（需要删掉重建，本版不做）；
  /// 4. 主按钮写「保存修改」，底部说明改成「保存后立刻同步」。
  ///
  /// 传的是**打开那一刻的快照**：真正的写入由调用方交回
  /// [DemoTaskStore.update]，出库时以数据源里的最新值为基底，
  /// 避免面板停留期间别处的改动被这个快照覆盖。
  final TaskItem? editingTask;

  /// 是否处于编辑模式。
  bool get isEditing => editingTask != null;

  /// 打开面板。返回 null 表示用户取消。
  static Future<QuickAddResult?> show(
    BuildContext context, {
    QuickAddKind initialKind = QuickAddKind.task,
    String initialTitle = '',
    String title = '快速添加',
    bool showKindSelector = true,
    TaskItem? editingTask,
  }) {
    final bool editing = editingTask != null;
    return AppBottomSheet.show<QuickAddResult>(
      context,
      title: title,
      subtitle: editing
          ? '改完点保存，任务列表、详情和日历会一起更新'
          : '一句话说清楚就行，识别不了的部分你还能手动改',
      child: QuickAddSheet(
        initialKind: initialKind,
        initialTitle: initialTitle,
        title: title,
        showKindSelector: showKindSelector,
        editingTask: editingTask,
      ),
    );
  }

  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet> {
  /// 编辑模式下要改的那条任务；空表示新建。
  TaskItem? get _editing => widget.editingTask;

  late final TextEditingController _text = TextEditingController(
    text: _editing?.title ?? widget.initialTitle,
  );
  late final TextEditingController _note = TextEditingController(
    text: _editing?.note ?? '',
  );

  late TaskPriority _priority = _editing?.priority ?? TaskPriority.medium;
  late TaskCategory _category = _editing?.category ?? switch (widget.initialKind) {
    QuickAddKind.task => TaskCategory.personal,
    QuickAddKind.exam => TaskCategory.examReview,
    QuickAddKind.personal => TaskCategory.personal,
  };
  late QuickAddKind _kind = widget.initialKind;

  /// 预计耗时（分钟）。
  ///
  /// 新建时默认 1 小时（面板上写着「默认 1 小时」）；**编辑时可以为空**——
  /// 原任务本来就没设耗时，保存后不该凭空多出一个「1 小时」。
  late int? _duration =
      _editing != null ? _editing!.durationMinutes : 60;

  late DateTime? _dueAt = _editing?.dueAt;
  late bool _dueHasTime = _editing?.dueHasTime ?? true;

  /// 上一次识别用的原文。用来判断「原文变了但没重新识别」。
  String _parsedFrom = '';
  DueGuess? _guess;
  String _guessNote = '还没有识别：点右侧「识别」，或者自己选日期。';

  @override
  void dispose() {
    _text.dispose();
    _note.dispose();
    super.dispose();
  }

  void _parse() {
    final String raw = _text.text.trim();
    if (raw.isEmpty) {
      AppFeedback.message(context, '先写一句话，例如「明天下午 3 点交高数作业」');
      return;
    }
    final DueGuess guess = DueParser.parse(
      raw,
      receivedAt: AppClock.now(),
      now: AppClock.now(),
    );
    setState(() {
      _parsedFrom = raw;
      _guess = guess;
      _category = _guessCategory(raw);
      if (guess.recognized) {
        _dueAt = guess.dueAt;
        _dueHasTime = guess.hasTime;
        _guessNote = guess.evidence == null
            ? '识别到时间，已填进下面的日期/时间。'
            : '识别到「${guess.evidence}」，已填进下面的日期/时间，请核对。';
        if (guess.note != null) {
          _guessNote = '$_guessNote ${guess.note}';
        }
      } else {
        _guessNote = guess.note ??
            '这句话里没有能落到具体某一天的时间，日期先留空——我不会替你编一个。';
      }
    });
  }

  /// 按关键词猜分类。猜错代价很小（只是标签），所以用简单规则即可。
  TaskCategory _guessCategory(String text) {
    if (text.contains('实验') || text.contains('报告')) {
      return TaskCategory.labReport;
    }
    if (text.contains('复习') || text.contains('考试') || text.contains('测验')) {
      return TaskCategory.examReview;
    }
    if (text.contains('作业') || text.contains('习题') || text.contains('论文')) {
      return TaskCategory.homework;
    }
    return TaskCategory.personal;
  }

  Future<void> _pickDate() async {
    final DateTime now = AppClock.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
      helpText: '选择截止日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) {
      return;
    }
    // 之前已经选过具体时刻才保留时分；只选日期时**不补时刻**。
    final bool hadTime = _dueAt != null && _dueHasTime;
    final int hour = hadTime ? _dueAt!.hour : 0;
    final int minute = hadTime ? _dueAt!.minute : 0;
    setState(() {
      _dueAt = DateTime(picked.year, picked.month, picked.day, hour, minute);
      _dueHasTime = hadTime;
      _guessNote = hadTime
          ? '日期已手动选择，时间仍是 ${_two(hour)}:${_two(minute)}。'
          : '日期已手动选择：只到日，显示为「全天」，不会替你补一个 00:00。';
    });
  }

  Future<void> _pickTime() async {
    if (_dueAt == null) {
      // 只有时间、没有日期时，唯一能落库的解释就是「今天」——那是替用户
      // 做决定，而且他刚建的任务很可能立刻变成「已逾期」（例如现在 15:30，
      // 他选 09:00）。所以先让他选日期，选完再连着选时间。
      await _pickDate();
      if (!mounted || _dueAt == null) {
        return;
      }
    }
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      // 还没有具体时刻时默认 09:00，而不是 0 点：0 点是「没选」的样子，
      // 拿来当默认值等于替他挑了个半夜。
      initialTime: _dueHasTime
          ? TimeOfDay(hour: _dueAt!.hour, minute: _dueAt!.minute)
          : const TimeOfDay(hour: 9, minute: 0),
      helpText: '选择截止时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) {
      return;
    }
    final DateTime base = _dueAt!;
    setState(() {
      _dueAt =
          DateTime(base.year, base.month, base.day, picked.hour, picked.minute);
      _dueHasTime = true;
      _guessNote = '时间已手动选择：${_two(picked.hour)}:${_two(picked.minute)}。';
    });
  }

  void _clearDue() {
    setState(() {
      _dueAt = null;
      _dueHasTime = true;
      _guessNote = '已设为「不设截止时间」，这类任务不会被判成逾期。';
    });
  }

  void _submit() {
    final String title = _text.text.trim();
    if (title.isEmpty) {
      // 名称是唯一必填项。提示语不写「先写一句话」：从任务页的「添加任务」
      // 进来时用户面对的就是一个名称输入框，说「一句话」会让他以为走错了。
      AppFeedback.message(context, '先填任务名称再保存');
      return;
    }
    Navigator.of(context).pop(
      QuickAddResult(
        title: title,
        priority: _priority,
        category: _category,
        durationMinutes: _duration,
        kind: _kind,
        dueAt: _dueAt,
        dueHasTime: _dueAt == null ? true : _dueHasTime,
        note: _note.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 识别过、但用户又改了原文 —— 此时结果已经对不上了，必须明确告诉用户
    // 去重新识别，而不是让旧结果静静躺在那儿冒充新结果。
    final bool stale = _guess != null && _parsedFrom != _text.text.trim();
    final String note = stale
        ? '原文已修改，点「识别」按新内容重新识别（当前结果仍按上一次的原文）。'
        : _guessNote;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          widget.isEditing
              ? '修改任务内容，保存后列表与日历一起更新'
              // 三类都能建了，标题就别只写「任务或考试」——
              // 用户看到什么就以为能建什么。
              : '一句话添加任务、考试或个人安排……',
          style: AppTypography.bodyStrong(context).copyWith(fontSize: 15),
        ),
        const SizedBox(height: AppSpacing.s),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: AppTextField(
                controller: _text,
                hintText: widget.isEditing
                    ? '任务名称'
                    : '例如：明天下午 3 点交高数作业',
                prefixIcon: Icons.edit_note_rounded,
                textInputAction: TextInputAction.done,
                // 回车也是「识别」的快捷入口，编辑时必须一起关掉：
                // 否则用户敲完标题按回车，日期和分类会被一句话解析结果覆盖。
                onSubmitted: (_) {
                  if (!widget.isEditing) {
                    _parse();
                  }
                },
                onChanged: (_) {
                  // 只在「原文变了」时重建界面，绝不在输入过程中跑解析：
                  // 逐字正则识别既费电，又会让说明文字一直闪。
                  setState(() {});
                },
              ),
            ),
            // 编辑时不提供「识别」：它会把一句话的识别结果盖到下面已经填好的
            // 日期/分类上，等于用一句话覆盖用户刚改的字段。
            if (!widget.isEditing) ...<Widget>[
              const SizedBox(width: AppSpacing.s),
              SizedBox(
                height: AppSpacing.inputHeight,
                child: SecondaryButton(
                  label: '识别',
                  expand: false,
                  icon: Icons.auto_awesome_rounded,
                  onPressed: _parse,
                ),
              ),
            ],
          ],
        ),
        // 识别结果说明只在新建时出现：编辑模式下没有识别这一步，
        // 留一行「还没有识别」等于凭空造一个不存在的问题。
        if (!widget.isEditing) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                _dueAt == null ? Icons.info_outline_rounded : Icons.check_circle_outline_rounded,
                size: 15,
                color: _dueAt == null ? palette.textHint : palette.brandInk,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  note,
                  style: AppTypography.caption(context),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.l),

        if (widget.showKindSelector && !widget.isEditing) ...<Widget>[
          _label(context, '类型'),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (final QuickAddKind kind in QuickAddKind.values)
                _Choice(
                  label: kind.label,
                  selected: _kind == kind,
                  onTap: () => setState(() {
                    _kind = kind;
                    // 换类型时把分类带过去，少让用户点一次：
                    // 建考试默认就是「考试复习」，个人安排默认「个人计划」。
                    if (kind == QuickAddKind.exam) {
                      _category = TaskCategory.examReview;
                    } else if (kind == QuickAddKind.personal) {
                      _category = TaskCategory.personal;
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.l),
        ],

        if (_kind == QuickAddKind.task) ...<Widget>[
          _label(context, '任务分类'),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (final TaskCategory category in TaskCategory.values)
                _Choice(
                  label: category.label,
                  selected: _category == category,
                  onTap: () => setState(() => _category = category),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.l),
        ],

        _label(context, '截止'),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            _Choice(
              label: _dueAt == null
                  ? '不设截止时间'
                  : '${AppDateUtils.dayOnlyLabel(_dueAt!, AppClock.now())}'
                      '${_dueHasTime ? ' ${_two(_dueAt!.hour)}:${_two(_dueAt!.minute)}' : '（全天）'}',
              selected: _dueAt != null,
              onTap: _pickDate,
            ),
            _Choice(label: '选时间', selected: _dueAt != null && _dueHasTime, onTap: _pickTime),
            _Choice(label: '清空', selected: false, onTap: _dueAt == null ? null : _clearDue, disabled: _dueAt == null),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        // 三种状态各说一句话。用户最容易误解的是「只选了日期」会不会被
        // 当成当天零点——这里直接写清楚判断口径，而不是留他自己猜。
        Text(
          _dueAt == null
              ? '不设截止时间：列表显示「未设置截止时间」，永远不会被判成逾期。'
              : _dueHasTime
                  ? '保存后按 '
                      '${AppDateUtils.dayOnlyLabel(_dueAt!, AppClock.now())} '
                      '${_two(_dueAt!.hour)}:${_two(_dueAt!.minute)} 判断是否逾期。'
                  : '只到日：显示「（全天）」，当天之内都算未逾期，过了这一天才变成「已逾期」。',
          style: AppTypography.caption(context),
        ),
        const SizedBox(height: AppSpacing.l),

        _label(context, '优先级'),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          children: <Widget>[
            for (final TaskPriority priority in TaskPriority.values)
              _Choice(
                label: '${priority.label}优先级',
                selected: _priority == priority,
                onTap: () => setState(() => _priority = priority),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.l),

        _label(context, '预计耗时'),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          children: <Widget>[
            for (final int minutes in <int>[30, 60, 90, 120])
              _Choice(
                label: TaskItem.formatDuration(minutes) ?? '$minutes 分钟',
                selected: _duration == minutes,
                // 编辑时再点一次已选中的胶囊＝取消耗时：原任务本来就可能
                // 没有耗时，不给他留一条退回去的路，他只能把 60 分钟当成
                // 系统强加的。新建时不这么做，避免一个都没选。
                onTap: () => setState(() {
                  if (widget.isEditing && _duration == minutes) {
                    _duration = null;
                  } else {
                    _duration = minutes;
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          widget.isEditing
              ? (_duration == null
                  ? '未设置预计耗时：日历里只标截止时刻，不画时段。'
                  : '只决定日历里时间块的长度，不参与逾期判断；再点一次可取消。')
              : '默认 1 小时。它只决定日历里时间块的长度，不参与是否逾期的判断。',
          style: AppTypography.caption(context),
        ),
        const SizedBox(height: AppSpacing.l),

        _label(context, '备注（可选）'),
        const SizedBox(height: AppSpacing.s),
        AppTextField(
          controller: _note,
          hintText: '例如：带计算器和学生证',
          maxLines: 2,
          textInputAction: TextInputAction.newline,
        ),
        const SizedBox(height: AppSpacing.l),

        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            StatusTag(
              label: _kind == QuickAddKind.task
                  ? '分类：${_category.label}'
                  : '类型：${_kind.label}',
              tone: StatusTone.brand,
            ),
            const StatusTag(label: '演示数据 · 退出后不保存', tone: StatusTone.neutral),
          ],
        ),
        const SizedBox(height: AppSpacing.l),

        PrimaryButton(
          label: widget.isEditing
              ? '保存修改'
              : (_kind == QuickAddKind.task ? '加入任务列表' : '加入日历'),
          icon: widget.isEditing ? Icons.check_rounded : Icons.add_rounded,
          onPressed: _submit,
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          widget.isEditing
              ? '保存后立刻更新任务列表、详情和日历。改错了可以在提示条上撤销；'
                  '这些改动仍然只存在当前运行会话里，退出应用后恢复初始演示数据。'
              : switch (_kind) {
                  QuickAddKind.task =>
                    '保存后只写入当前运行会话：任务页、概览统计、日历都会立刻变化，'
                        '退出应用后恢复初始演示数据。',
                  QuickAddKind.exam =>
                    '考试会写进日历（橙色事件）；它不进任务页，因为考试不是待办，'
                        '到点要去考。退出应用后恢复初始演示数据。',
                  QuickAddKind.personal =>
                    '个人安排会写进日历（绿色事件），不产生任务——私事不该被当成待办催你。',
                },
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
      ],
    );
  }

  Widget _label(BuildContext context, String text) {
    return Text(
      text,
      style: AppTypography.overline(context).copyWith(letterSpacing: 0),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

/// 面板里的选择胶囊。
///
/// 不用 [AppFilterChip]：那是列表筛选用的，这里需要「选中态更实心」的
/// 表单语义，而且禁用态要能一眼看出来。
class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    this.onTap,
    this.disabled = false,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Color background = disabled
        ? palette.neutralSoft
        : (selected ? palette.brandFill : palette.surface);
    final Color foreground = disabled
        ? palette.textHint
        : (selected ? palette.onBrand : palette.textPrimary);
    return Semantics(
      button: true,
      selected: selected,
      enabled: !disabled,
      label: label,
      child: InkWell(
        onTap: disabled ? null : onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected ? palette.brandFill : palette.divider,
            ),
          ),
          child: Text(
            label,
            style: AppTypography.bodyStrong(context).copyWith(
              fontSize: 12.5,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}
