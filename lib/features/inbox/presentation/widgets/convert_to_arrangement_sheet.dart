import 'package:flutter/material.dart';

import '../../../../core/utils/app_clock.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_buttons.dart';
import '../../../../design_system/components/app_text_field.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../shared/models/arrangement.dart';
import '../../../../shared/models/inbox_message.dart';
import '../../../ai_takeover/data/ai_takeover_store.dart';
import '../../../ai_takeover/domain/arrangement_classifier.dart';
import '../../domain/due_parser.dart';

/// 用户在安排设置面板里最终定下的内容。
class ArrangementDraft {
  const ArrangementDraft({
    required this.type,
    required this.title,
    this.dueAt,
    this.dueHasTime = true,
    this.durationMinutes,
    this.note = '',
  });

  final ArrangementType type;
  final String title;

  /// 用户核对过的时间；null 表示不设时间。
  ///
  /// 对「任务」它是截止时刻，对考试 / 个人安排它是开始时刻（同一条数据
  /// 字段，界面按类型换文案）。
  final DateTime? dueAt;

  /// [dueAt] 是否精确到分钟（false = 只知道哪一天）。
  final bool dueHasTime;

  /// 预计耗时（分钟）。null = 未设置，**不补默认值**。
  final int? durationMinutes;

  final String note;
}

/// 「转为清单」的安排设置面板（B3 由 ConvertToTaskSheet 扩展而来）。
///
/// 为什么没并进 QuickAddSheet：这个面板多出三件快速添加没有的东西——
/// 原消息全文、完整来源、以及**按这条消息识别出来的时间依据**
/// （「识别依据：「明天下午五点」」）。并进快速添加要么把这些丢掉，
/// 要么让快速添加在每次新建时都背上一个「原文」参数。
/// 两边共用的部分（三类枚举、截止语义、耗时档位）走同一套模型与文案。
///
/// 四条自我约束（沿用 V2.0 起的规矩）：
/// 1. **不编造时间**。预填值只来自 [DueParser] 的本地规则识别；认不出来、
///    说法冲突、已经过去，一律显示「未设置时间」并说明原因。
/// 2. **日期和时间分开对待**。原文只说「明天交」就只填日期，不补具体时刻。
/// 3. **不假装有 AI**。识别是关键词 + 时间写法的本地正则，面板底部如实写明。
/// 4. 关闭面板（取消 / 返回键 / 点外部）一律返回 null，调用方据此不做任何事。
class ConvertToArrangementSheet extends StatefulWidget {
  const ConvertToArrangementSheet({
    super.key,
    required this.message,
    this.preset,
  });

  final InboxMessage message;

  /// AI 接管给出的草稿（B7）。非空时用它预填，并在顶部说明这是 AI 预填。
  ///
  /// 为什么不另做一套「AI 确认面板」：类型、日期、时间、耗时、备注的编辑
  /// 规则只能有一份。两套表单最终一定会在「只到日」的语义或耗时校验上分叉。
  final AiDraft? preset;

  /// 打开面板；返回用户确认的内容，`null` 表示取消。
  static Future<ArrangementDraft?> show(
    BuildContext context, {
    required InboxMessage message,
    AiDraft? preset,
  }) {
    return AppBottomSheet.show<ArrangementDraft>(
      context,
      title: '转为清单',
      subtitle: '${message.origin.compactLabel} · ${message.receivedLabel}',
      child: ConvertToArrangementSheet(message: message, preset: preset),
    );
  }

  /// 预填名称：去掉「【教务通知】」「学习委员：」这类来源前缀。
  ///
  /// 规则本体在 [ArrangementClassifier.suggestTitle]——分类器用的也是同一份，
  /// 否则「AI 给的名称」和「手动转换给的名称」会不一样。
  static String suggestTitle(InboxMessage message) {
    return ArrangementClassifier.suggestTitle(
      summary: message.summary,
      text: message.detail,
    );
  }

  /// 预选类型：只认「考试」这一类说法，其余一律先按任务。
  ///
  /// 不根据「聚餐 / 生日」猜个人安排：猜错会把一条待办变成不进清单的
  /// 私事，用户再也找不到它。三类胶囊就在上面，改一下成本很低。
  static ArrangementType guessType(InboxMessage message) {
    final String text = sourceText(message);
    if (RegExp(r'考试|补考|期末|测验|监考|考场').hasMatch(text)) {
      return ArrangementType.exam;
    }
    return ArrangementType.task;
  }

  /// 送入 [DueParser] 的原文：优先正文，正文为空时退回标题。
  static String sourceText(InboxMessage message) {
    final String detail = message.detail.trim();
    return detail.isEmpty ? message.summary.trim() : detail;
  }

  @override
  State<ConvertToArrangementSheet> createState() =>
      _ConvertToArrangementSheetState();
}

class _ConvertToArrangementSheetState extends State<ConvertToArrangementSheet> {
  AiDraft? get _preset => widget.preset;

  late final TextEditingController _title = TextEditingController(
    text: (_preset?.title.trim().isNotEmpty ?? false)
        ? _preset!.title.trim()
        : ConvertToArrangementSheet.suggestTitle(widget.message),
  );
  late final TextEditingController _note = TextEditingController();
  late final TextEditingController _hours = TextEditingController(
    text: _preset?.durationMinutes == null ? '' : '${_preset!.durationMinutes! ~/ 60}',
  );
  late final TextEditingController _minutes = TextEditingController(
    text: _preset?.durationMinutes == null ? '' : '${_preset!.durationMinutes! % 60}',
  );

  /// 类型：AI 给了就用 AI 的，没给就按原文里的「考试」说法预选。
  late ArrangementType _type =
      _preset?.type ?? ConvertToArrangementSheet.guessType(widget.message);

  /// 打开面板那一刻的识别结果，只在用户没动过时用于说明「根据消息识别」。
  late final DueGuess _guess = DueParser.parse(
    ConvertToArrangementSheet.sourceText(widget.message),
    receivedAt: widget.message.receivedAt,
    now: AppClock.now(),
  );

  DateTime? _date;
  int? _hour;
  int? _minute;

  /// 用户是否亲手改过时间（改过就不再挂「根据消息识别」的标签）。
  bool _edited = false;

  String? _durationError;

  @override
  void initState() {
    super.initState();
    // AI 草稿优先：它的时间同样来自 [DueParser]，只是取的是「识别那一刻」的
    // 结果，而不是这次打开面板时重算——重算会让草稿里的时间在面板里变样。
    final DateTime? presetDue = _preset?.dueAt;
    if (presetDue != null) {
      _date = DateTime(presetDue.year, presetDue.month, presetDue.day);
      if (_preset!.dueHasTime) {
        _hour = presetDue.hour;
        _minute = presetDue.minute;
      }
      return;
    }
    if (_preset != null) {
      return;
    }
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
    _note.dispose();
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  bool get _canSubmit => _title.text.trim().isNotEmpty;

  bool get _hasTime => _hour != null;

  /// 只有日期时返回当天 00:00，配合 [ArrangementDraft.dueHasTime] 交给数据源。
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
      helpText: '选择日期',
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
      helpText: '选择时间',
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

  /// 把「小时 + 分钟」两格读成分钟数。返回 null 表示校验没过。
  int? _readDuration() {
    final String rawHours = _hours.text.trim();
    final String rawMinutes = _minutes.text.trim();
    if (rawHours.isEmpty && rawMinutes.isEmpty) {
      _durationError = null;
      return null;
    }
    final int? hours = int.tryParse(rawHours.isEmpty ? '0' : rawHours);
    final int? minutes = int.tryParse(rawMinutes.isEmpty ? '0' : rawMinutes);
    String? error;
    if (hours == null || minutes == null) {
      error = '小时和分钟都要填整数';
    } else if (hours < 0 || minutes < 0) {
      error = '预计耗时不能是负数';
    } else if (hours > 12) {
      error = '预计耗时最多 12 小时';
    } else if (minutes > 59) {
      error = '分钟请填 0-59';
    } else if (hours == 0 && minutes == 0) {
      error = '至少填 1 分钟；两格都留空就是不设耗时';
    }
    if (error != null) {
      _durationError = error;
      return null;
    }
    _durationError = null;
    return hours! * 60 + minutes!;
  }

  void _submit() {
    final String value = _title.text.trim();
    if (value.isEmpty) {
      return;
    }
    final int? duration = _readDuration();
    if (_durationError != null) {
      setState(() {});
      return;
    }
    Navigator.of(context).pop(ArrangementDraft(
      type: _type,
      title: value,
      dueAt: _dueAt,
      dueHasTime: _hasTime,
      durationMinutes: duration,
      note: _note.text.trim(),
    ));
  }

  /// 时间那一行的主文案。
  String get _dueValueLabel {
    final DateTime? date = _date;
    if (date == null) {
      return '未设置时间';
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
        return '已清除时间，创建后这条安排不设时间。';
      }
      return _preset?.timeNote ??
          _guess.note ??
          '原文没有可识别的时间，可以手动选择日期和时间。';
    }
    if (_edited) {
      return '已按你的修改保存，创建前可再核对一次。';
    }
    if (_preset != null) {
      return 'AI 预填（本地规则），请核对';
    }
    if (_guess.recognized) {
      return '根据消息识别，请核对';
    }
    return '手动选择的时间。';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final String? evidence =
        _preset != null ? _preset!.timeEvidence : _guess.evidence;
    final bool fromGuess = !_edited && evidence != null && _date != null;
    // 只到日：原文（或 AI）只给了日期，没有具体几点。
    final bool dateOnly =
        !_edited && _date != null && (_preset != null ? !_preset!.dueHasTime : !_guess.hasTime);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (_preset != null) ...<Widget>[
          Container(
            key: const Key('convert-ai-preset'),
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.m),
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: AppRadius.cardBorder,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.auto_awesome_rounded,
                    size: AppSpacing.iconSmall, color: palette.brandInk),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Text(
                    '下面是 AI 接管（本地演示规则）预填的内容。'
                    '类型、名称、日期、时间、耗时都能改，点「创建安排」才会写入。',
                    style: AppTypography.caption(context)
                        .copyWith(color: palette.brandInk, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
        ],
        Text('原消息', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        // 原文照抄，不改写、不摘要：用户要能对照自己填的名称和时间。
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (widget.message.hasRawText)
                Text(
                  widget.message.rawText,
                  style: AppTypography.body(context).copyWith(
                    color: palette.textSecondary,
                  ),
                )
              else
                Text(
                  '暂无原文（这条消息只有摘要）',
                  style: AppTypography.caption(context)
                      .copyWith(color: palette.textHint),
                ),
              const SizedBox(height: AppSpacing.s),
              // 完整来源：应用 / 类型 / 群名 / 发送人。建安排时就能看清
              // 它将来会挂在哪条来源下，而不是建完才在卡片上看到。
              MessageOriginBlock(
                origin: widget.message.origin,
                labelWidth: 56,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('类型', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            for (final ArrangementType type in ArrangementType.values)
              _TypeChoice(
                label: type.label,
                selected: _type == type,
                onTap: () => setState(() => _type = type),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          '类型按原消息里的常见说法预选（提到「考试」就先选考试），可以改。',
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('安排名称', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        AppTextField(
          controller: _title,
          hintText: '安排名称不能为空',
          prefixIcon: Icons.edit_outlined,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('日期与时间', style: AppTypography.overline(context)),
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
                  '识别依据：「$evidence」',
                  style: AppTypography.caption(context),
                ),
              ],
              if (dateOnly) ...<Widget>[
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
        Text('预计耗时（可选）', style: AppTypography.overline(context)),
        const SizedBox(height: AppSpacing.s),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: AppTextField(
                controller: _hours,
                hintText: '0',
                labelText: '小时',
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() => _durationError = null),
              ),
            ),
            const SizedBox(width: AppSpacing.s),
            Expanded(
              child: AppTextField(
                controller: _minutes,
                hintText: '0',
                labelText: '分钟',
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() => _durationError = null),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _durationError ?? '两格都留空就是不设耗时；耗时只影响日历里时间块的长度。',
          style: AppTypography.caption(context).copyWith(
            color: _durationError == null ? null : palette.dangerInk,
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Text('备注（可选）', style: AppTypography.overline(context)),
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
            StatusTag(label: '类型：${_type.label}', tone: StatusTone.brand),
            const StatusTag(
                label: '演示数据 · 退出后不保存', tone: StatusTone.neutral),
          ],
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
                label: '创建安排',
                height: AppSpacing.smallButtonHeight + 4,
                icon: Icons.playlist_add_check_rounded,
                onPressed: _canSubmit ? _submit : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.m),
        Text(
          '确认后这条消息变成已处理，安排同时出现在清单、概览和日历里；'
          '原消息与来源不变，随时能在已处理列表里回看。名称和时间由固定规则'
          '预填，都可以改；不调用在线服务，也没有接入本地 AI。',
          style: AppTypography.caption(context),
        ),
      ],
    );
  }
}

/// 类型三选一的小胶囊。
///
/// 不复用快速添加里的那个私有组件（它在另一个文件里），但视觉与语义完全
/// 一致：选中实心、未选中描边。
class _TypeChoice extends StatelessWidget {
  const _TypeChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          decoration: BoxDecoration(
            color: selected ? palette.brandFill : palette.surface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected ? palette.brandFill : palette.divider,
            ),
          ),
          child: Text(
            label,
            style: AppTypography.bodyStrong(context).copyWith(
              fontSize: 12.5,
              color: selected ? palette.onBrand : palette.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 时间那一排小按钮（浅底 + 品牌色文字，退居次要位置）。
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
