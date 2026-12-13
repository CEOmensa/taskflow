import 'package:flutter/material.dart';

import '../../../../core/utils/app_clock.dart';
import '../../../../core/utils/date_utils.dart';
import '../../../../design_system/colors.dart';
import '../../../../design_system/components/app_bottom_sheet.dart';
import '../../../../design_system/components/app_buttons.dart';
import '../../../../design_system/components/app_text_field.dart';
import '../../../../design_system/components/message_body_view.dart';
import '../../../../design_system/components/message_origin_view.dart';
import '../../../../design_system/components/status_tag.dart';
import '../../../../design_system/radius.dart';
import '../../../../design_system/spacing.dart';
import '../../../../design_system/typography.dart';
import '../../../../data/attachments/attachment_picker.dart';
import '../../../../data/attachments/attachment_service.dart';
import '../../../quick_add/presentation/picked_image_persistence.dart';
import '../../../quick_add/presentation/widgets/pending_image_section.dart';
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
    this.images = const <PickedImage>[],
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

  /// 用户选好但还没入库的图片（临时明文路径）。
  ///
  /// 面板负责选 / 看 / 移除；调用方在安排拿到稳定 ID 后逐张加密入库。
  /// 部分失败重试时这里只装**还没存上**的那几张。
  final List<PickedImage> images;
}

/// 一次「创建安排 + 保存图片」的结果。
///
/// 数据库写入与文件写入不是同一个事务，所以必须分别记账：
/// [imageReport.failed] 非空表示安排已经存在、但有图没存上。
class ConvertSubmitOutcome {
  const ConvertSubmitOutcome({
    required this.arrangement,
    required this.imageReport,
    this.reusedExisting = false,
  });

  final Arrangement arrangement;
  final PickedImageImportReport imageReport;

  /// true 表示这条消息早已有安排，本次只是补存失败的图片，字段没有被覆盖。
  final bool reusedExisting;

  bool get complete => imageReport.complete;
}

/// 提交阶段的可展示失败。
///
/// 抛这个异常而不是静默返回 false，是为了让面板留在原地、原样保留图片，
/// 用户能看完原因再决定重试还是取消。
class ConvertSubmitFailure implements Exception {
  const ConvertSubmitFailure(this.message);

  final String message;

  @override
  String toString() => 'ConvertSubmitFailure($message)';
}

/// 真正执行写入的回调，由消息域入口提供。
///
/// 面板只负责收集用户确认的内容与展示处理中状态；门禁、数据库写入、
/// 图片加密都由回调完成，结果按 [ConvertSubmitOutcome] 分项汇报。
typedef ConvertSubmitter = Future<ConvertSubmitOutcome> Function(
  ArrangementDraft draft, {
  required bool retryOnlyImages,
});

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
    required this.submit,
    this.preset,
    this.picker,
    this.attachable,
    this.discardTemp,
    this.originMissingSuffix = '未知',
  });

  final InboxMessage message;

  /// 来源块里「缺字段」的说法：手动录入缺的是「未知」，系统通知缺的是
  /// 「未提供」——后者是通知栏本来就没有这一项，不是我们漏填。
  final String originMissingSuffix;

  /// 真正写数据的回调；面板在它返回前一直显示处理中状态。
  final ConvertSubmitter submit;

  /// AI 接管给出的草稿（B7）。非空时用它预填，并在顶部说明这是 AI 预填。
  ///
  /// 为什么不另做一套「AI 确认面板」：类型、日期、时间、耗时、备注的编辑
  /// 规则只能有一份。两套表单最终一定会在「只到日」的语义或耗时校验上分叉。
  final AiDraft? preset;

  /// 选图 / 删临时文件的注入点，与快速添加面板用同一组类型。
  final AttachmentPicker? picker;
  final bool? attachable;
  final DiscardTempFile? discardTemp;

  /// 打开面板；返回写入结果，`null` 表示用户取消。
  ///
  /// 写入开始后返回 null 不代表没写——这时的真实结果由 [ConvertSubmitter]
  /// 落库，面板只在全部图片成功时关闭；详见交付文档里的阶段表。
  static Future<ConvertSubmitOutcome?> show(
    BuildContext context, {
    required InboxMessage message,
    required ConvertSubmitter submit,
    AiDraft? preset,
    AttachmentPicker? picker,
    bool? attachable,
    DiscardTempFile? discardTemp,
    String originMissingSuffix = '未知',
  }) {
    return AppBottomSheet.show<ConvertSubmitOutcome>(
      context,
      title: '转为清单',
      subtitle: '${message.origin.compactLabel} · ${message.receivedLabel}',
      child: ConvertToArrangementSheet(
        message: message,
        submit: submit,
        preset: preset,
        picker: picker,
        attachable: attachable,
        discardTemp: discardTemp,
        originMissingSuffix: originMissingSuffix,
      ),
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
    text: _preset?.durationMinutes == null
        ? ''
        : '${_preset!.durationMinutes! ~/ 60}',
  );
  late final TextEditingController _minutes = TextEditingController(
    text: _preset?.durationMinutes == null
        ? ''
        : '${_preset!.durationMinutes! % 60}',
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

  /// 待选图片区（与快速添加共用同一份实现）。
  final GlobalKey<PendingImageSectionState> _imageKey =
      GlobalKey<PendingImageSectionState>();

  /// 提交期间锁住按钮和返回键，挡住重复提交。
  bool _submitting = false;

  /// 写入失败或图片部分失败时留在面板里的说明，用户可重试或取消。
  String? _submitError;

  /// 已经落库的安排 + 没存上的图片；用户点取消时要如实交代。
  ConvertSubmitOutcome? _lastOutcome;

  List<PickedImage> get _images =>
      _imageKey.currentState?.images ?? const <PickedImage>[];

  bool get _picking => _imageKey.currentState?.picking ?? false;

  bool get _canAttach =>
      widget.attachable ?? AttachmentService.maybeRuntime != null;

  void _onImagesChanged() {
    if (mounted) {
      setState(() {});
    }
  }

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

  bool get _canSubmit =>
      _title.text.trim().isNotEmpty && !_submitting && !_picking;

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

  Future<void> _submit() async {
    if (!_canSubmit) {
      return;
    }
    final String value = _title.text.trim();
    final int? duration = _readDuration();
    if (_durationError != null) {
      setState(() {});
      return;
    }
    // 校验全过才上锁；写入期间按钮禁用、返回键拦住，连续点不会排两次提交。
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final ConvertSubmitOutcome outcome = await widget.submit(
        ArrangementDraft(
          type: _type,
          title: value,
          dueAt: _dueAt,
          dueHasTime: _hasTime,
          durationMinutes: duration,
          note: _note.text.trim(),
          images: _images,
        ),
        // 已有安排、只剩图片没存上时，二次提交只补图，不重跑建安排。
        retryOnlyImages: _lastOutcome != null,
      );
      if (!mounted) {
        // 面板已被关掉：写入由回调负责完成，这里不再碰 UI。
        return;
      }
      if (outcome.complete) {
        // 全部图片都已入库，临时明文所有权已转移给附件服务。
        _imageKey.currentState?.handOff();
        Navigator.of(context).pop(outcome);
        return;
      }
      final PickedImageImportReport report = outcome.imageReport;
      final String which = report.failed.length == 1
          ? '第 ${report.failed.single + 1} 张'
          : '第 ${report.failed.map((int i) => i + 1).join('、')} 张';
      // 成功的图已经入库、临时明文已删；只剩失败项留在待选列表里可重试。
      // 已入库那几张的临时明文已由 importPickedImages 删除，别再删第二次；
      // 失败那几张保留在待选列表里供重试。
      _imageKey.currentState?.keepOnly(report.failed, discardDropped: false);
      setState(() {
        _submitting = false;
        _lastOutcome = outcome;
        _submitError =
            '${outcome.reusedExisting ? '这条消息已有安排，本次只补存未保存的图片（名称和时间不会改）；' : '安排已创建；'}'
            '但$which图片没存上（共 ${report.imported.length + report.failed.length} 张）：'
            '${report.firstError ?? '请重试'}。'
            '可以点「重试保存图片」只补这几张，或点取消结束。';
      });
    } on ConvertSubmitFailure catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _submitError = error.message;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _submitError = '创建失败，本机数据没有按预期保存，可以重试或取消。';
      });
    }
  }

  void _cancel() {
    final ConvertSubmitOutcome? partial = _lastOutcome;
    if (partial != null && !partial.complete) {
      // 明确交代「安排已经有了，只是有几张图没存上」，不能让用户以为全没了。
      final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
        context,
      );
      final int count = partial.imageReport.failed.length;
      messenger?.showSnackBar(
        SnackBar(
          content: Text('安排已保存，但 $count 张图片没存上；可在安排详情页重新添加。'),
          duration: const Duration(seconds: 5),
        ),
      );
    }
    Navigator.of(context).pop();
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
    return '$day ${AppDateUtils.timeLabel(DateTime(date.year, date.month, date.day, _hour!, _minute ?? 0))}';
  }

  /// 第二行说明：这份值是哪儿来的、可不可信。
  String get _dueStatusLabel {
    if (_date == null) {
      if (_edited) {
        return '已清除时间，创建后这条安排不设时间。';
      }
      return _preset?.timeNote ?? _guess.note ?? '原文没有可识别的时间，可以手动选择日期和时间。';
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
    final String? evidence = _preset != null
        ? _preset!.timeEvidence
        : _guess.evidence;
    final bool fromGuess = !_edited && evidence != null && _date != null;
    // 只到日：原文（或 AI）只给了日期，没有具体几点。
    final bool dateOnly =
        !_edited &&
        _date != null &&
        (_preset != null ? !_preset!.dueHasTime : !_guess.hasTime);
    return PopScope<Object?>(
      // 写入已经开始时拦住系统返回键；失败停在面板里，用户能重试或取消。
      canPop: !_submitting,
      child: Column(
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
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: AppSpacing.iconSmall,
                    color: palette.brandInk,
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Text(
                      '下面是 AI 接管预填的内容。'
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
              border: Border(left: BorderSide(color: palette.brand, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // V2.18：与详情页同一套渲染——有逐条消息就按条列，
                // 让用户在填名称时能看清「这句是谁说的」。
                MessageBodyView(
                  text: widget.message.detail,
                  lines: widget.message.messageLines,
                  extraText: widget.message.notificationExtraText,
                  bodyMerged: widget.message.bodyMerged,
                  linesUnknown: widget.message.messageLinesUnknown,
                  fromNotification: widget.message.hasNotificationDetails,
                  showHeader: false,
                ),
                const SizedBox(height: AppSpacing.s),
                // 完整来源：应用 / 类型 / 群名 / 发送人。建安排时就能看清
                // 它将来会挂在哪条来源下，而不是建完才在卡片上看到。
                MessageOriginBlock(
                  origin: widget.message.origin,
                  labelWidth: 56,
                  // 与详情页同一个口径：系统通知里缺的字段是「系统没给」。
                  missingSuffix: widget.originMissingSuffix,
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
            style: AppTypography.caption(context)
                .copyWith(color: palette.textHint),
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
                      color: _date == null
                          ? palette.textHint
                          : palette.brandInk,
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
                              color:
                                  (!_edited &&
                                      _guess.recognized &&
                                      _date != null)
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
                  keyboardType: const TextInputType.numberWithOptions(
                    signed: true,
                  ),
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
                  keyboardType: const TextInputType.numberWithOptions(
                    signed: true,
                  ),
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
          if (_canAttach) ...<Widget>[
            const SizedBox(height: AppSpacing.l),
            Text('图片（可选）', style: AppTypography.overline(context)),
            const SizedBox(height: AppSpacing.s),
            PendingImageSection(
              key: _imageKey,
              picker: widget.picker,
              discardTemp: widget.discardTemp,
              keyPrefix: 'convert-image',
              onChanged: _onImagesChanged,
            ),
          ],
          const SizedBox(height: AppSpacing.l),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              StatusTag(label: '类型：${_type.label}', tone: StatusTone.brand),
              const StatusTag(label: '保存到本机', tone: StatusTone.neutral),
            ],
          ),
          if (_submitError != null) ...<Widget>[
            const SizedBox(height: AppSpacing.m),
            Text(
              _submitError!,
              style: AppTypography.caption(context)
                  .copyWith(color: palette.dangerInk),
            ),
          ],
          const SizedBox(height: AppSpacing.l),
          Row(
            children: <Widget>[
              Expanded(
                child: SecondaryButton(
                  label: '取消',
                  height: AppSpacing.smallButtonHeight + 4,
                  onPressed: _submitting ? null : _cancel,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: PrimaryButton(
                  label: _submitting
                      ? '正在创建…'
                      : (_lastOutcome == null || _lastOutcome!.complete
                            ? '创建安排'
                            : '重试保存图片'),
                  height: AppSpacing.smallButtonHeight + 4,
                  icon: Icons.playlist_add_check_rounded,
                  onPressed: _canSubmit ? _submit : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          Text(
            '请核对名称和时间。保存后，安排会出现在清单和日历中。',
            style: AppTypography.caption(context),
          ),
        ],
      ),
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
