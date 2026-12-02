import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/utils/app_clock.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../domain/arrangement_classifier.dart';

/// AI 接管的两种模式（用户指令第二节）。
///
/// 「模式」不是「状态」：状态只有一个（开 / 关），模式决定开启之后
/// AI 走到哪一步为止。
enum AiTakeoverMode {
  /// 高置信度直接写成正式安排，低置信度留在待处理。
  automatic('全自动'),

  /// 只生成待确认草稿，用户确认后才写。
  confirm('先确认');

  const AiTakeoverMode(this.label);

  final String label;

  /// 一句话解释这个模式会做什么（说明面板里逐条列出）。
  String get description {
    switch (this) {
      case AiTakeoverMode.automatic:
        return '能确定类型的消息直接变成安排，拿不准的留在待处理让你自己选。';
      case AiTakeoverMode.confirm:
        return '先给出待确认的内容，你确认之后才会写进清单。';
    }
  }
}

/// 一条「待确认草稿」（用户指令第七、八节）。
///
/// ## 它不是消息状态
///
/// 草稿是挂在**待处理消息**上的临时数据，不新增 `messageState`，
/// 也不新增 `arrangementState`。所以：
/// - 不进清单、不进概览、不进日历正式区（那些只读 `ArrangementStore`）；
/// - 不改变消息的任何字段（消息仍是 `pending · none`）；
/// - 应用退出即消失，同一消息最多一份（由 [AiTakeoverStore] 的 Map 保证）。
class AiDraft {
  const AiDraft({
    required this.messageId,
    required this.type,
    required this.confidence,
    required this.title,
    required this.reason,
    this.dueAt,
    this.dueHasTime = true,
    this.durationMinutes,
    this.timeEvidence,
    this.timeNote,
  });

  final String messageId;

  /// 识别出的类型。null = 判断不了（低置信度，必须由用户选）。
  final ArrangementType? type;

  final double confidence;
  final String title;

  /// 判定说明：「命中『作业』，按任务处理」或「同时命中两类，无法只归一类」。
  final String reason;

  final DateTime? dueAt;
  final bool dueHasTime;
  final int? durationMinutes;

  /// 时间识别命中的原文片段。
  final String? timeEvidence;

  /// 没识别出时间时的原因。
  final String? timeNote;

  bool get isHighConfidence =>
      type != null && confidence >= ArrangementClassifier.highConfidence;

  /// 给用户看的**规则命中档位**（项目二收口）。
  ///
  /// [confidence] 只是本地关键词规则的分值（`arrangement_classifier.dart`
  /// 按命中条数算出来的），**不是模型概率**。以前把 `92%` 直接摆成「置信度」，
  /// 会被读成「模型有 92% 把握」，属于误导；现在改成档位，不显示精确百分比。
  /// 自动 / 先确认的门槛判断仍用原始 [confidence]，识别结果与用户人工选择权不变。
  String get ruleMatchLabel {
    if (confidence >= ArrangementClassifier.highConfidence) {
      return '命中较多';
    }
    if (confidence >= 0.5) {
      return '命中较少';
    }
    return '几乎没命中';
  }

  /// 是否识别出了类型（false = 低置信度，要用户自己选）。
  bool get hasType => type != null;

  static AiDraft fromResult(String messageId, ClassificationResult result) {
    return AiDraft(
      messageId: messageId,
      type: result.type,
      confidence: result.confidence,
      title: result.title,
      reason: result.reason,
      dueAt: result.dueAt,
      dueHasTime: result.dueHasTime,
      durationMinutes: result.durationMinutes,
      timeEvidence: result.timeEvidence,
      timeNote: result.timeNote,
    );
  }

  AiDraft copyWith({
    ArrangementType? type,
    String? title,
    DateTime? dueAt,
    bool? dueHasTime,
    int? durationMinutes,
    bool clearDueAt = false,
    bool clearDuration = false,
  }) {
    return AiDraft(
      messageId: messageId,
      type: type ?? this.type,
      confidence: confidence,
      title: title ?? this.title,
      reason: reason,
      dueAt: clearDueAt ? null : (dueAt ?? this.dueAt),
      dueHasTime: clearDueAt ? true : (dueHasTime ?? this.dueHasTime),
      durationMinutes:
          clearDuration ? null : (durationMinutes ?? this.durationMinutes),
      timeEvidence: timeEvidence,
      timeNote: timeNote,
    );
  }
}

/// **全局 AI 接管状态**（V2.7 B7）。
///
/// ## 为什么必须是全局单例
///
/// 「我的」和「消息」两个入口控制的是**同一个功能**。各维护一份开关，
/// 结果一定是「我的里开着、消息里显示关着」——这类不一致用户一眼就能看见，
/// 而且没办法解释。所以状态只存在这里，两个页面只读、只通过这里改。
///
/// ## 当前是演示实现（必须如实说）
///
/// - 没有通知监听、没有联网模型、没有持久化；
/// - `enabled` / `mode` 只在本次运行会话里有效，重启后回到「关闭 + 先确认」；
/// - 界面（「我的」卡片、说明面板、消息页入口）都写明了这一点，
///   **不得**声称设置已保存。
///
/// ## 草稿的生命周期
///
/// | 时机 | 草稿 |
/// |---|---|
/// | 开启接管 / 切换模式 / 来了新消息 | 给每条待处理消息生成一份 |
/// | 用户确认并转换成功 | 删除（消息已进已处理，不再需要） |
/// | 用户取消草稿 | 删除（消息仍是待处理） |
/// | 消息被手动转成安排 / 被删除 / 进回收站 | 下次 [runPending] 或 [clearDraft] 时清掉 |
/// | 关闭接管 | 全部清空（关掉了就不该还留着 AI 的判断） |
class AiTakeoverStore extends ChangeNotifier {
  AiTakeoverStore._();

  static final AiTakeoverStore instance = AiTakeoverStore._();

  /// 会话内有效的固定说明。三处界面共用同一句话，避免措辞不一致。
  static const String sessionNotice =
      '当前设置只在本次运行会话内有效，重启应用后恢复为「关闭 · 先确认」。';

  /// 诚实边界：写给用户看的，不许改口。
  ///
  /// 项目五修过一次：原文写「不申请通知权限、不读取真实通知」，在有了系统通知
  /// 收集之后这句话就不成立了（本应用确实会向用户申请「通知使用权」）。
  /// 现在只声明 AI 接管**自己**的边界：它不联网、不调模型，也只处理已经进入
  /// 消息列表的内容——去读通知栏是消息收集那条链路的事，不归它。
  static const String demoBoundary =
      '当前使用本地演示规则：不联网、不调用任何模型，也不会把预设规则说成模型推理。'
      '它只处理已经进入消息列表的内容，不会自己去读通知栏或应用内部的聊天记录。';

  bool _enabled = false;
  AiTakeoverMode _mode = AiTakeoverMode.confirm;

  /// 按 messageId 索引的草稿。Map 天然保证「同一消息只有一份」。
  final Map<String, AiDraft> _drafts = <String, AiDraft>{};

  bool get enabled => _enabled;

  AiTakeoverMode get mode => _mode;

  /// 「已开启」/「已关闭」——两个页面显示同一句话。
  String get statusLabel => _enabled ? '已开启' : '已关闭';

  /// 「已开启 · 先确认」这种完整状态行。
  String get summaryLabel => _enabled ? '已开启 · ${_mode.label}' : '已关闭';

  int get draftCount => _drafts.length;

  AiDraft? draftOf(String messageId) => _drafts[messageId];

  bool hasDraftFor(String messageId) => _drafts.containsKey(messageId);

  // ---------------------------------------------------------------------------
  // 开关与模式
  // ---------------------------------------------------------------------------

  /// 启动接管。已开启时只切模式，不重复清空草稿。
  ///
  /// 返回这一趟处理的结果，调用方据此给一句如实的提示
  /// （「已生成 3 条待确认内容」/「自动加入了 1 条安排」）。
  Future<({int drafted, int converted})> enable({AiTakeoverMode? mode}) {
    final bool changed = !_enabled || (mode != null && mode != _mode);
    _enabled = true;
    if (mode != null) {
      _mode = mode;
    }
    if (changed) {
      notifyListeners();
    }
    // 开启的那一刻就把现有待处理消息过一遍：用户点「启动」之后应当立刻
    // 看到草稿（先确认）或已生成的安排（全自动），而不是等下一次消息到来。
    return runPending();
  }

  /// 关闭接管。草稿一起清掉——开关关着却还挂着「AI 的判断」，那是自相矛盾。
  void disable() {
    if (!_enabled && _drafts.isEmpty) {
      return;
    }
    _enabled = false;
    _drafts.clear();
    notifyListeners();
  }

  void setMode(AiTakeoverMode mode) {
    if (_mode == mode) {
      return;
    }
    _mode = mode;
    notifyListeners();
    if (_enabled) {
      // 从「先确认」切到「全自动」：已经生成过草稿的高置信度消息应当立刻转换。
      unawaited(runPending());
    }
  }

  // ---------------------------------------------------------------------------
  // 草稿
  // ---------------------------------------------------------------------------

  void putDraft(AiDraft draft) {
    _drafts[draft.messageId] = draft;
    notifyListeners();
  }

  /// 丢弃一条草稿。**不动消息本身**：它仍然是待处理。
  bool clearDraft(String messageId) {
    final bool removed = _drafts.remove(messageId) != null;
    if (removed) {
      notifyListeners();
    }
    return removed;
  }

  /// 给一条消息补草稿（详情页打开时兜底：接管是后开的、或草稿被清过）。
  ///
  /// 只在接管开启、且这条消息真的待处理时生成——否则详情页会为一条
  /// 已转化的消息凭空长出一块「AI 建议」。
  AiDraft? ensureDraft(Arrangement message, {DateTime? now}) {
    if (!_enabled) {
      return null;
    }
    final String? messageId = message.messageId;
    if (messageId == null ||
        message.messageState != MessageState.pending ||
        message.arrangementState != ArrangementState.none) {
      return null;
    }
    final AiDraft? existing = _drafts[messageId];
    if (existing != null) {
      return existing;
    }
    final AiDraft draft = _classifyOf(message, now ?? AppClock.now());
    _drafts[messageId] = draft;
    notifyListeners();
    return draft;
  }

  // ---------------------------------------------------------------------------
  // 批量跑一遍
  // ---------------------------------------------------------------------------

  /// 处理当前所有待处理消息，返回（生成草稿数, 自动转换数）。
  ///
  /// 调用时机：开启接管、切换模式、手动导入消息、点「模拟新消息」。
  /// **不在 build 里调**——它会写数据源。
  Future<({int drafted, int converted})> runPending({DateTime? now}) async {
    if (!_enabled) {
      return (drafted: 0, converted: 0);
    }
    final ArrangementStore store = ArrangementStore.instance;
    final DateTime at = now ?? AppClock.now();

    // 先清掉「已经不再待处理」的草稿：消息被手动转过、被删了、进了回收站。
    // 留着它们会让详情页对一条已处理的消显示「待确认草稿」。
    final Set<String> pendingIds = <String>{
      for (final Arrangement message in store.pendingMessages)
        if (message.messageId != null) message.messageId!,
    };
    final int before = _drafts.length;
    _drafts.removeWhere(
      (String id, AiDraft _) => !pendingIds.contains(id),
    );
    bool changed = _drafts.length != before;

    int drafted = 0;
    int converted = 0;

    for (final Arrangement message in store.pendingMessages) {
      final String? messageId = message.messageId;
      if (messageId == null) {
        continue;
      }
      // 回收站里的消息一律不碰（B2 规则：先恢复到清单流程，再谈转换）。
      if (message.isRecycled) {
        continue;
      }
      AiDraft draft = _classifyOf(message, at);
      drafted++;

      if (_mode == AiTakeoverMode.automatic && draft.isHighConfidence) {
        final Arrangement? created = await store.convert(
          messageId,
          type: draft.type!,
          title: draft.title,
          dueAt: draft.dueAt,
          dueHasTime: draft.dueHasTime,
          durationMinutes: draft.durationMinutes,
        );
        if (created != null) {
          // 转换成功：消息已进已处理，草稿没有存在意义了。
          _drafts.remove(messageId);
          converted++;
          changed = true;
          continue;
        }
        // 转换被门禁挡下（理论上不会：这里只处理 pending · none）：
        // 草稿留着，详情页会说明「AI 判断了但没能写入」。
      }
      _drafts[messageId] = draft;
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
    return (drafted: drafted, converted: converted);
  }

  AiDraft _classifyOf(Arrangement message, DateTime now) {
    final ClassificationResult result = ArrangementClassifier.classify(
      text: message.originalText,
      summary: message.messageSummary,
      receivedAt: message.receivedAt ?? now,
      now: now,
      // 群名与发送人传进去只是为了在理由里说清「我们看过来源、但没拿它
      // 替你决定类型」——判定本身只认原文。见分类器的文档注释。
      sender: message.origin?.sender,
      groupName: message.origin?.groupName,
    );
    return AiDraft.fromResult(message.messageId ?? message.id, result);
  }

  // ---------------------------------------------------------------------------
  // 重置
  // ---------------------------------------------------------------------------

  /// 恢复默认：关闭 + 先确认 + 清空草稿。
  ///
  /// 调用方：测试，以及恢复演示种子时（那里连消息一起重置，
  /// 不一起清掉的话，重置后详情页仍会显示上一条消息的 AI 草稿）。
  /// 「我的 → 清理演示数据」入口已于 2026-12-02 撤下，方法本身保留。
  void reset() {
    _enabled = false;
    _mode = AiTakeoverMode.confirm;
    _drafts.clear();
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _enabled = false;
    _mode = AiTakeoverMode.confirm;
    _drafts.clear();
  }
}
