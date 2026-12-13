import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/utils/app_clock.dart';
import '../../../data/repositories/repositories.dart';
import '../../../data/notifications/notification_content_policy.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import '../domain/arrangement_classifier.dart';
import '../domain/auto_takeover_gate.dart';
import '../domain/takeover_model_classifier.dart';
import '../../ai_local/data/local_model_runtime.dart';
import '../../ai_cloud/data/cloud_model_store.dart';
import '../../ai_cloud/data/cloud_inference_engine.dart';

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
/// - 按消息身份保存在本机；恢复时必须核对消息仍待处理且原文未改变。
class AiDraft implements AiDraftLike {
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
      durationMinutes: clearDuration
          ? null
          : (durationMinutes ?? this.durationMinutes),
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
/// 规则在应用运行期间处理消息；配置和草稿保存在本机数据库。
/// 应用进程结束后由系统暂存通知，下次启动或恢复时补处理。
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

  /// 开关与模式保存在本地数据库。
  static const String sessionNotice = '接管开关和模式会保存在本机，重新打开应用后恢复。';

  /// 诚实边界：写给用户看的，不许改口。
  ///
  /// 项目五修过一次：原文写「不申请通知权限、不读取真实通知」，在有了系统通知
  /// 收集之后这句话就不成立了（本应用确实会向用户申请「通知使用权」）。
  /// 现在只声明 AI 接管**自己**的边界：它不联网、不调模型，也只处理已经进入
  /// 消息列表的内容——去读通知栏是消息收集那条链路的事，不归它。
  static const String demoBoundary =
      '使用已启用的模型判断消息，并通过规则核对原文；模型不可用时保留待确认，不会自动创建。'
      '只处理已录入的消息，不读取应用内部的聊天记录。';

  bool _enabled = false;
  AiTakeoverMode _mode = AiTakeoverMode.automatic;
  SettingsRepository? _settings;
  static const String _settingsKey = 'ai_takeover_settings_v1';
  static const String _draftsKey = 'ai_takeover_drafts_v1';
  bool _configurationBusy = false;
  Future<void>? _draftSaveTail;
  int _configurationVersion = 0;
  bool _monitoring = false;
  bool _monitorRunning = false;
  bool _monitorRequested = false;
  String? _lastPendingSnapshot;
  Object? _lastProcessingError;
  Future<({int drafted, int converted})>? _runningPass;
  bool get isProcessing => _runningPass != null;
  ({int drafted, int converted})? _lastRunResult;
  ({int drafted, int converted})? get lastRunResult => _lastRunResult;

  /// Most recent asynchronous processing error, without message content.
  Object? get lastProcessingError => _lastProcessingError;

  void startMonitoring() {
    if (_monitoring) return;
    _monitoring = true;
    ArrangementStore.instance.addListener(_onMessagesChanged);
    LocalModelRuntime.controller.addListener(_onModelChanged);
    _takeoverSelectionKey = CloudModelStore.instance.takeoverSelectionKey;
    CloudModelStore.instance.addListener(_onCloudChanged);
    _lastPendingSnapshot = null;
    _onMessagesChanged();
    if (_enabled) unawaited(_restoreModelIfNeeded());
  }

  @visibleForTesting
  CloudApiClient Function()? cloudClientForTest;
  CloudInferenceEngine? _activeCloudEngine;
  Object? _takeoverSelectionKey;
  void _onCloudChanged() {
    final key = CloudModelStore.instance.takeoverSelectionKey;
    if (key == _takeoverSelectionKey) return;
    _takeoverSelectionKey = key;
    _configurationVersion++;
    _modelResults.clear();
    final active = _activeCloudEngine;
    if (active != null) unawaited(active.stopGeneration());
    retryPending();
  }

  bool _lastModelLoaded = false;
  final Map<String, (String, TakeoverModelResult)> _modelResults = {};
  void _onModelChanged() {
    final loaded = LocalModelRuntime.controller.status.usable;
    if (!loaded && _lastModelLoaded) _modelResults.clear();
    if (loaded && !_lastModelLoaded) retryPending();
    _lastModelLoaded = loaded;
  }

  Future<void> _restoreModelIfNeeded() async {
    try {
      await LocalModelRuntime.controller.restoreIfNeeded();
    } catch (_) {
      // Messages remain pending if a model cannot be restored.
    }
  }

  void _onMessagesChanged() {
    if (!_monitoring || !_enabled) return;
    final messages = ArrangementStore.instance.pendingMessages;
    final snapshot = jsonEncode(<Object?>[
      for (final message in messages)
        <Object?>[
          message.messageId,
          message.originalText,
          message.messageSummary,
          message.receivedAt?.toIso8601String(),
          message.notificationRevision,
        ],
    ]);
    if (snapshot == _lastPendingSnapshot) return;
    _lastPendingSnapshot = snapshot;
    _monitorRequested = true;
    if (!_monitorRunning) unawaited(_drainMonitor());
  }

  Future<void> _drainMonitor() async {
    if (_monitorRunning) return;
    _monitorRunning = true;
    try {
      while (_monitoring && _enabled && _monitorRequested) {
        _monitorRequested = false;
        try {
          await runPending();
          if (_lastProcessingError != null) {
            _lastProcessingError = null;
            notifyListeners();
          }
        } catch (error) {
          _lastProcessingError = error;
          notifyListeners();
          // Leave the messages pending. Retry on the next change or resume.
          _lastPendingSnapshot = null;
          _monitorRequested = false;
          break;
        }
      }
    } finally {
      _monitorRunning = false;
    }
  }

  void retryPending() {
    if (!_monitoring || !_enabled) return;
    _lastPendingSnapshot = null;
    _onMessagesChanged();
  }

  void _stopMonitoring() {
    if (_monitoring) {
      ArrangementStore.instance.removeListener(_onMessagesChanged);
      LocalModelRuntime.controller.removeListener(_onModelChanged);
      CloudModelStore.instance.removeListener(_onCloudChanged);
      final active = _activeCloudEngine;
      if (active != null) unawaited(active.stopGeneration());
    }
    _lastModelLoaded = false;
    _monitoring = false;
    _monitorRequested = false;
    _lastPendingSnapshot = null;
  }

  /// Restore settings only; resuming automatic work is a separate operation.
  Future<void> attachSettings(SettingsRepository settings) async {
    final raw = await settings.read(_settingsKey);
    bool enabled = false;
    AiTakeoverMode mode = AiTakeoverMode.automatic;
    if (raw != null) {
      try {
        final data = jsonDecode(raw);
        if (data is! Map || data['enabled'] is! bool) {
          throw const FormatException('invalid AI takeover settings');
        }
        enabled = data['enabled'] as bool;
        mode = AiTakeoverMode.automatic;
      } on FormatException {
        // Invalid settings cannot safely enable automatic actions.
        enabled = false;
        mode = AiTakeoverMode.automatic;
      }
    }
    _settings = settings;
    _configurationVersion++;
    _enabled = enabled;
    _mode = mode;
    _drafts.clear();
    _dismissed.clear();
    {
      final rawDrafts = await settings.read(_draftsKey);
      if (rawDrafts != null) {
        try {
          final data = jsonDecode(rawDrafts);
          if (data is List) {
            for (final entry in data) {
              if (entry is! Map) continue;
              final id = entry['id'];
              if (id is! String) continue;
              final message = ArrangementStore.instance.byMessageId(id);
              if (message == null ||
                  message.messageState != MessageState.pending ||
                  message.arrangementState != ArrangementState.none ||
                  message.originalText != entry['body'] ||
                  message.messageSummary != entry['summary'] ||
                  message.receivedAt?.toIso8601String() != entry['receivedAt'])
                continue;
              if (entry['dismissed'] == true) {
                _dismissed[id] = _messageVersion(message);
                continue;
              }
              if (!enabled) continue;
              final typeName = entry['type'];
              final type = typeName == null
                  ? null
                  : ArrangementType.values
                        .where((e) => e.name == typeName)
                        .firstOrNull;
              if (typeName != null && type == null) continue;
              final confidence = entry['confidence'];
              if (confidence is! num ||
                  entry['title'] is! String ||
                  entry['reason'] is! String)
                continue;
              _drafts[id] = AiDraft(
                messageId: id,
                type: type,
                confidence: confidence.toDouble(),
                title: entry['title'] as String,
                reason: entry['reason'] as String,
                dueAt: entry['dueAt'] is String
                    ? DateTime.tryParse(entry['dueAt'] as String)
                    : null,
                dueHasTime: entry['dueHasTime'] == true,
                durationMinutes: entry['durationMinutes'] is int
                    ? entry['durationMinutes'] as int
                    : null,
                timeEvidence: entry['timeEvidence'] as String?,
                timeNote: entry['timeNote'] as String?,
              );
            }
          }
        } on FormatException {
          // Pending messages remain available and can be classified again.
        } on TypeError {
          // Invalid historical draft data is ignored, never used for conversion.
        }
      }
    }
    notifyListeners();
  }

  Future<void> _saveDrafts() async {
    final settings = _settings;
    if (settings == null) return;
    final list = <Object?>[];
    for (final draft in _drafts.values) {
      final message = ArrangementStore.instance.byMessageId(draft.messageId);
      if (message == null ||
          message.messageState != MessageState.pending ||
          message.arrangementState != ArrangementState.none)
        continue;
      list.add(<String, Object?>{
        'id': draft.messageId,
        'body': message.originalText,
        'summary': message.messageSummary,
        'receivedAt': message.receivedAt?.toIso8601String(),
        'type': draft.type?.name,
        'confidence': draft.confidence,
        'title': draft.title,
        'reason': draft.reason,
        'dueAt': draft.dueAt?.toIso8601String(),
        'dueHasTime': draft.dueHasTime,
        'durationMinutes': draft.durationMinutes,
        'timeEvidence': draft.timeEvidence,
        'timeNote': draft.timeNote,
      });
    }
    for (final entry in _dismissed.entries) {
      final message = ArrangementStore.instance.byMessageId(entry.key);
      if (message == null ||
          message.messageState != MessageState.pending ||
          message.arrangementState != ArrangementState.none ||
          _messageVersion(message) != entry.value)
        continue;
      list.add(<String, Object?>{
        'id': entry.key,
        'body': message.originalText,
        'summary': message.messageSummary,
        'receivedAt': message.receivedAt?.toIso8601String(),
        'dismissed': true,
      });
    }
    final payload = jsonEncode(list);
    final previous = _draftSaveTail ?? Future<void>.value();
    final write = previous.then((_) => settings.write(_draftsKey, payload));
    _draftSaveTail = write.then<void>((_) {}, onError: (Object _) {});
    await write;
  }

  Future<void> _saveConfiguration(bool enabled, AiTakeoverMode mode) async {
    final settings = _settings;
    if (settings != null) {
      await settings.write(
        _settingsKey,
        jsonEncode(<String, Object>{'enabled': enabled, 'mode': mode.name}),
      );
    }
  }

  /// 按 messageId 索引的草稿。Map 天然保证「同一消息只有一份」。
  final Map<String, AiDraft> _drafts = <String, AiDraft>{};
  final Map<String, String> _dismissed = <String, String>{};
  String _messageVersion(Arrangement message) => jsonEncode(<Object?>[
    message.originalText,
    message.messageSummary,
    message.receivedAt?.toIso8601String(),
  ]);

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
  Future<({int drafted, int converted})> enable({AiTakeoverMode? mode}) async {
    if (_configurationBusy) throw StateError('接管设置正在保存');
    _configurationBusy = true;
    try {
      const nextMode = AiTakeoverMode.automatic;
      await _saveConfiguration(true, nextMode);
      final changed = !_enabled || nextMode != _mode;
      if (changed) _configurationVersion++;
      _enabled = true;
      _mode = nextMode;
      if (changed) notifyListeners();
    } finally {
      _configurationBusy = false;
    }
    if (_monitoring) await _restoreModelIfNeeded();
    return runPending();
  }

  Future<void> disable() async {
    if (_configurationBusy) throw StateError('接管设置正在保存');
    if (!_enabled && _drafts.isEmpty) return;
    _configurationBusy = true;
    try {
      await _saveConfiguration(false, _mode);
      _configurationVersion++;
      _enabled = false;
      _drafts.clear();
      notifyListeners();
    } finally {
      _configurationBusy = false;
    }
  }

  Future<void> setMode(AiTakeoverMode mode) {
    if (_mode == AiTakeoverMode.automatic) return Future<void>.value();
    // Keep the synchronous in-memory behavior used without persistence.
    if (_settings == null) {
      _configurationVersion++;
      _mode = AiTakeoverMode.automatic;
      notifyListeners();
      if (_enabled) unawaited(runPending());
      return Future<void>.value();
    }
    return _setModePersistent(mode);
  }

  Future<void> _setModePersistent(AiTakeoverMode mode) async {
    if (_configurationBusy) throw StateError('接管设置正在保存');
    _configurationBusy = true;
    try {
      await _saveConfiguration(_enabled, AiTakeoverMode.automatic);
      _configurationVersion++;
      _mode = AiTakeoverMode.automatic;
      notifyListeners();
    } finally {
      _configurationBusy = false;
    }
    if (_enabled) await runPending();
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
    if (removed) notifyListeners();
    return removed;
  }

  Future<bool> discardDraft(String messageId) async {
    final previous = _drafts.remove(messageId);
    if (previous == null) return false;
    final message = ArrangementStore.instance.byMessageId(messageId);
    if (message != null) _dismissed[messageId] = _messageVersion(message);
    try {
      await _saveDrafts();
      notifyListeners();
      return true;
    } catch (_) {
      _dismissed.remove(messageId);
      _drafts[messageId] = previous;
      rethrow;
    }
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
    if (_dismissed[messageId] == _messageVersion(message)) return null;
    _dismissed.remove(messageId);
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
  Future<({int drafted, int converted})> runPending({DateTime? now}) {
    final running = _runningPass;
    if (running != null) return running;
    final next = _runPendingImpl(now: now);
    _runningPass = next;
    notifyListeners();
    next.then<void>(
      (result) {
        if (identical(_runningPass, next)) {
          _runningPass = null;
          _lastRunResult = result;
          notifyListeners();
        }
      },
      onError: (Object _, StackTrace __) {
        if (identical(_runningPass, next)) {
          _runningPass = null;
          notifyListeners();
        }
      },
    );
    return next;
  }

  Future<({int drafted, int converted})> _runPendingImpl({
    DateTime? now,
  }) async {
    if (!_enabled) {
      return (drafted: 0, converted: 0);
    }
    final ArrangementStore store = ArrangementStore.instance;
    final DateTime at = now ?? AppClock.now();
    final int version = _configurationVersion;
    final selectionAtStart = CloudModelStore.instance.takeoverSelectionKey;

    // 先清掉「已经不再待处理」的草稿：消息被手动转过、被删了、进了回收站。
    // 留着它们会让详情页对一条已处理的消显示「待确认草稿」。
    final Set<String> pendingIds = <String>{
      for (final Arrangement message in store.pendingMessages)
        if (message.messageId != null) message.messageId!,
    };
    final int before = _drafts.length;
    _drafts.removeWhere((String id, AiDraft _) => !pendingIds.contains(id));
    _dismissed.removeWhere((id, _) => !pendingIds.contains(id));
    bool changed = _drafts.length != before;

    int drafted = 0;
    int converted = 0;

    for (final Arrangement message in store.pendingMessages) {
      if (!_enabled ||
          _configurationVersion != version ||
          CloudModelStore.instance.takeoverSelectionKey != selectionAtStart)
        break;
      final String? messageId = message.messageId;
      if (messageId == null) {
        continue;
      }
      if (_dismissed[messageId] == _messageVersion(message)) continue;
      _dismissed.remove(messageId);
      // 回收站里的消息一律不碰（B2 规则：先恢复到清单流程，再谈转换）。
      if (message.isRecycled) {
        continue;
      }
      AiDraft draft = _classifyOf(message, at);
      drafted++;
      TakeoverModelResult? modelResult;
      String? modelFailureReason;
      final cloudConfig = CloudModelStore.instance.takeoverConfig;
      final useCloud = cloudConfig != null;
      final modelUnavailable =
          !CloudModelStore.instance.takeoverUsesLocal && !useCloud;
      final cached = _modelResults[messageId];
      final messageVersion = _messageVersion(message);
      if (modelUnavailable) {
        modelFailureReason = '所选接管模型不可用或未授权，请检查模型设置。';
      } else if (cached != null &&
          cached.$1 == messageVersion &&
          (useCloud || LocalModelRuntime.engine.isLoaded)) {
        modelResult = cached.$2;
      } else {
        try {
          final cloudEngine = useCloud
              ? CloudInferenceEngine(
                  cloudConfig,
                  forTakeover: true,
                  client: cloudClientForTest?.call(),
                )
              : null;
          _activeCloudEngine = cloudEngine;
          try {
            final classifier = TakeoverModelClassifier(
              cloudEngine ?? LocalModelRuntime.engine,
              shouldContinue: () =>
                  _enabled &&
                  _configurationVersion == version &&
                  CloudModelStore.instance.takeoverSelectionKey ==
                      selectionAtStart,
            );
            modelResult = await classifier.classify(message.originalText);
            modelFailureReason = classifier.failureReason;
          } finally {
            if (identical(_activeCloudEngine, cloudEngine))
              _activeCloudEngine = null;
          }
          if (modelResult != null &&
              _enabled &&
              _configurationVersion == version) {
            _modelResults[messageId] = (messageVersion, modelResult);
          }
        } catch (_) {
          modelResult = null;
        }
      }
      if (!_enabled ||
          _configurationVersion != version ||
          CloudModelStore.instance.takeoverSelectionKey != selectionAtStart)
        break;
      final modelType = switch (modelResult?.decision) {
        'task' => ArrangementType.task,
        'exam' => ArrangementType.exam,
        'personal' => ArrangementType.personal,
        _ => null,
      };
      final examTitle = modelType == ArrangementType.exam
          ? RegExp(r'的([^，。！？\s]{2,24}?(?:期末考试|期中考试|考试|考核))')
                .firstMatch(message.originalText)
                ?.group(1)
          : null;
      if (examTitle != null) draft = draft.copyWith(title: examTitle);
      final candidate = draft.copyWith(type: modelType);
      final gateReason = modelType == null
          ? null
          : AutoTakeoverGate.rejectionReason(message, candidate, at);
      final allowed = modelType != null && gateReason == null;
      draft = AiDraft(
        messageId: draft.messageId,
        type: modelType ?? draft.type,
        confidence: draft.confidence,
        title: draft.title,
        reason: modelResult == null
            ? (modelFailureReason ??
                  (useCloud ? '云端模型不可用或识别失败，请核对原文。' : '本地模型未加载或识别失败，请核对原文。'))
            : modelType == null
            ? '未能确定可创建的事项，请核对原文。'
            : !allowed
            ? '$gateReason，请核对原文。'
            : '${useCloud ? '云端' : '本地'}模型判断：${modelResult.decision}；原文依据：${modelResult.evidence}',
        dueAt: draft.dueAt,
        dueHasTime: draft.dueHasTime,
        durationMinutes: draft.durationMinutes,
        timeEvidence: draft.timeEvidence,
        timeNote: draft.timeNote,
      );

      if (_mode == AiTakeoverMode.automatic && modelType != null && allowed) {
        final Arrangement? created = await store.convert(
          messageId,
          type: draft.type!,
          title: draft.title,
          dueAt: draft.dueAt,
          dueHasTime: draft.dueHasTime,
          durationMinutes: draft.durationMinutes,
          location: RegExp(r'(?:在|于)([^，。！？\s]{1,12}?)(?:进行|举行|考试|上课|开会)')
              .firstMatch(message.originalText)
              ?.group(1),
          guard: (current) =>
              _enabled &&
              _mode == AiTakeoverMode.automatic &&
              _configurationVersion == version &&
              CloudModelStore.instance.takeoverSelectionKey ==
                  selectionAtStart &&
              current.originalText == message.originalText &&
              current.messageSummary == message.messageSummary &&
              current.receivedAt == message.receivedAt,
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
      if (!_enabled || _configurationVersion != version) break;
      _drafts[messageId] = draft;
      changed = true;
    }

    if (changed && _enabled && _configurationVersion == version) {
      await _saveDrafts();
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
    final draft = AiDraft.fromResult(message.messageId ?? message.id, result);
    if (message.originalText.trim().isNotEmpty &&
        !message.originalText.contains(draft.title)) {
      return draft.copyWith(
        title: NotificationContentPolicy.summary(
          message.originalText,
          groupName: message.origin?.groupName,
          sender: message.origin?.sender,
          notificationTitle: message.notificationTitle,
        ),
      );
    }
    return draft;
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
    _configurationVersion++;
    _enabled = false;
    _mode = AiTakeoverMode.automatic;
    _drafts.clear();
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    cloudClientForTest = null;
    _draftSaveTail = null;
    _dismissed.clear();
    _modelResults.clear();
    _configurationVersion++;
    _stopMonitoring();
    _runningPass = null;
    _lastProcessingError = null;
    _settings = null;
    _configurationBusy = false;
    _enabled = false;
    _mode = AiTakeoverMode.automatic;
    _drafts.clear();
  }
}
