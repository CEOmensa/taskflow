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
    required this.durationMinutes,
    required this.kind,
    this.dueAt,
    this.dueHasTime = true,
  });

  final String title;
  final TaskPriority priority;
  final TaskCategory category;

  /// 预计耗时（分钟）。
  ///
  /// V2.0 时 [TaskItem] 没有这个字段，只能写进备注；V2.1 给任务加了
  /// `durationMinutes`，它现在是**真字段**，日历时间块的高度也用它。
  final int durationMinutes;

  final QuickAddKind kind;

  final DateTime? dueAt;
  final bool dueHasTime;
}

/// 全局快速添加面板（策划案第七章）。
///
/// 三条硬约束：
/// 1. **不调用任何模型**：这里的时间识别走本地规则 [DueParser]，
///    和收集箱共用同一套解析，结果对不上才叫奇怪；
/// 2. **识别一次，不在每次输入时识别**：点「识别」才跑，避免每敲一个字
///    就算一遍（策划案 3.2 明确要求防抖 / 提交后解析）；
/// 3. **模型不可用也能用**：手动表单始终可用，识别只是加速。
class QuickAddSheet extends StatefulWidget {
  const QuickAddSheet({super.key, this.initialKind = QuickAddKind.task, this.initialTitle = ''});

  /// 打开时预选的类型。
  ///
  /// 概览页的「添加考试」「个人安排」快捷入口直接带着类型打开，
  /// 用户不用再点一次类型胶囊——按钮上写的是「考试」，点进去却是「任务」，
  /// 那是把选择成本又还给了他。
  final QuickAddKind initialKind;
  final String initialTitle;

  /// 打开面板。返回 null 表示用户取消。
  static Future<QuickAddResult?> show(
    BuildContext context, {
    QuickAddKind initialKind = QuickAddKind.task,
    String initialTitle = '',
  }) {
    return AppBottomSheet.show<QuickAddResult>(
      context,
      title: '快速添加',
      subtitle: '一句话说清楚就行，识别不了的部分你还能手动改',
      child: QuickAddSheet(initialKind: initialKind, initialTitle: initialTitle),
    );
  }

  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet> {
  late final TextEditingController _text = TextEditingController(text: widget.initialTitle);

  TaskPriority _priority = TaskPriority.medium;
  late TaskCategory _category = switch (widget.initialKind) {
    QuickAddKind.task => TaskCategory.personal,
    QuickAddKind.exam => TaskCategory.examReview,
    QuickAddKind.personal => TaskCategory.personal,
  };
  late QuickAddKind _kind = widget.initialKind;
  int _duration = 60;
  DateTime? _dueAt;
  bool _dueHasTime = true;

  /// 上一次识别用的原文。用来判断「原文变了但没重新识别」。
  String _parsedFrom = '';
  DueGuess? _guess;
  String _guessNote = '还没有识别：点右侧「识别」，或者自己选日期。';

  @override
  void dispose() {
    _text.dispose();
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
    final bool hadTime = _dueAt != null && _dueHasTime;
    setState(() {
      _dueAt = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _dueAt?.hour ?? 0,
        _dueAt?.minute ?? 0,
      );
      _dueHasTime = hadTime;
      _guessNote = '日期已手动选择。';
    });
  }

  Future<void> _pickTime() async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: _dueAt?.hour ?? 9,
        minute: _dueAt?.minute ?? 0,
      ),
      helpText: '选择截止时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked == null || !mounted) {
      return;
    }
    final DateTime base = _dueAt ?? AppClock.now();
    setState(() {
      _dueAt =
          DateTime(base.year, base.month, base.day, picked.hour, picked.minute);
      _dueHasTime = true;
      _guessNote = '时间已手动选择。';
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
      AppFeedback.message(context, '先写一句话再保存');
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
          // 三类都能建了，标题就别只写「任务或考试」——
          // 用户看到什么就以为能建什么。
          '一句话添加任务、考试或个人安排……',
          style: AppTypography.bodyStrong(context).copyWith(fontSize: 15),
        ),
        const SizedBox(height: AppSpacing.s),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: AppTextField(
                controller: _text,
                hintText: '例如：明天下午 3 点交高数作业',
                prefixIcon: Icons.edit_note_rounded,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _parse(),
                onChanged: (_) {
                  // 只在「原文变了」时重建界面，绝不在输入过程中跑解析：
                  // 逐字正则识别既费电，又会让说明文字一直闪。
                  setState(() {});
                },
              ),
            ),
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
        ),
        const SizedBox(height: AppSpacing.s),
        // 识别结果说明：命中的原文片段、为什么没填、为什么留空，全部写清楚。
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
        const SizedBox(height: AppSpacing.l),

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
                label: minutes < 60 ? '$minutes 分钟' : '${minutes ~/ 60} 小时${minutes % 60 == 0 ? '' : ' ${minutes % 60} 分'}',
                selected: _duration == minutes,
                onTap: () => setState(() => _duration = minutes),
              ),
          ],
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
          label: _kind == QuickAddKind.task ? '加入任务列表' : '加入日历',
          icon: Icons.add_rounded,
          onPressed: _submit,
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          switch (_kind) {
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
