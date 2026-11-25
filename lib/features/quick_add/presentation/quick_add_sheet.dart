import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../core/utils/date_utils.dart';
import '../../../data/attachments/attachment_picker.dart';
import '../../../data/attachments/attachment_service.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/arrangement.dart';
import '../../../shared/models/task_item.dart';
import '../../ai_takeover/domain/arrangement_classifier.dart';

/// 删掉一张还没入库的临时图片。
///
/// 做成可注入的函数只为一件事：`flutter test` 跑在 FakeAsync 里，真实的
/// 文件 I/O 的 Future 不会完成，界面测试会卡在删除那一步。生产环境用的
/// 仍然是 [deletePickedTempFile]（它会先校验路径确实是我们的临时目录）。
typedef DiscardTempFile = Future<void> Function(String path);

/// 快速添加能创建的三类东西。
///
/// V2.0 初版只开放「任务」，考试标成「未开放」；验收判定这不符合策划案
/// 第八章「任务、考试、个人安排均可通过统一面板创建」。现在三类都真实可写。
///
/// **「任务」只是三类中的一类**，和工作台顶部那个叫「清单」的入口不是一件事：
/// 清单里三类平权，任务只是其中一类。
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
    required this.category,
    this.durationMinutes,
    required this.kind,
    this.dueAt,
    this.dueHasTime = true,
    this.note = '',
    this.images = const <PickedImage>[],
  });

  final String title;

  /// 分类仍会被写入任务（只存数据、界面不再展示，V2.5 起）。
  ///
  /// 面板里已经没有「任务分类」选项，这个值由类型与关键词识别自动决定：
  /// 任务 → 个人计划，考试 → 考试复习，识别到「作业 / 复习 / 实验」时按
  /// [_QuickAddSheetState._guessCategory] 归类。保留它是为了旧数据与将来的
  /// 分类视图，不是为了给用户看。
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
  /// 用户想补一句「带计算器」也只能依赖详情页；当时那里还没有可用的编辑入口。
  /// 现在这里是真字段（详情页的「编辑」自 V2.4 起已可用），空着就是空着，
  /// 不塞系统文案。
  final String note;

  /// 保存前选好、但**还没入库**的图片（V2.10）。
  ///
  /// 这些是选图器给出的**临时明文路径**，只有安排真正写进数据库、拿到稳定
  /// ID 之后才由 [openQuickAdd] 交给附件服务加密入库。责任划分很清楚：
  /// - 面板负责「选、看、移除」，并在用户取消时删掉临时文件；
  /// - 调用方负责「安排落库 → 逐张加密入库 → 删临时文件 → 如实汇报」。
  ///
  /// 这样面板不必知道附件服务，测试里塞一个假 picker 就能覆盖全部状态。
  final List<PickedImage> images;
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
    this.showKindSelector,
    this.submitLabel,
    this.editingTask,
    this.editingArrangement,
    this.picker,
    this.attachable,
    this.discardTemp,
  });

  /// 打开时预选的类型。
  ///
  /// 调用方直接带着类型打开面板时预选好，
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
  ///
  /// `null`（默认）= 按模式自动决定：新建显示、编辑不显示。
  /// 回收站的「恢复到清单」是唯一显式传 `true` 的编辑场景——
  /// 那条消息原来的安排可能已经删了，用户要能趁恢复的机会改类型。
  final bool? showKindSelector;

  /// 主按钮文案；`null` 时按模式与类型自动决定。
  ///
  /// 「恢复到清单」需要写「恢复」而不是「保存修改」：这不是在改一条
  /// 已经存在的安排，而是在把它重新做出来。
  final String? submitLabel;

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

  /// 非空表示**编辑这条安排**（B4 起三类通用）。
  ///
  /// 与 [editingTask] 的区别只有两点，其余全部共用：
  /// 1. 预填值来自 [Arrangement]（有类型、有来源），不是 `TaskItem` 投影；
  /// 2. **显示类型三选一**——B4 起清单里三类平权，「把这场考试改成个人安排」
  ///    是一件正常的事，不该被藏起来。
  ///
  /// 两个字段互斥，同时传时以 [editingArrangement] 为准（它信息更全）。
  final Arrangement? editingArrangement;

  /// 选图能力；测试注入用，生产环境走 [PlatformAttachmentPicker]。
  ///
  /// 面板只负责「选出来、看得见、能移除」，加密入库由调用方在安排落库后做。
  final AttachmentPicker? picker;

  /// 是否显示「图片（可选）」这一段。
  ///
  /// 默认按环境判断：附件服务可用（[AttachmentService.maybeRuntime] 非空）
  /// **且**是新建时显示。编辑走的是详情页的「图片附件」区，那里已经能加、
  /// 能看大图、能删，面板里再来一套会变成两个入口两套逻辑。
  ///
  /// 测试需要在不带数据库的环境里验证这段界面时显式传 `true`。
  final bool? attachable;

  /// 删临时图片的方式；测试注入用，生产环境走 [deletePickedTempFile]。
  final DiscardTempFile? discardTemp;

  /// 是否处于编辑模式。
  bool get isEditing => editingArrangement != null || editingTask != null;

  /// 打开面板。返回 null 表示用户取消。
  static Future<QuickAddResult?> show(
    BuildContext context, {
    QuickAddKind initialKind = QuickAddKind.task,
    String initialTitle = '',
    String title = '快速添加',
    bool? showKindSelector,
    String? submitLabel,
    String? subtitle,
    TaskItem? editingTask,
    Arrangement? editingArrangement,
    AttachmentPicker? picker,
    bool? attachable,
    DiscardTempFile? discardTemp,
  }) {
    final bool editing = editingTask != null || editingArrangement != null;
    return AppBottomSheet.show<QuickAddResult>(
      context,
      title: title,
      subtitle: subtitle ??
          (editing
              ? '改完点保存，清单、详情和日历会一起更新'
              : '一句话说清楚就行，识别不了的部分你还能手动改'),
      child: QuickAddSheet(
        initialKind: initialKind,
        initialTitle: initialTitle,
        title: title,
        showKindSelector: showKindSelector,
        submitLabel: submitLabel,
        editingTask: editingTask,
        editingArrangement: editingArrangement,
        picker: picker,
        attachable: attachable,
        discardTemp: discardTemp,
      ),
    );
  }

  @override
  State<QuickAddSheet> createState() => _QuickAddSheetState();
}

class _QuickAddSheetState extends State<QuickAddSheet> {
  /// 编辑模式下要改的那条任务；空表示不是在编辑任务。
  TaskItem? get _editing => widget.editingTask;

  /// 编辑模式下要改的那条安排（B4，三类通用）。
  ///
  /// 两者互斥；同时存在时以它为准——它带类型，能预选正确的类型胶囊。
  Arrangement? get _editingArrangement => widget.editingArrangement;

  /// 「识别判不了类型」时必须把三选一露出来。
  ///
  /// 判不了就不保存——不能拿默认的「任务」当兜底，那正是旧实现的毛病：
  /// 「明天晚上和同学吃饭」被写成任务，用户以为系统判错了，其实系统
  /// 根本没判。现在宁可多问一句。
  bool get _needsKindChoice =>
      !widget.isEditing && _result != null && _kind == null;

  /// 类型三选一到底显不显示。
  ///
  /// - 判不了类型时**强制显示**（否则用户没法保存，也没有「其他」可选）；
  /// - 显式传值优先（回收站的「恢复到清单」传 true）；
  /// - 编辑**安排**时显示：三类平权，改类型是正常操作；
  /// - 编辑**任务**（旧入口）时隐藏：那条路径本来就是任务页进来的。
  bool get _showKinds =>
      _needsKindChoice ||
      (widget.showKindSelector ??
          (_editingArrangement != null ? true : !widget.isEditing));

  late final TextEditingController _text = TextEditingController(
    text: _editing?.title ??
        _editingArrangement?.arrangementTitle ??
        widget.initialTitle,
  );
  late final TextEditingController _note = TextEditingController(
    text: _editing?.note ?? _editingArrangement?.note ?? '',
  );

  /// 打开时的类型：编辑安排就按它原来的类型，否则用调用方指定的。
  ///
  /// **可空**：识别判不了类型时置空，界面会要求用户自己选一个。
  ///
  /// 默认值（[QuickAddSheet.initialKind]，通常是「任务」）只是**起点**，
  /// 不等于用户的选择——见 [_kindPicked]。
  late QuickAddKind? _kind =
      _kindOf(_editingArrangement?.arrangementType) ?? widget.initialKind;

  /// 用户是否**亲手点过**类型胶囊（或从「添加考试」这类入口带着类型进来）。
  ///
  /// 这条标志是「用户手动选择优先」的唯一依据：
  /// - `false`：识别结果可以覆盖类型（默认的「任务」不算选择）；
  /// - `true`：识别结果**不能**静默覆盖，只在提示里说明分歧。
  ///
  /// 从「添加考试」这类入口带着类型进来时算 `true`——用户点的按钮就写着
  /// 「考试」，那不是默认值，是他已经选过的。
  late bool _kindPicked = widget.initialKind != QuickAddKind.task;

  late TaskCategory _category =
      _editing?.category ?? _categoryOf(_kind ?? widget.initialKind);

  late int? _duration =
      _editing?.durationMinutes ?? _editingArrangement?.durationMinutes;

  /// 是否展开了「小时 + 分钟」输入。
  bool _editingDuration = false;

  /// 主按钮是否已经提交过一次（项目二收口）。
  ///
  /// 面板 pop 之后手势识别器通常已销毁，但快速双击仍可能在 pop 前排队到第二次
  /// `_submit`。这里挡住第二次，保证一次点击最多生成一条记录；写入本身由
  /// [openQuickAdd] / `openEditTask` / `openEditArrangement` 串行 await。
  bool _submitting = false;

  /// 保存前选好的图片（临时明文，未入库）。
  final List<PickedImage> _images = <PickedImage>[];

  /// 正在弹选图器：期间按钮禁点，避免连点弹出两个系统界面。
  bool _picking = false;

  /// 图片是否已经交给调用方。
  ///
  /// true 表示 [_submit] 已把它们放进了 [QuickAddResult]，**临时文件的所有权
  /// 转移给了调用方**，dispose 不能删；false 表示用户取消了这次创建，
  /// 留在列表里的临时明文必须由面板自己清掉。
  bool _handedOff = false;

  AttachmentPicker get _picker => widget.picker ?? PlatformAttachmentPicker();

  DiscardTempFile get _discardTemp =>
      widget.discardTemp ?? deletePickedTempFile;

  /// 是否显示「图片（可选）」这一段。见 [QuickAddSheet.attachable]。
  bool get _canAttach =>
      widget.attachable ??
      (!widget.isEditing && AttachmentService.maybeRuntime != null);

  /// 耗时输入的错误提示；同一时刻只显示一条，不把两个输入框各自撑高。
  String? _durationError;

  late final TextEditingController _hoursController = TextEditingController();
  late final TextEditingController _minutesController = TextEditingController();

  late DateTime? _dueAt = _editing?.dueAt ?? _editingArrangement?.dueAt;
  late bool _dueHasTime =
      _editing?.dueHasTime ?? _editingArrangement?.dueHasTime ?? true;

  static QuickAddKind? _kindOf(ArrangementType? type) {
    switch (type) {
      case ArrangementType.exam:
        return QuickAddKind.exam;
      case ArrangementType.task:
        return QuickAddKind.task;
      case ArrangementType.personal:
        return QuickAddKind.personal;
      case null:
        return null;
    }
  }

  static TaskCategory _categoryOf(QuickAddKind kind) {
    switch (kind) {
      case QuickAddKind.task:
        return TaskCategory.personal;
      case QuickAddKind.exam:
        return TaskCategory.examReview;
      case QuickAddKind.personal:
        return TaskCategory.personal;
    }
  }

  /// 上一次识别用的原文。用来判断「原文变了但没重新识别」。
  String _parsedFrom = '';

  /// 上一次识别的完整结果（类型 + 时间 + 理由）。
  ///
  /// 面板**不再自己解析一遍**：类型、时间、耗时全部来自
  /// [ArrangementClassifier]。AI 接管用的是同一个分类器——两套规则迟早会
  /// 分叉，分叉之后同一条消息在消息页判成任务、在快速添加判成个人安排，
  /// 用户没有任何办法解释这件事。
  ClassificationResult? _result;

  String _guessNote = '还没有识别：点右侧「识别」，或者自己选日期。';

  @override
  void dispose() {
    // 用户取消创建时，选好的图片还只是私有缓存里的**明文临时文件**。
    // 不在这里删，它们就会一直留到下次启动的 sweepCache（且只清 1 小时前的）。
    // 已经交给调用方的不在此列：那时删掉就等于把要入库的图弄丢了。
    if (!_handedOff) {
      for (final PickedImage image in _images) {
        unawaited(_discardTemp(image.path));
      }
    }
    _text.dispose();
    _note.dispose();
    _hoursController.dispose();
    _minutesController.dispose();
    super.dispose();
  }

  /// 选一张图，加入待保存列表（可以逐次添加多张）。
  Future<void> _pickImage() async {
    if (_picking) {
      return;
    }
    setState(() => _picking = true);
    try {
      final PickedImage? picked = await _picker.pickImage();
      // 用户在系统界面按返回：不是失败，不弹提示、不改任何状态。
      if (picked == null) {
        return;
      }
      if (!mounted) {
        // 面板已经关掉：这张图没人要了，立刻删掉临时明文。
        unawaited(_discardTemp(picked.path));
        return;
      }
      setState(() => _images.add(picked));
    } on AttachmentPickerException catch (error) {
      if (mounted) {
        AppFeedback.message(context, error.message);
      }
    } catch (_) {
      // 兜底不透底层异常原文（可能带路径）。
      if (mounted) {
        AppFeedback.message(context, '没能添加这张图片，请重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _picking = false);
      }
    }
  }

  /// 移除一张还没保存的图：立刻删临时文件，不等保存。
  void _removeImage(int index) {
    final PickedImage removed = _images.removeAt(index);
    setState(() {});
    unawaited(_discardTemp(removed.path));
  }

  /// 展开耗时输入，并用当前值预填（没有值就留空）。
  void _startDurationEdit() {
    final int? current = _duration;
    _hoursController.text = current == null ? '' : '${current ~/ 60}';
    _minutesController.text = current == null ? '' : '${current % 60}';
    setState(() {
      _editingDuration = true;
      _durationError = null;
    });
  }

  /// 收起输入但**不改**已保存的耗时。用户的「取消」就是取消。
  void _cancelDurationEdit() {
    setState(() {
      _editingDuration = false;
      _durationError = null;
    });
  }

  /// 清空耗时：真的是「未设置」，不是回到某个默认值。
  void _clearDuration() {
    _hoursController.clear();
    _minutesController.clear();
    setState(() {
      _duration = null;
      _editingDuration = false;
      _durationError = null;
    });
  }

  /// 校验并提交耗时输入。返回是否成功。
  ///
  /// 为什么要返回 bool：[_submit] 会在用户没点「确定」就直接提交时先调它，
  /// 校验不过就**不能保存任务**——否则用户填了 99 小时、界面报错，任务却
  /// 带着一个他没确认过的耗时进列表，比不填更糟。
  bool _commitDuration() {
    final String rawHours = _hoursController.text.trim();
    final String rawMinutes = _minutesController.text.trim();

    // 两格都空 = 未设置，合法。
    if (rawHours.isEmpty && rawMinutes.isEmpty) {
      setState(() {
        _duration = null;
        _editingDuration = false;
        _durationError = null;
      });
      return true;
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
      // 「不设耗时」只在**已经有耗时**的时候出现（那时才有东西可清）。
      // 新建任务时屏幕上没有这个按钮，提示就不能指着它说。
      error = _duration == null
          ? '至少填 1 分钟；两格都留空就是不设耗时'
          : '至少填 1 分钟，或点「不设耗时」';
    }
    if (error != null) {
      setState(() => _durationError = error);
      return false;
    }

    setState(() {
      _duration = hours! * 60 + minutes!;
      _editingDuration = false;
      _durationError = null;
    });
    return true;
  }

  /// 跑一次识别：类型、时间、耗时一起出来。
  ///
  /// 三件事的优先级是固定的：
  /// 1. **用户亲手选过类型** → 识别只解释，不改类型；
  /// 2. 没选过 → 类型跟着识别走（识别判不了就清空，交给用户选）；
  /// 3. 时间永远是识别结果覆盖——面板没有「用户手选的截止时间」这种
  ///    需要保护的状态，用户改过时间再点识别，就是想让识别重新给一次。
  void _parse() {
    final String raw = _text.text.trim();
    if (raw.isEmpty) {
      AppFeedback.message(context, '先写一句话，例如「明天下午 3 点交高数作业」');
      return;
    }
    final DateTime now = AppClock.now();
    final ClassificationResult result = ArrangementClassifier.classify(
      text: raw,
      summary: raw,
      receivedAt: now,
      now: now,
    );
    setState(() {
      _parsedFrom = raw;
      _result = result;
      _category = _categoryFor(raw, result.type);

      if (result.dueAt != null) {
        _dueAt = result.dueAt;
        _dueHasTime = result.dueHasTime;
        _guessNote = result.timeEvidence == null
            ? '识别到时间，已填进下面的日期/时间。'
            : '识别到「${result.timeEvidence}」，已填进下面的日期/时间，请核对。';
        if (result.timeNote != null) {
          _guessNote = '$_guessNote ${result.timeNote}';
        }
      } else {
        _guessNote = result.timeNote ??
            '这句话里没有能落到具体某一天的时间，日期先留空——我不会替你编一个。';
      }

      // 类型：只有用户没亲手选过，识别才有权改。
      if (!_kindPicked) {
        _kind = _kindOf(result.type);
      }
    });
  }

  /// 按识别出的类型决定要不要写的旧分类（只存数据，界面不再展示）。
  TaskCategory _categoryFor(String text, ArrangementType? type) {
    switch (type) {
      case ArrangementType.exam:
        return TaskCategory.examReview;
      case ArrangementType.task:
        return _guessCategory(text);
      case ArrangementType.personal:
      case null:
        return TaskCategory.personal;
    }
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
    if (_submitting) {
      return;
    }
    final String title = _text.text.trim();
    final QuickAddKind? kind = _kind;
    if (kind == null) {
      // 识别判不了类型时必须让用户自己选：三类是写进中央 Store 的
      // `arrangementType`，没有第四种「未分类」可写。
      AppFeedback.message(context, '先选一个类型：考试 / 任务 / 个人安排');
      return;
    }
    if (title.isEmpty) {
      // 名称是唯一必填项。提示语不写「先写一句话」：从清单页的「添加安排」
      // 进来时用户面对的就是一个名称输入框，说「一句话」会让他以为走错了。
      AppFeedback.message(
        context,
        kind == QuickAddKind.task ? '先填任务名称再保存' : '先填安排名称再保存',
      );
      return;
    }
    // 耗时输入还开着就先校验：不通过就不保存——否则用户看到报错，
    // 任务却带着一个他没确认过的值进了列表。
    if (_editingDuration && !_commitDuration()) {
      return;
    }
    // 校验全部通过才上锁：校验失败时面板还在，用户可以改完再提交。
    _submitting = true;
    // 图片所有权移交：从这里开始临时文件由 openQuickAdd 负责加密入库并清理，
    // dispose 不能再删。
    _handedOff = true;
    Navigator.of(context).pop(
      QuickAddResult(
        title: title,
        category: _category,
        durationMinutes: _duration,
        kind: kind,
        dueAt: _dueAt,
        dueHasTime: _dueAt == null ? true : _dueHasTime,
        note: _note.text.trim(),
        images: List<PickedImage>.unmodifiable(_images),
      ),
    );
  }

  /// 类型那一行的说明。null = 还没识别过，不占地方。
  ///
  /// 三种情形说三句不同的话，别让用户猜「为什么它没变」：
  /// 1. 判不了 → 明确写「无法确定类型，请手动选择」；
  /// 2. 用户手选过、识别想改 → 说明分歧，并写清「保留你的选择」；
  /// 3. 没手选过 → 写识别结论 + 依据。
  String? _kindNote() {
    final ClassificationResult? result = _result;
    if (result == null) {
      return null;
    }
    if (_kindPicked && _kind != null) {
      if (result.type == null) {
        return '识别判不了类型，保留你选的「${_kind!.label}」。想改就点上面的胶囊。';
      }
      if (_kindOf(result.type) != _kind) {
        return '识别更倾向「${result.type!.label}」，你手动选了「${_kind!.label}」，'
            '保留你的选择（想换就点「${result.type!.label}」）。';
      }
      return '识别结果和你选的「${_kind!.label}」一致：${result.reason}';
    }
    if (result.type == null) {
      return '无法确定类型，请手动选择：考试 / 任务 / 个人安排。';
    }
    return '识别为「${result.type!.label}」：${result.reason}';
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    // 识别过、但用户又改了原文 —— 此时结果已经对不上了，必须明确告诉用户
    // 去重新识别，而不是让旧结果静静躺在那儿冒充新结果。
    final bool stale = _result != null && _parsedFrom != _text.text.trim();
    final String note = stale
        ? '原文已修改，点「识别」按新内容重新识别（当前结果仍按上一次的原文）。'
        : _guessNote;
    // 原文一变，类型的判断依据也过期了：这时只留「请重新识别」这一条，
    // 不再显示上一次的类型理由，否则用户会以为类型已经按新原文更新过。
    final String? kindNote = stale ? null : _kindNote();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          widget.isEditing
              ? '修改安排内容，保存后清单与日历一起更新'
              // 三类都能建，标题就别只写「任务或考试」——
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
                    ? (_kind == QuickAddKind.task ? '任务名称' : '安排名称')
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

        if (_showKinds) ...<Widget>[
          _label(context, '类型'),
          if (kindNote != null) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  _kind == null
                      ? Icons.error_outline_rounded
                      : Icons.check_circle_outline_rounded,
                  size: 15,
                  color: _kind == null ? palette.dangerInk : palette.brandInk,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    kindNote,
                    style: AppTypography.caption(context).copyWith(
                      color: _kind == null ? palette.dangerInk : null,
                    ),
                  ),
                ),
              ],
            ),
          ],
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
                    // 点过就算「用户选的」：之后再点识别，结果只解释、
                    // 不覆盖。默认的「任务」不走这里，所以它仍然可被覆盖。
                    _kindPicked = true;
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

        // 任务说「截止」，考试与个人安排说「时间」：后者是被占住的一段，
        // 没有「晚交」这回事，写「截止」会让用户以为要卡点交东西。
        _label(context, _kind == QuickAddKind.task ? '截止' : '时间'),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            _Choice(
              label: _dueAt == null
                  ? (_kind == QuickAddKind.task ? '不设截止时间' : '不设时间')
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
        // 任务与「考试 / 个人安排」的判断口径不同：前者论逾期，后者论
        // 「这段安排什么时候到」。
        Text(
          _dueAt == null
              ? (_kind == QuickAddKind.task
                  ? '不设截止时间：清单显示「未设置截止时间」，永远不会被判成逾期。'
                  : '不设时间：这条安排只留在清单里，不占日历的时间轴。')
              : _dueHasTime
                  ? (_kind == QuickAddKind.task
                      ? '保存后按 '
                          '${AppDateUtils.dayOnlyLabel(_dueAt!, AppClock.now())} '
                          '${_two(_dueAt!.hour)}:${_two(_dueAt!.minute)} 判断是否逾期。'
                      : '保存后按 '
                          '${AppDateUtils.dayOnlyLabel(_dueAt!, AppClock.now())} '
                          '${_two(_dueAt!.hour)}:${_two(_dueAt!.minute)} '
                          '排在日历上，勾完成表示它已经过去了。')
                  : (_kind == QuickAddKind.task
                      ? '只到日：显示「（全天）」，当天之内都算未逾期，过了这一天才变成「已逾期」。'
                      : '只到日：日历上按「全天」显示，不补一个 00:00。'),
          style: AppTypography.caption(context),
        ),
        const SizedBox(height: AppSpacing.l),

        _label(context, '预计耗时'),
        const SizedBox(height: AppSpacing.s),
        if (_editingDuration) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: AppTextField(
                  controller: _hoursController,
                  hintText: '0',
                  labelText: '小时',
                  keyboardType:
                      const TextInputType.numberWithOptions(signed: true),
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Expanded(
                child: AppTextField(
                  controller: _minutesController,
                  hintText: '0',
                  labelText: '分钟',
                  keyboardType:
                      const TextInputType.numberWithOptions(signed: true),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _commitDuration(),
                ),
              ),
            ],
          ),
          if (_durationError != null) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(
              _durationError!,
              style: AppTypography.caption(context)
                  .copyWith(color: palette.dangerInk),
            ),
          ],
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              SecondaryButton(
                label: '确定',
                expand: false,
                height: AppSpacing.smallButtonHeight,
                onPressed: _commitDuration,
              ),
              SecondaryButton(
                label: '取消',
                expand: false,
                height: AppSpacing.smallButtonHeight,
                onPressed: _cancelDurationEdit,
              ),
              if (_duration != null)
                SecondaryButton(
                  // 展开态里仍叫「不设耗时」而不叫「清空」：它紧挨着
                  // 确定 / 取消，写「清空」容易被当成「清空输入框」。
                  // 折叠行另外有一个「清空」，见下面的注释。
                  label: '不设耗时',
                  expand: false,
                  height: AppSpacing.smallButtonHeight,
                  onPressed: _clearDuration,
                ),
            ],
          ),
        ] else ...<Widget>[
          // 折叠态：当前值 + 可选的「清空」+「设置 / 修改」。
          //
          // 「清空」只在**已经设了耗时**时才出现——没设的时候那格写着
          // 「未设置预计耗时」，再放一个清空按钮等于让人去点一个空操作。
          //
          // 这个「清空」与截止时间那一行的「清空」同名，是刻意的：
          // 两行都各有 `_label` 标题（「截止」/「预计耗时」）在上面，
          // 位置也隔着好几行，而一步清掉耗时正是需求要的；
          // 展开态里那个按钮为了避免歧义仍叫「不设耗时」。
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _duration == null
                      ? '未设置预计耗时'
                      : (TaskItem.formatDuration(_duration!) ?? '未设置预计耗时'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(context).copyWith(
                    color: _duration == null
                        ? palette.textHint
                        : palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              if (_duration != null) ...<Widget>[
                SecondaryButton(
                  label: '清空',
                  expand: false,
                  height: AppSpacing.smallButtonHeight,
                  onPressed: _clearDuration,
                ),
                const SizedBox(width: AppSpacing.s),
              ],
              SecondaryButton(
                label: _duration == null ? '设置' : '修改',
                expand: false,
                height: AppSpacing.smallButtonHeight,
                onPressed: _startDurationEdit,
              ),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.xs),
        Text(
          '只决定日历里时间块的长度，不参与逾期判断。不填也能保存。',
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

        // 图片（V2.10）：只有新建时出现。保存前只是私有缓存里的临时明文，
        // 安排落库拿到 ID 之后才加密入库——附件只认安排 ID，没有 ID 谈不上附件。
        if (_canAttach) ...<Widget>[
          const SizedBox(height: AppSpacing.l),
          _label(context, '图片（可选）'),
          const SizedBox(height: AppSpacing.s),
          _imagePickerRow(context, palette),
        ],

        const SizedBox(height: AppSpacing.l),

        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: <Widget>[
            // 任务不再标「分类：个人计划」——V2.5 起分类从界面退役。
            // 考试 / 个人安排仍要标类型：它决定这条记录写进日历的哪一类，
            // 是用户能看懂的实质信息，不是内部分类标签。
            // `_kind == null` 时不标：那时还没选，标「类型：null」既没意义又难看。
            if (_kind != null && _kind != QuickAddKind.task)
              StatusTag(label: '类型：${_kind!.label}', tone: StatusTone.brand),
            const StatusTag(label: '保存到本机', tone: StatusTone.neutral),
          ],
        ),
        const SizedBox(height: AppSpacing.l),

        PrimaryButton(
          label: widget.submitLabel ??
              (widget.isEditing
                  ? '保存修改'
                  : switch (_kind) {
                      // 判不了类型时按钮直接写下一步该做什么，
                      // 比「加入日历」诚实——点了也保存不了。
                      null => '先选类型再保存',
                      QuickAddKind.task => '加入任务列表',
                      QuickAddKind.exam || QuickAddKind.personal => '加入日历',
                    }),
          icon: widget.isEditing ? Icons.check_rounded : Icons.add_rounded,
          onPressed: _submit,
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          widget.isEditing
              ? '保存后立刻更新清单、详情和日历。改错了可以在提示条上撤销；'
                  '改动会写进本机加密数据库，关掉应用再打开也还在。'
              : switch (_kind) {
                  null =>
                    '类型还没定：先在上面选一个，三类都会写进清单，'
                        '有时间的还会出现在日历。'
                        '我不替你默认成任务——猜错了你反而要去改两遍。',
                  QuickAddKind.task =>
                    '保存后清单、今日进度和日历都会立刻变化，'
                        '改动会写进本机加密数据库，关掉应用再打开也还在。',
                  QuickAddKind.exam =>
                    '考试会同时进清单和日历（橙色事件）——清单里要能看到它，'
                        '否则只剩日历时容易漏。勾完成表示这场已经考过。',
                  QuickAddKind.personal =>
                    '个人安排会同时进清单和日历（绿色事件）。它是安排，不是催命符；'
                        '清单里只提醒你「有这么件事」。',
                },
          style: AppTypography.caption(context).copyWith(color: palette.textHint),
        ),
      ],
    );
  }

  /// 图片选择区：还没选时有「添加图片」按钮，选了之后是缩略图 + 继续添加。
  ///
  /// 不设张数上限（详情页也没有），但每张都受既有的 20 MB 单张上限约束——
  /// 那是原生选图层的规则，这里不重复实现也不放宽。
  Widget _imagePickerRow(BuildContext context, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (_images.isEmpty)
          OutlinedButton.icon(
            onPressed: _picking ? null : _pickImage,
            icon: _picking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.add_photo_alternate_outlined, size: 18),
            label: Text(_picking ? '正在读取…' : '添加图片'),
          )
        else
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: <Widget>[
              for (int i = 0; i < _images.length; i++)
                _pendingThumb(context, palette, i),
              _addImageTile(context, palette),
            ],
          ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _images.isEmpty
              ? '可以附上板书、作业截图。图片加密保存在本机，单张不超过 20 MB。'
              : '已选 ${_images.length} 张，保存后才加密入库；点右上角 × 可以移除。',
          style: AppTypography.caption(context),
        ),
      ],
    );
  }

  Widget _pendingThumb(BuildContext context, AppPalette palette, int index) {
    final PickedImage image = _images[index];
    return SizedBox(
      key: Key('quick-add-image-$index'),
      width: 72,
      height: 72,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: ColoredBox(
                color: palette.surfaceMuted,
                child: Image.file(
                  File(image.path),
                  fit: BoxFit.cover,
                  // 测试环境里路径可能是假的：画个占位，不要抛异常把面板打崩。
                  errorBuilder:
                      (BuildContext context, Object error, StackTrace? stack) =>
                          Icon(
                            Icons.image_outlined,
                            color: palette.textSecondary,
                            size: 22,
                          ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            child: Semantics(
              button: true,
              label: '移除第 ${index + 1} 张图片',
              child: InkWell(
                key: Key('quick-add-image-remove-$index'),
                onTap: () => _removeImage(index),
                customBorder: const CircleBorder(),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: palette.background.withValues(alpha: 0.86),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 14,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addImageTile(BuildContext context, AppPalette palette) {
    return SizedBox(
      width: 72,
      height: 72,
      child: Material(
        color: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          onTap: _picking ? null : _pickImage,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (_picking)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  Icons.add_photo_alternate_outlined,
                  size: 20,
                  color: palette.textSecondary,
                ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _picking ? '正在读取' : '再加一张',
                textAlign: TextAlign.center,
                style: AppTypography.caption(context).copyWith(fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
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
