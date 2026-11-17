import 'package:flutter/material.dart';

import '../../../../core/utils/app_clock.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_buttons.dart';
import '../../../../design_system/components/app_text_field.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/inbox_message.dart';
import '../../../../shared/models/task_item.dart';
import '../../domain/due_parser.dart';

/// 用户在确认面板里最终定下的内容。
class TaskDraft {
  const TaskDraft({
    required this.title,
    this.dueAt,
    this.dueHasTime = true,
  });

  final String title;

  /// 用户核对过的截止时间；null 表示不设截止时间。
  final DateTime? dueAt;

  /// [dueAt] 是否精确到分钟（false = 只知道哪一天）。
  final bool dueHasTime;
}

/// 「转为任务」确认面板。
///
/// 右滑消息不会直接建任务，而是先把这个面板打开：原文照抄，任务名和截止时间
/// 都预填成**可改**的建议值，确认后才写入共享演示任务数据源。
///
/// 四条自我约束：
/// 1. **不编造截止时间**。预填值只来自 [DueParser] 的本地规则识别；
///    认不出来、说法冲突、已经过去，一律显示「未设置截止时间」并说明原因，
///    绝不替用户猜一个「今天 23:59」。
/// 2. **日期和时间分开对待**。原文只说「明天交」就只填日期，不补具体时刻。
/// 3. **不假装有 AI**。识别是关键词 + 时间写法的本地正则，面板底部如实写明
///    「不调用在线服务，也没有接入本地 AI」。
/// 4. 关闭面板（取消 / 返回键 / 点外部）一律返回 null，调用方据此不做任何事。
class ConvertToTaskSheet extends StatefulWidget {
  const ConvertToTaskSheet({super.key, required this.message});

  final InboxMessage message;

  /// 打开面板；返回用户确认的内容，`null` 表示取消。
  static Future<TaskDraft?> show(
    BuildContext context, {
    required InboxMessage message,
  }) {
    return AppBottomSheet.show<TaskDraft>(
      context,
      title: '转为任务',
      // 副标题给完整来源（应用 · 群名 · 发送人）：用户确认建任务时就能看清
      // 这条任务将来会挂在哪条来源下，而不是建完才在卡片上看到。
      subtitle: '${message.origin.compactLabel} · ${message.receivedLabel}',
      child: ConvertToTaskSheet(message: message),
    );
  }

  /// 预填任务名：去掉「【教务通知】」「学习委员：」这类来源前缀，剩下的就是
  /// 任务本身。纯字符串规则，可预测、可测试，也不会凭空生成内容。
  static String suggestTitle(InboxMessage message) {
    String text = message.summary.trim();
    // 【来源】前缀
    text = text.replaceFirst(RegExp(r'^【[^】]{0,12}】\s*'), '');
    // 「某某：」前缀，仅当冒号前不超过 8 个字时才当说话人处理，
    // 否则「19:30 到期」这种时间会被误切。
    text = text.replaceFirst(RegExp(r'^[^：:]{1,8}[：:]\s*'), '');
    text = text.trim();
    return text.isEmpty ? message.summary.trim() : text;
  }

  /// 演示用的分类猜测：纯关键词命中，命中不了就归到「个人计划」。
  ///
  /// 第十一轮删掉了原来的「课 / 教室 → 课程任务」分支：课程不再是任务分类，
  /// 一条不是作业、不是复习、也不是实验的消息，无论提没提到「课」，
  /// 都按普通个人事务处理。这样「关于第 10 周课程调整的说明」归到个人计划，
  /// 而不是凭空多出一个「课程任务」标签。
  static TaskCategory guessCategory(InboxMessage message) {
    final String text = '${message.summary} ${message.detail}';
    if (text.contains('作业') || text.contains('习题')) {
      return TaskCategory.homework;
    }
    if (text.contains('考试') || text.contains('复习') || text.contains('四级')) {
      return TaskCategory.examReview;
    }
    if (text.contains('实验') || text.contains('报告')) {
      return TaskCategory.labReport;
    }
    return TaskCategory.personal;
  }

  /// 送入 [DueParser] 的原文：优先正文，正文为空时退回标题。
  static String sourceText(InboxMessage message) {
    final String detail = message.detail.trim();
    return detail.isEmpty ? message.summary.trim() : detail;
  }

  @override
  State<ConvertToTaskSheet> createState() => _ConvertToTaskSheetState();
}

class _ConvertToTaskSheetState extends State<ConvertToTaskSheet> {
  late final TextEditingController _title =
      TextEditingController(text: ConvertToTaskSheet.suggestTitle(widget.message));

  /// 打开面板那一刻的识别结果，只在用户没动过时用于说明「根据消息识别」。
  late final DueGuess _guess = DueParser.parse(
    ConvertToTaskSheet.sourceText(widget.message),
    receivedAt: widget.message.receivedAt,
    now: AppClock.now(),
  );

  DateTime? _date;
  int? _hour;
  int? _minute;

  /// 用户是否亲手改过截止时间（改过就不再挂「根据消息识别」的标签）。
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    final DateTime? date = _guess.date;
    if (_guess.recognized && date != null) {
      _date = DateTime(date.year, date.month, date.day);
      if (_guess.hasTime) {
        _hour = _guess.hour;
        _minute = _guess.minute ?? 0;
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  bool get _canSubmit => _title.text.trim().isNotEmpty;

  bool get _hasTime => _hour != null;

  /// 只有日期时返回当天 00:00，配合 [TaskDraft.dueHasTime] 交给数据源。
  DateTime? get _dueAt {
    final DateTime? date = _date;
    if (date == null) {
      return null;
    }
    if (!_hasTime) {
      return DateTime(date.year, date.month, date.day);
    }
    return DateTime(date.year, date.month, date.day, _hour!, _minute ?? 0);
  }

  Future<void> _pickDate() async {
    final DateTime now = AppClock.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _date ?? now,
      firstDate: DateTime(now.year - 1, now.month, now.day),
      lastDate: DateTime(now.year + 3, 12, 31),
      helpText: '选择截止日期',
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
      _edited = true;
    });
  }

  Future<void> _pickTime() async {
    final DateTime now = AppClock.now();
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: _hasTime
          ? TimeOfDay(hour: _hour!, minute: _minute ?? 0)
          : TimeOfDay(hour: now.hour, minute: 0),
      helpText: '选择截止时间',
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
      _edited = true;
    });
  }

  void _clearDue() {
    setState(() {
      _date = null;
      _hour = null;
      _minute = null;
      _edited = true;
    });
  }

  void _submit() {
    final String value = _title.text.trim();
    if (value.isEmpty) {
      return;
    }
    Navigator.of(context).pop(TaskDraft(
      title: value,
      dueAt: _dueAt,
      dueHasTime: _hasTime,
    ));
  }

  /// 截止时间那一行的主文案。
  String get _dueValueLabel {
    final DateTime? date = _date;
    if (date == null) {
      return '未设置截止时间';
    }
    final String day = AppDateUtils.dayOnlyLabel(date, AppClock.now());
    if (!_hasTime) {
      return '$day（未指定时间）';
    }
    return '$day ${AppDateUtils.timeLabel(DateTime(
      date.year,
      date.month,
      date.day,
      _hour!,
      _minute ?? 0,
    ))}';
  }

  /// 第二行说明：这份值是哪儿来的、可不可信。
  String get _dueStatusLabel {
    if (_date == null) {
      if (_edited) {
        return '已清除截止时间，创建后这条任务不设截止。';
      }
      return _guess.note ?? '原文没有可识别的时间，可以手动选择日期和时间。';
    }
    if (_edited) {
      return '已按你的修改保存，创建前可再核对一次。';
    }
    if (_guess.recognized) {
      return '根据消息识别，请核对';
    }
    return '手动选择的时间。';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool fromGuess = !_edited && _guess.evidence != null && _date != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text('原文', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        // 原文照抄，不改写、不摘要：用户要能对照自己改的任务名和截止时间。
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.l),
          decoration: BoxDecoration(
            color: palette.surfaceAlt,
            borderRadius: AppRadius.cardBorder,
            border: Border(
              left: BorderSide(color: palette.brand, width: 3),
            ),
          ),
          // 接收时间已经写在面板副标题里，这里不再重复一遍。
          child: Text(
            widget.message.detail,
            style: AppTypography.body(context).copyWith(
              color: palette.textSecondary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('任务名称', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        AppTextField(
          controller: _title,
          hintText: '任务名称不能为空',
          prefixIcon: Icons.edit_outlined,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('截止时间', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.l),
          decoration: BoxDecoration(
            color: palette.surfaceAlt,
            borderRadius: AppRadius.cardBorder,
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    _date == null
                        ? Icons.event_busy_outlined
                        : (_hasTime
                            ? Icons.event_available_outlined
                            : Icons.event_outlined),
                    size: AppSpacing.iconSmall + 2,
                    color: _date == null ? palette.textHint : palette.brandInk,
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _dueValueLabel,
                          style: AppTypography.bodyStrong(context),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _dueStatusLabel,
                          style: AppTypography.caption(context).copyWith(
                            color: (!_edited && _guess.recognized && _date != null)
                                ? palette.brandInk
                                : palette.textHint,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (fromGuess) ...<Widget>[
                const SizedBox(height: AppSpacing.s),
                Text(
                  '识别依据：「${_guess.evidence}」',
                  style: AppTypography.caption(context),
                ),
              ],
              if (_date != null && !_edited && !_guess.hasTime) ...<Widget>[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '原文没有写具体几点，这里只填日期，需要的话自己补一个时间。',
                  style: AppTypography.caption(context),
                ),
              ],
              const SizedBox(height: AppSpacing.m),
              Wrap(
                spacing: AppSpacing.s,
                runSpacing: AppSpacing.s,
                children: <Widget>[
                  _DueAction(
                    label: _date == null ? '选择日期' : '修改日期',
                    icon: Icons.event_outlined,
                    onPressed: _pickDate,
                  ),
                  _DueAction(
                    // 没有日期时不允许单独选时间：那样又会替用户猜一个日期。
                    label: _hasTime ? '修改时间' : '添加时间',
                    icon: Icons.schedule_rounded,
                    onPressed: _date == null ? null : _pickTime,
                  ),
                  if (_date != null)
                    _DueAction(
                      label: '清除',
                      icon: Icons.close_rounded,
                      onPressed: _clearDue,
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Row(
          children: <Widget>[
            Expanded(
              child: SecondaryButton(
                label: '取消',
                height: AppSpacing.smallButtonHeight + 4,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: PrimaryButton(
                label: '创建演示任务',
                height: AppSpacing.smallButtonHeight + 4,
                icon: Icons.task_alt_rounded,
                onPressed: _canSubmit ? _submit : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.m),
        Text(
          '演示逻辑：任务名由消息文本按固定规则整理，截止时间由本地时间写法规则识别，'
          '两者都可以改；不调用在线服务，也没有接入本地 AI。创建的任务只存在内存里，'
          '退出应用后不保存。',
          style: AppTypography.caption(context),
        ),
      ],
    );
  }
}

/// 截止时间那一排小按钮（浅底 + 品牌色文字，退居次要位置）。
class _DueAction extends StatelessWidget {
  const _DueAction({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: Material(
        color: enabled ? palette.brandSoft : palette.surfaceMuted,
        borderRadius: AppRadius.buttonBorder,
        child: InkWell(
          onTap: onPressed,
          borderRadius: AppRadius.buttonBorder,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.m,
              vertical: AppSpacing.s,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  icon,
                  size: AppSpacing.iconSmall,
                  color: enabled ? palette.brandInk : palette.textHint,
                ),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  label,
                  style: AppTypography.caption(context).copyWith(
                    color: enabled ? palette.brandInk : palette.textHint,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
