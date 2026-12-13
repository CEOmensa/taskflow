import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../../core/utils/today_aware.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/ai_response_card.dart';
import '../../../design_system/components/app_bottom_sheet.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/radius.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../ai_local/data/local_model_controller.dart';
import '../../ai_local/data/local_model_runtime.dart';
import '../../ai_local/domain/local_inference.dart';
import '../../ai_cloud/data/cloud_model_store.dart';
import '../../ai_cloud/data/cloud_inference_engine.dart';
import '../../ai_cloud/presentation/model_selection_page.dart';
import '../../ai_local/domain/local_model_status.dart';
import '../../tasks/data/demo_task_store.dart';
import '../data/ai_chat_stats.dart';
import '../data/assistant_engine.dart';
import '../data/cloud_assistant_engine.dart';
import '../data/task_commit_service.dart';
import '../domain/assistant_query.dart';
import '../domain/assistant_reply_text.dart';
import '../domain/task_intent_validator.dart';
import '../mock/ai_mock_data.dart';
import '../model/ai_chat_message.dart';
import 'widgets/ai_list_card.dart';
import 'widgets/assistant_message_content.dart';

/// 查询建议最多等多久。
///
/// 事实和卡片已经上屏，模型那句建议只是锦上添花：0.8B 在低端机上生成
/// 一句 60 字的中文要几十秒，没有上限的话用户会一直看到「正在生成建议…」。
/// 超时就停掉推理、如实写「这次没给出建议」，而不是继续扣着界面。
const int querySuggestionTimeoutSeconds = 30;

/// 创建任务推理的硬上限。与建议同为 30 秒：这是唯一会锁输入框的路径，
/// 超时必须让发送箭头恢复，绝不能等模型把完整 JSON 吐完。
const int createTimeoutSeconds = 30;

/// 推理状态机的可观测日志。**只带内部 id 和状态码，绝不带用户原文、
/// 模型内容或任务标题**——真机验收要能证明 stop / native 返回 / Dart 清理
/// 都发生了，但不能靠打印对话内容来换可观测性。
void _trace(String event, String id, [String detail = '']) {
  // ignore: avoid_print
  debugPrint('TFLLM|AI|$event|$id${detail.isEmpty ? '' : '|$detail'}');
}

/// AI 助手页。
///
/// 定位（策划案 2.3）：不是「聊天软件换皮」，而是把 AI 的查询 / 分析 /
/// 计划能力具象成结构化卡片。
///
/// 诚实边界（与策划案 2.3 一致，也写死在界面里）：
/// - 本地模型**可用时**才走真实推理；不可用时退回预设规则，并明写"演示模式"；
/// - 云端模型仅在用户授权后发送相关内容；
/// - 模型给出的写入建议要过校验层，用户明确要求时才写进清单；
/// - 页头/页脚/开场白都跟着真实的四级模型状态走，不伪造"已加载"或"能用"。
class AiAssistantPage extends StatefulWidget {
  const AiAssistantPage({super.key});

  @override
  State<AiAssistantPage> createState() => _AiAssistantPageState();
}

class _AiAssistantPageState extends State<AiAssistantPage>
    with TodayAwareMixin<AiAssistantPage>, WidgetsBindingObserver {
  final DemoTaskStore _store = DemoTaskStore.instance;
  final ScrollController _scroll = ScrollController();
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  final List<AiChatMessage> _messages = <AiChatMessage>[];

  /// 上一轮查询意图与结果。
  ///
  /// 只留一份、只服务一句追问（「我先做哪个」）。追问时按**同一意图重算**
  /// 而不是复活快照：用户可能刚勾掉一条任务，拿旧快照回答就成了假事实。
  AssistantQueryIntent? _lastQueryIntent;
  AssistantQueryResult? _lastQuery;

  Timer? _thinkingTimer;
  Timer? _streamTimer;
  bool _thinking = false;
  bool _followTail = true;
  int _seq = 0;

  /// 每次用户发送分配一个请求号，写入幂等靠它。
  int _reqSeq = 0;

  /// 真实推理是否正在进行。与「演示流式的 _thinking」分开：
  /// 前者期间要显示"停止"，后者是纯动画。
  ///
  /// **只给「创建任务」这一条需要写库的路径用**：它会锁住输入框，直到
  /// 模型返回或 30 秒硬超时。查询卡片的建议不碰这一位，改用每条消息各自的
  /// [SuggestionStatus]，事实一上屏输入框就解锁。
  bool _generating = false;

  /// 原生推理串行门闩。
  ///
  /// 原生层是单线程池 + JNI try_lock，第二次 generate 会拿到 busy；但 Dart 的
  /// `.timeout()` 只让调用方提前走开，底层 Future 仍在跑。若不等它真正结束就
  /// 发下一次，第二次要么失败、要么与上一次抢同一个引擎。所有原生调用都挂到
  /// 这条链上，保证**同一时刻只有一个 generate() 访问引擎**。
  Future<void> _inferenceTail = Future<void>.value();

  /// 把一次原生调用串行化：先等上一条真正收尾，再把本条挂到链尾。
  ///
  /// 返回的是调用方要等的那个 Future；链尾另外吞掉异常，避免一条失败把整条
  /// 队列打断。
  Future<T> _serialize<T>(
    Future<T> Function() action, {
    required Duration timeout,
    required T Function() onTimeout,
    required String traceId,
  }) {
    final Stopwatch queue = Stopwatch()..start();
    final Completer<T> result = Completer<T>();
    final Future<void> actual = _inferenceTail.then((_) async {
      _trace('queue_wait_ms', traceId, '${queue.elapsedMilliseconds}');
      final Future<T> running = Future<T>.sync(action);
      running
          .timeout(timeout, onTimeout: onTimeout)
          .then(result.complete, onError: result.completeError);
      // 调用方可以超时返回，但下一个请求必须等真实推理收尾。
      try {
        await running;
      } catch (_) {
        // 异常已由上面的 Future 传给调用方。
      }
    });
    _inferenceTail = actual;
    return result.future;
  }

  /// 仍在后台生成建议的消息 id。仅用于在发新消息前先把旧推理收干净。
  final Set<String> _pendingSuggestions = <String>{};

  /// 停掉所有在途建议，并等到原生调用真正返回。
  ///
  /// `stop()` 只是置标志；生成循环在 prefill 与每个 decode token 之间检查它。
  /// 这里等的是 `_inferenceTail`，即最后一条原生调用的**真实完成**，而不是
  /// Dart 侧 `.timeout()` 的提前返回。
  Future<void> _drainSuggestions() async {
    if (_pendingSuggestions.isEmpty) {
      return;
    }
    final List<String> ids = _pendingSuggestions.toList(growable: false);
    // 先撤销排队项，防止等待当前推理停止时启动下一条。
    _pendingSuggestions.clear();
    await (_activeEngine ?? _answerEngine).stop();
    await _inferenceTail;
    // 收尾期间这些建议可能已被超时/失败路径标记完成，逐条把仍挂着的
    // 「生成中」改成如实说明；否则气泡会永远停在「正在生成建议…」。
    for (final String id in ids) {
      final int i = _indexOf(id);
      if (i >= 0 && _messages[i].suggesting) {
        _setSuggestionStatus(id, SuggestionStatus.failed);
        _appendToQueryMessage(id, _suggestionNotice('stopped'));
      }
    }
  }

  /// 写入任务的那一层（按请求号幂等）。
  final TaskCommitService _commits = TaskCommitService.usingStore();

  /// 进程级模型控制器，与管理页共享同一份状态。
  final LocalModelController _model = LocalModelRuntime.controller;

  AssistantReplyEngine? _localEngine;
  AssistantReplyEngine? _cloudEngine;
  AssistantReplyEngine? _activeEngine;
  int _cloudVersion = 0;
  Object? _assistantSelectionKey;

  Future<T> _runActive<T>(
    AssistantReplyEngine engine,
    Future<T> Function() run,
  ) async {
    _activeEngine = engine;
    try {
      return await run();
    } finally {
      if (identical(_activeEngine, engine)) _activeEngine = null;
    }
  }

  /// 正在吐字的那条回复。用户在流式过程中打开系统「减少动画」时，
  /// 需要靠它把完整文字与卡片一次性补上，而不是停在半句上。
  AiReply? _activeReply;
  String? _activeMessageId;

  @override
  void initState() {
    super.initState();
    _messages.add(
      AiMockData.greeting(
        now,
        _store.items,
        modelReady: _model.status.usable,
        modelLoaded: _model.status.engineLoaded,
      ),
    );
    _syncGreetingWithModel();
    _reportStats();
    _scroll.addListener(_onScroll);
    _store.addListener(_onStoreChanged);
    _model.addListener(_onModelChanged);
    _assistantSelectionKey = CloudModelStore.instance.assistantSelectionKey;
    CloudModelStore.instance.addListener(_onCloudChanged);
    WidgetsBinding.instance.addObserver(this);
    // 幂等：真的只跑一次冷启动检查。
    // 检查完再看要不要恢复上次留在内存里的模型：进程被系统回收后，
    // 用户回到助手页不应该看到"演示模式"而模型其实只是没被加载回来。
    unawaited(_model.initializeOnce().then((_) => _restoreModelIfNeeded()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_resyncModelAfterResume());
    }
  }

  /// 回到前台：先和原生对账（引擎可能已经被 Activity 销毁释放），
  /// 再按"上次留在内存里"的意图恢复。
  Future<void> _resyncModelAfterResume() async {
    try {
      await _model.resyncWithEngine();
    } catch (error) {
      // 对账失败不该让页面崩：状态保持原样，下一次发送时还会再试。
      debugPrint('恢复前台后模型对账失败：$error');
    }
    if (mounted) {
      await _restoreModelIfNeeded();
    }
  }

  Future<void> _restoreModelIfNeeded() async {
    try {
      await _model.restoreIfNeeded();
    } catch (error) {
      debugPrint('恢复本地模型失败：$error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 开了「减少动画」时不要逐段吐字：直接给完整回复。
    // 放到帧后执行：didChangeDependencies 期间 setState 会打乱本帧的构建。
    if (context.reduceMotion && _streamTimer != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _finishStreaming();
        }
      });
    }
  }

  @override
  void dispose() {
    _thinkingTimer?.cancel();
    _streamTimer?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _input.dispose();
    _inputFocus.dispose();
    _store.removeListener(_onStoreChanged);
    _model.removeListener(_onModelChanged);
    CloudModelStore.instance.removeListener(_onCloudChanged);
    WidgetsBinding.instance.removeObserver(this);
    // 页面被销毁时如果还在推理（创建任务或在途建议），先把原生停掉：
    // 不放任它在后台继续吃 CPU。查询建议也走同一个引擎，必须一起停。
    if (_generating || _pendingSuggestions.isNotEmpty) {
      unawaited((_activeEngine ?? _answerEngine).stop());
    }
    _pendingSuggestions.clear();
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onCloudChanged() {
    final key = CloudModelStore.instance.assistantSelectionKey;
    if (_assistantSelectionKey == key) return;
    _assistantSelectionKey = key;
    _cloudVersion++;
    final active = _activeEngine;
    if (active != null) unawaited(active.stop());
    _cloudEngine = null;
    _onModelChanged();
  }

  void _onModelChanged() {
    if (mounted) {
      setState(_syncGreetingWithModel);
    }
  }

  /// 模型就绪状态变了，开头那句自述也要跟着变。
  ///
  /// 只在"用户还没开口"时改：已经聊过的会话里回头篡改历史消息，等于
  /// 伪造对话记录。改了之后仍要如实——模型没就绪就继续写演示模式。
  void _syncGreetingWithModel() {
    if (_messages.isEmpty || _messages.first.id != 'ai-greeting') {
      return;
    }
    final bool userSpoke = _messages.any(
      (AiChatMessage m) => m.role == AiRole.user,
    );
    if (userSpoke) {
      return;
    }
    _messages[0] = _messages.first.copyWith(
      text: _cloudEnabled
          ? '你好，我是 TaskFlow 助手。云端模型已启用，对话及相关日程摘要将发送至所选服务。'
          : !CloudModelStore.instance.assistantUsesLocal
          ? '所选模型不可用，请重新选择模型。'
          : AiMockData.greetingText(
              now,
              _store.items,
              modelReady: _model.status.usable,
              modelLoaded: _model.status.engineLoaded,
            ),
    );
  }

  /// 把当前会话条数上报给「我的 → 数据管理」。
  ///
  /// 只上报，不共享消息内容：AI 页面的消息仍归页面自己管（流式输出、
  /// 定时器、滚动位置都和它绑着），统计只需要一个数字。
  void _reportStats() {
    AiChatStats.instance.report(_messages.length);
  }

  /// 用户是不是还停在底部。
  ///
  /// 策划案 4.3：用户主动往上翻历史消息时，不能强行把他拽回底部。
  /// 这里留 120px 容差，手指刚离开底部一点点仍然跟随。
  void _onScroll() {
    if (!_scroll.hasClients) {
      return;
    }
    final bool nearBottom =
        _scroll.position.pixels >= _scroll.position.maxScrollExtent - 120;
    if (nearBottom != _followTail) {
      _followTail = nearBottom;
    }
  }

  void _scrollToBottom({bool animate = true}) {
    if (!_followTail || !_scroll.hasClients) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) {
        return;
      }
      final double target = _scroll.position.maxScrollExtent;
      if (animate) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      } else {
        _scroll.jumpTo(target);
      }
    });
  }

  void _newConversation() {
    _cloudEngine = null;
    _thinkingTimer?.cancel();
    _streamTimer?.cancel();
    _activeReply = null;
    _activeMessageId = null;
    // 开新对话前把在途推理停掉：旧消息的建议结果不能再写回新会话。
    if (_generating || _pendingSuggestions.isNotEmpty) {
      unawaited((_activeEngine ?? _answerEngine).stop());
    }
    _pendingSuggestions.clear();
    // 开新对话 = 之前那些 requestId 不再复用，清掉幂等登记。
    // 注意：这不会让"刚才那条已经建过的任务"被重建——只有新的发送
    // 才会带新的 requestId。
    _commits.reset();
    setState(() {
      _thinking = false;
      _generating = false;
      _messages
        ..clear()
        ..add(
          AiMockData.greeting(
            now,
            _store.items,
            modelReady: _model.status.usable,
            modelLoaded: _model.status.engineLoaded,
          ),
        );
      _syncGreetingWithModel();
      _lastQuery = null;
      _lastQueryIntent = null;
    });
    _followTail = true;
    _scrollToBottom(animate: false);
  }

  /// 当前模型是否真的可用（加载完成 + 跑通过一次推理）。
  ///
  /// 只看这一条：文件导进来了、格式检查过了，都还不算"能用"。
  bool get _cloudEnabled =>
      CloudModelStore.instance.assistantConfig?.assistantEnabled == true;
  bool get _modelReady =>
      _cloudEnabled ||
      (CloudModelStore.instance.assistantUsesLocal && _model.status.usable);

  /// 页头那句来源说明。
  ///
  /// 必须和 [LocalModelStatus.stage] 一一对应：「已加载」和「可用」是
  /// 两个状态，页头不能把它们说成同一件事——P7 现场就是模型页写
  /// 「已加载」、助手页写「演示模式」，两句话都只对了一半。
  String get _sourceSubtitle {
    if (_cloudEnabled)
      return '当前模型：${CloudModelStore.instance.assistantConfig!.provider} · ${CloudModelStore.instance.assistantConfig!.model}';
    if (!CloudModelStore.instance.assistantUsesLocal) return '所选模型不可用 · 请重新选择';
    final LocalModelStatus status = _model.status;
    final String name = _model.store.record?.displayName ?? '本地模型';
    switch (status.stage) {
      case LocalModelStage.verified:
        return '当前模型：本地 · $name';
      case LocalModelStage.engineReady:
        return '本地模型已加载 · 尚未验证，发送时先验证';
      case LocalModelStage.loading:
        return '正在加载本地模型…';
      case LocalModelStage.importing:
        return '正在导入模型文件…';
      case LocalModelStage.fileOk:
        return '模型文件已就位 · 尚未加载';
      case LocalModelStage.failed:
        return '本地模型不可用 · 请检查模型';
      case LocalModelStage.absent:
        return '尚未选择可用模型';
    }
  }

  /// 本轮该用哪个引擎。**每次发送时现判**：用户可能刚在管理页加载完回来。
  AssistantReplyEngine get _answerEngine {
    if (_cloudEnabled) {
      return _cloudEngine ??= CloudAssistantReplyEngine(
        CloudInferenceEngine(CloudModelStore.instance.assistantConfig!),
      );
    }
    if (!_modelReady) {
      return DemoAssistantReplyEngine(tasksProvider: () => _store.items);
    }
    return _localEngine ??= LocalAssistantReplyEngine(
      engine: LocalModelRuntime.engine,
    );
  }

  /// 之前几轮用户原话（不含本轮）。用于支持"帮我加个任务" → "明天三点开会"。
  List<String> _previousUserTurns() {
    final List<String> all = _messages
        .where((AiChatMessage m) => m.isUser)
        .map((AiChatMessage m) => m.text)
        .toList(growable: false);
    if (all.isEmpty) {
      return const <String>[];
    }
    return all.sublist(0, all.length - 1);
  }

  /// 上一轮助手已经说出口的回答（最多一条）。
  ///
  /// 只带最靠近的一条：小模型的上下文窗口很窄，把整段会话灌进去，规则本身
  /// 会被挤掉，于是它开始乱填 `task_text`。「我先做哪个」这类追问需要知道
  /// 上一轮列过什么，一条就够。
  List<String> _previousAssistantReplies() {
    for (int i = _messages.length - 1; i >= 0; i--) {
      final AiChatMessage m = _messages[i];
      if (m.isUser || m.pending || m.text.trim().isEmpty) {
        continue;
      }
      return <String>[m.text];
    }
    return const <String>[];
  }

  List<ChatTurn> _cloudHistory(String currentMessageId) {
    final items = <ChatTurn>[];
    for (final message in _messages) {
      if (message.id == 'ai-greeting' ||
          message.id == currentMessageId ||
          message.pending ||
          message.text.trim().isEmpty)
        continue;
      items.add(ChatTurn(message.isUser ? 'user' : 'assistant', message.text));
    }
    // The current user turn has already been appended immediately before the pending reply.
    if (items.isNotEmpty && items.last.role == 'user') items.removeLast();
    return items;
  }

  Future<void> _send([String? preset, AssistantQueryIntent? intent]) async {
    final String text = (preset ?? _input.text).trim();
    if (text.isEmpty) {
      AppFeedback.message(context, '先输入一句话，或者点上面的快捷指令');
      return;
    }
    // 这一条同时挡住"连点两次"和"生成中再发"：_thinking / _generating
    // 都在 await 之前就置位，第二次点击进不来。
    // 注意：查询建议**不**置这两位，所以建议生成中不会走到这里被挡。
    if (_thinking || _generating) {
      AppFeedback.message(context, '上一条还在生成，稍等一下');
      return;
    }
    // 注意：这里**不等待在途建议**。查询/追问是纯程序路径，不碰原生引擎，
    // 必须立即响应（四张卡片连点也不互相挡）。只有「创建任务」这条要走原生
    // 的路径才需要在 _generateWithModel() 里先 drain 旧建议，避免并发。
    _input.clear();
    _inputFocus.unfocus();

    final int userSeq = _seq++;
    final int aiSeq = _seq++;
    final String requestId = 'req-${_reqSeq++}';
    setState(() {
      _messages.add(
        AiChatMessage(id: 'u-$userSeq', role: AiRole.user, text: text),
      );
      _messages.add(
        AiChatMessage(
          id: 'a-$aiSeq',
          role: AiRole.assistant,
          text: '',
          pending: true,
        ),
      );
      _thinking = true;
    });
    _reportStats();
    _followTail = true;
    _scrollToBottom();

    final String messageId = 'a-$aiSeq';
    _trace('request_start', requestId, intent == null ? 'chat' : 'query');

    // ① 卡片点按：意图由按钮**直接给出**，不猜、不问模型。
    //    这是四张卡片不再走进「还没听出要记的是哪件事」的根本保证。
    final AssistantQueryIntent? queryIntent = intent;
    if (queryIntent != null) {
      await _answerQuery(messageId, text, queryIntent);
      return;
    }

    // ② 上一轮的追问（「我先做哪个」「最近的考试是哪一场」）：
    //    只在确实有上一轮结果时接管，按同一份数据回答，不重新问模型。
    final AssistantQueryResult? previous = _lastQuery;
    if (_lastQueryIntent != null && previous != null) {
      if (AssistantQueryEngine.isOrderFollowUp(text)) {
        _complete(messageId, AssistantQueryEngine.answerOrder(previous, now));
        return;
      }
      final String? followUp = AssistantQueryEngine.answerFollowUp(
        previous,
        text,
      );
      if (followUp != null) {
        _complete(messageId, followUp);
        return;
      }
    }

    // ②' 能力边界这类问题不依赖上一轮，任何时候都该答得上，
    //    否则会被当成「要记的事情」，又走回缺项追问。
    final String? capability = AssistantQueryEngine.answerWhyNoWeeklyCount(
      text,
    );
    if (capability != null) {
      _complete(messageId, capability);
      return;
    }

    // 模型身份是应用状态查询，不应进入创建任务提示词；直接回答当前选中的配置。
    final String normalized = text.replaceAll(RegExp(r'\s+'), '');
    if (RegExp(r'你(是什么|用的什么|使用的什么)模型|当前(使用的)?模型|用的哪个模型').hasMatch(normalized)) {
      final cloud = CloudModelStore.instance.assistantConfig;
      final answer = cloud != null && cloud.assistantEnabled
          ? '当前使用的是云端${cloud.provider}模型：${cloud.model}。'
          : CloudModelStore.instance.assistantUsesLocal && _model.status.usable
          ? '当前使用的是本地模型：${_model.store.record?.displayName ?? '已加载模型'}。'
          : '当前没有可用模型，请先选择模型。';
      _complete(messageId, answer);
      _trace('state_cleared', requestId, 'model_identity');
      return;
    }

    // ③ 手动输入：先看是不是四类查询之一。识别不了就照旧交给模型，
    //    不默认当成创建任务。
    final AssistantQueryIntent? detected = AssistantQueryEngine.detect(text);
    if (detected != null) {
      await _answerQuery(messageId, text, detected);
      return;
    }

    // 「引擎已加载、但还没验证」是只差一步的状态：先真的跑一次验证，
    // 通过就用本地模型回答。旧实现在这里直接降级成演示模式，用户看到的
    // 就是「模型页写着已加载、助手却在演示」——真机 P7 的现场。
    if (!CloudModelStore.instance.assistantUsesLocal && !_cloudEnabled) {
      _complete(messageId, '所选模型不可用，请重新选择模型。');
      return;
    }
    final bool localReady = await _ensureUsableBeforeSend();
    if (!mounted) {
      return;
    }
    if (localReady) {
      await _generateWithModel(messageId, requestId, text);
      return;
    }
    if (kReleaseMode) {
      _complete(messageId, '请先在 AI 模型管理中导入并加载模型，或选择云端模型。');
    } else {
      _playDemoReply(messageId, text);
    }
  }

  /// 查询路径：**程序算事实，模型只补一句建议**。
  ///
  /// 这条路径上没有任何写库调用，也不经过 `TaskIntentValidator` 的创建分支：
  /// 四张卡片无论模型输出什么，都不可能触发新增、修改或删除。
  ///
  /// 取数口径：`ArrangementStore.all` 里 `isActive && !isAiSuggested` 的
  /// 正式安排（由 [AssistantQueryEngine] 过滤），三类都算。**不读**
  /// `DemoTaskStore`——那个适配器只投影「任务」，会把考试和个人安排漏掉。
  Future<void> _answerQuery(
    String messageId,
    String userText,
    AssistantQueryIntent intent,
  ) async {
    final AssistantQueryResult result = AssistantQueryEngine.build(
      intent: intent,
      arrangements: ArrangementStore.instance.all,
      now: now,
      queryText: userText,
    );
    _lastQueryIntent = intent;
    _lastQuery = result;

    if (!_modelReady) {
      // 模型不可用：查询结果照常给，明说没有模型建议。本轮到这里就完成了，
      // 不请求、不排队、不碰任何全局生成状态。
      _complete(
        messageId,
        _composeQueryText(result.text, notice: '（本地模型未加载，这次只给出查询结果，没有生成模型建议。）'),
        cardKind: result.cardKind,
        card: result.card,
      );
      _setSuggestionStatus(messageId, SuggestionStatus.modelNotLoaded);
      return;
    }

    // **事实与卡片先上屏，本轮查询到此已完成**。
    // _complete() 会清掉 _thinking、把消息置为 pending:false；_generating
    // 从头到尾不参与查询路径，所以发送箭头立刻恢复，用户可以继续对话。
    _complete(
      messageId,
      _composeQueryText(result.text),
      cardKind: result.cardKind,
      card: result.card,
    );
    _trace('facts_shown', messageId, intent.label);
    _setSuggestionStatus(messageId, SuggestionStatus.generating);
    _pendingSuggestions.add(messageId);

    // 建议是**可选补充**：串行挂到推理链尾，30 秒上限，超时就停。
    // 用 unawaited 故意不阻塞 _answerQuery——这是「事实不被模型扣住」的关键。
    unawaited(
      _runQuerySuggestion(
        messageId: messageId,
        userText: userText,
        intent: intent,
        facts: result.facts,
      ),
    );
  }

  /// 后台生成一条查询建议。无论成功/超时/失败，都只更新**自己那条**消息，
  /// 不碰 _thinking / _generating，也不影响后续任何一轮对话。
  Future<void> _runQuerySuggestion({
    required String messageId,
    required String userText,
    required AssistantQueryIntent intent,
    required String facts,
  }) async {
    try {
      final AssistantReplyEngine engine = _answerEngine;
      final int cloudVersion = _cloudVersion;
      final QuerySuggestion picked = await _serialize(
        () =>
            !mounted ||
                (cloudVersion != _cloudVersion) ||
                !_pendingSuggestions.contains(messageId)
            ? Future<QuerySuggestion>.value(
                const QuerySuggestion.none('stopped'),
              )
            : _runActive(
                engine,
                () => engine.suggestForQuery(
                  QuerySuggestionRequest(
                    userText: userText,
                    intentLabel: intent.label,
                    facts: facts,
                  ),
                ),
              ),
        timeout: const Duration(seconds: querySuggestionTimeoutSeconds),
        traceId: messageId,
        onTimeout: () {
          // 超时后请求原生停止；_inferenceTail 会等它真正返回。
          _trace('stop_issued', messageId, 'suggestion_timeout');
          unawaited(engine.stop());
          return const QuerySuggestion.none('timeout');
        },
      );
      _trace(
        'native_returned',
        messageId,
        picked.available ? 'suggestion_ok' : (picked.reason ?? 'none'),
      );
      if (!mounted || !_pendingSuggestions.contains(messageId)) {
        return;
      }
      _finishSuggestion(
        messageId,
        cloudVersion != _cloudVersion
            ? const QuerySuggestion.none('stopped')
            : picked,
      );
    } catch (error) {
      debugPrint('查询建议生成失败：$error');
      if (mounted && _pendingSuggestions.contains(messageId)) {
        _finishSuggestion(
          messageId,
          const QuerySuggestion.none('engine_threw'),
        );
      }
    } finally {
      _pendingSuggestions.remove(messageId);
      _trace('state_cleared', messageId, 'suggestion');
    }
  }

  /// 把一条建议的最终结论落到它自己的消息上。
  void _finishSuggestion(String messageId, QuerySuggestion picked) {
    if (picked.available) {
      _setSuggestionStatus(messageId, SuggestionStatus.generated);
      _appendToQueryMessage(messageId, '建议：${picked.text}');
      return;
    }
    final String? reason = picked.reason;
    _setSuggestionStatus(
      messageId,
      reason == 'timeout' ? SuggestionStatus.timeout : SuggestionStatus.failed,
    );
    _appendToQueryMessage(messageId, _suggestionNotice(reason));
  }

  /// 更新某条消息的独立建议状态；不触碰任何全局生成位。
  void _setSuggestionStatus(String messageId, SuggestionStatus status) {
    final int i = _indexOf(messageId);
    if (i < 0) {
      return;
    }
    setState(
      () => _messages[i] = _messages[i].copyWith(suggestionStatus: status),
    );
  }

  /// 把模型建议（或「没给建议」的说明）追加到已经上屏的查询结果后面。
  ///
  /// 只追加一次：同一条消息重复调用不会出现两段相同文字。
  void _appendToQueryMessage(String messageId, String extra) {
    final int i = _indexOf(messageId);
    if (i < 0) {
      return;
    }
    final AiChatMessage current = _messages[i];
    if (current.text.contains(extra)) {
      return;
    }
    setState(() {
      _messages[i] = current.copyWith(
        text: '${current.text.trimRight()}\n\n$extra',
      );
    });
    _scrollToBottom();
  }

  /// 「模型建议没出来」时该说什么。**不能沉默，也不能假装有建议**。
  ///
  /// 每一种失败都落在同一句话的骨架上：这次没有生成模型建议 + 查询结果
  /// 不受影响。原因只影响中间那句细节，不允许出现「大概给了建议但没显示」
  /// 这种模糊表述。
  String _suggestionNotice(String? reason) {
    switch (reason) {
      case 'false_claim':
        return '（模型这次说已经改动了数据，与实际不符，这句话已丢弃，'
            '本次没有生成模型建议；上面的查询结果不受影响，你的清单没有变化。）';
      case 'bad_action':
        return '（模型把这次查询当成了记任务的请求，它的回复已丢弃，'
            '本次没有生成模型建议；这次没有写入任何内容，查询结果不受影响。）';
      case 'engine_not_loaded':
      case 'demo_mode':
        return '（本地模型未加载，这次只给出查询结果，没有生成模型建议。）';
      case 'stopped':
        return '（建议生成已停止，本次没有生成模型建议；上面的查询结果不受影响。）';
      case 'timeout':
        return '（本地模型这次没能在 $querySuggestionTimeoutSeconds 秒内给出建议，'
            '已停止生成，本次没有生成模型建议；上面的查询结果不受影响。）';
      case 'engine_failed':
      case 'engine_threw':
        return '（本地推理失败，本次没有生成模型建议；上面的查询结果不受影响。）';
      case 'empty_output':
        return '（本地模型这次没有输出内容，本次没有生成模型建议；'
            '上面的查询结果不受影响。）';
      case 'unusable':
      case 'empty_reply':
        return '（本地模型的输出不可用，本次没有生成模型建议；'
            '上面的查询结果不受影响。）';
      default:
        return '（本地模型这次没有给出建议，本次没有生成模型建议；'
            '上面的查询结果不受影响。）';
    }
  }

  String _composeQueryText(String facts, {String? suggestion, String? notice}) {
    final StringBuffer buffer = StringBuffer(facts.trimRight());
    final String? advice = suggestion?.trim();
    if (advice != null && advice.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln()
        ..write('建议：$advice');
    } else if (notice != null) {
      buffer
        ..writeln()
        ..writeln()
        ..write(notice);
    }
    return buffer.toString();
  }

  /// 一次不走模型的回复落地（查询、追问都用它）。
  void _complete(
    String messageId,
    String text, {
    AiCardKind? cardKind,
    Object? card,
  }) {
    final int i = _indexOf(messageId);
    if (i < 0) {
      return;
    }
    _thinking = false;
    setState(() {
      _messages[i] = _messages[i].copyWith(
        text: text,
        pending: false,
        streaming: false,
        cardKind: cardKind,
        card: card,
      );
    });
    _scrollToBottom();
  }

  /// 发送前确认模型真的能推理。
  ///
  /// - 已验证：直接放行；
  /// - 已加载未验证：补跑一次（固定输入、限 16 token），有输出才算通过；
  /// - 没加载：不放行，走演示规则；界面会写明"模型未加载"。
  Future<bool> _ensureUsableBeforeSend() async {
    if (_cloudEnabled) return true;
    final LocalModelStatus status = _model.status;
    if (status.usable) {
      return true;
    }
    if (!status.engineLoaded) {
      return false;
    }
    final GenerateResult result = await _model.runSmokeTest();
    return !(result.failed || result.completionTokens <= 0);
  }

  /// 演示路径：450ms「思考」+ 逐段吐字。
  ///
  /// 这条路径**不会创建任务**，也永远不会被说成"模型生成的"——页头与页脚
  /// 常驻「演示模式 · 未加载本地模型」。
  void _playDemoReply(String messageId, String text) {
    final AiReply reply = AiMockData.reply(
      input: text,
      now: now,
      tasks: _store.items,
    );
    final List<String> segments = AiMockData.segments(reply.text);

    _thinkingTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) {
        return;
      }
      if (context.reduceMotion) {
        _commit(messageId, reply, fullText: reply.text);
        return;
      }
      _stream(messageId, reply, segments);
    });
  }

  /// 真实推理路径：模型出结果 → 程序校验 → 必要时写库 → 上屏。
  ///
  /// 这里**没有**逐字动画：文字是真模型产出的，假装逐字生成只是演戏。
  ///
  /// 创建任务是唯一会锁住输入框的路径，所以必须有 **30 秒硬超时**：
  /// 0.8B 在这台设备上生成一段完整 JSON 要几分钟，没有上限就会永久卡在
  /// 「正在思考」。超时后请求原生停止、清状态、如实说明没有创建任务，
  /// 数据库一个字节都不写。try/catch/finally 保证每条出口都恢复界面。
  Future<void> _generateWithModel(
    String messageId,
    String requestId,
    String text,
  ) async {
    // 创建任务要走原生。若上一条查询建议还在途，先停掉并等它真正返回，
    // 否则两个 generate() 会抢同一个引擎（原生单线程池会返回 busy）。
    // drain 期间先置 _generating，输入框保持锁住，直到本条推理结束。
    setState(() => _generating = true);
    if (_pendingSuggestions.isNotEmpty) {
      await _drainSuggestions();
      if (!mounted) {
        return;
      }
    }

    final List<String> previous = _previousUserTurns();
    final List<String> previousAnswers = _previousAssistantReplies();
    final AssistantReplyEngine engine = _answerEngine;
    final int cloudVersion = _cloudVersion;
    // 只在明确要求规划今天/明天时提供对应日程摘要；普通聊天不读取清单。
    String planningFacts = '';
    String planningFallback = '';
    if (RegExp(r'帮我规划|规划一下|制定.{0,5}计划|怎么安排|如何安排|怎么复习|如何复习').hasMatch(text) &&
        !RegExp(r'提醒我|添加|新增|创建|帮我记|记下来').hasMatch(text) &&
        RegExp(r'今天|明天').hasMatch(text)) {
      final DateTime day = text.contains('明天')
          ? now.add(const Duration(days: 1))
          : now;
      final result = AssistantQueryEngine.build(
        intent: AssistantQueryIntent.planToday,
        arrangements: ArrangementStore.instance.all,
        now: day,
      );
      planningFallback = AssistantQueryEngine.answerOrder(result, day);
      final facts = result.facts;
      planningFacts =
          '范围：${text.contains('明天') ? '明天' : '今天'}。'
          '${facts.length > 1200 ? '${facts.substring(0, 1200)}（摘要已截断）' : facts}';
    }
    _trace('transport_selected', requestId, _cloudEnabled ? 'cloud' : 'local');
    _trace('native_generate_start', requestId, 'create_task');

    AssistantDecision decision;
    try {
      decision = await _serialize(
        () => cloudVersion != _cloudVersion
            ? Future.value(
                const AssistantDecision.unusable(
                  '云端配置已更改，本次没有创建任务。',
                  reason: 'stopped',
                ),
              )
            : _runActive(
                engine,
                () => engine is CloudAssistantReplyEngine
                    ? engine.respondWithHistory(
                        userText: text,
                        history: _cloudHistory(messageId),
                        now: now,
                        previousUserTurns: previous,
                        previousAssistantReplies: previousAnswers,
                        planningFacts: planningFacts,
                        planningFallback: planningFallback,
                      )
                    : engine.respond(
                        userText: text,
                        previousUserTurns: previous,
                        previousAssistantReplies: previousAnswers,
                        planningFacts: planningFacts,
                        planningFallback: planningFallback,
                        now: now,
                      ),
              ),
        timeout: const Duration(seconds: createTimeoutSeconds),
        traceId: requestId,
        onTimeout: () {
          // 原生仍在算：请求停止，_inferenceTail 会等它真正返回再放行下一条。
          _trace('stop_issued', requestId, 'create_timeout');
          unawaited(engine.stop());
          return AssistantDecision.unusable(
            '本次没有创建任务，模型在规定时间内没有返回可用结果。',
            reason: 'timeout',
          );
        },
      );
      _trace(
        'decision_validated',
        requestId,
        '${decision.kind.name}:${decision.reason ?? ''}',
      );
      _trace(
        'native_returned',
        requestId,
        decision.canCreate ? 'decision_ok' : (decision.reason ?? 'unusable'),
      );
    } catch (error) {
      // 通道没返回 / 引擎抛出：不能当成"模型答得不好"，要如实说失败。
      decision = AssistantDecision.unusable(
        '本次没有创建任务，模型推理出错。',
        reason: 'engine_threw',
      );
      _trace('native_returned', requestId, 'engine_threw');
    } finally {
      // 所有出口（成功、超时、异常）都恢复界面；停止请求若已发出，
      // 下一条推理仍在 _inferenceTail 上排队，不与收尾中的原生调用并发。
      if (mounted) {
        setState(() => _generating = false);
      }
      _trace('state_cleared', requestId, 'create_task');
    }

    if (!mounted) {
      return;
    }
    if (cloudVersion != _cloudVersion) {
      decision = const AssistantDecision.unusable(
        '云端配置已更改，本次没有创建任务。',
        reason: 'stopped',
      );
    }
    await _applyDecision(messageId, requestId, _honestCreateFailure(decision));
  }

  /// 创建任务路径的失败文案：统一带上「本次没有创建任务」。
  ///
  /// 引擎返回的 `unusable`（推理失败 / 被停止 / 空输出 / 输出不可用）原本
  /// 只说「本地推理没跑起来」，用户看不出这条任务到底建没建。创建路径必须
  /// 明说没建；但 `ask`（缺项追问）是正常回复，不能套这句话。
  AssistantDecision _honestCreateFailure(AssistantDecision decision) {
    if (decision.canCreate || decision.kind == AssistantDecisionKind.ask) {
      return decision;
    }
    const Set<String> failureReasons = <String>{
      'engine_not_loaded',
      'engine_failed',
      'engine_threw',
      'stopped',
      'timeout',
      'empty_output',
      'unusable',
    };
    if (!failureReasons.contains(decision.reason)) {
      return decision;
    }
    final String text = decision.text;
    if (text.contains('本次没有创建任务')) {
      return decision;
    }
    return AssistantDecision.unusable(
      '本次没有创建任务，$text',
      reason: decision.reason,
      note: decision.note,
    );
  }

  Future<void> _stopGenerating() async {
    await (_activeEngine ?? _answerEngine).stop();
    if (mounted) {
      AppFeedback.message(context, '已请求停止生成');
    }
  }

  /// 把校验结论落到界面；只有 [AssistantDecisionKind.createTask] 会写库。
  ///
  /// 文案不再在这里拼：交给 [AssistantReplyText.resolve]，页面与测试共用
  /// 同一条规则（成功表述只在真的写成功之后出现）。
  Future<void> _applyDecision(
    String messageId,
    String requestId,
    AssistantDecision decision,
  ) async {
    AiCardKind? kind;
    Object? card;
    TaskCommitOutcome? outcome;

    if (decision.canCreate && decision.itemType == null) {
      decision = const AssistantDecision.ask(
        '这件事应该记为任务、个人安排还是考试？',
        reason: 'category_unclear',
      );
    }
    if (decision.canCreate) {
      outcome = await _commits.commit(
        requestId: requestId,
        title: decision.taskTitle!,
        type: decision.itemType!,
        dueAt: decision.dueAt,
        dueHasTime: decision.dueHasTime,
      );
      if (!mounted) {
        return;
      }
      switch (outcome.status) {
        case TaskCommitStatus.created:
          kind = AiCardKind.createdTask;
          card = AiCreatedTaskPayload(
            arrangementId: outcome.arrangement!.id,
            title: decision.taskTitle!,
          );
        case TaskCommitStatus.duplicate:
          final arrangement = outcome.arrangement;
          if (arrangement != null) {
            kind = AiCardKind.createdTask;
            card = AiCreatedTaskPayload(
              arrangementId: arrangement.id,
              title: arrangement.arrangementTitle ?? '（无标题）',
              note: '之前已经加过，没有重复创建',
            );
          }
        case TaskCommitStatus.busy:
        case TaskCommitStatus.failed:
          // 都不给卡片：没有真的落地，就不该出现"查看"入口。
          break;
      }
    }

    final String text = AssistantReplyText.resolve(
      decision: decision,
      outcome: outcome,
    );

    final int i = _indexOf(messageId);
    if (i < 0) {
      return;
    }
    setState(() {
      _messages[i] = _messages[i].copyWith(
        text: text,
        streaming: false,
        pending: false,
        cardKind: kind,
        card: card,
      );
      _thinking = false;
    });
    _scrollToBottom();
  }

  /// 逐段显示。每段 200ms，一段可能是一个短句或一整行。
  void _stream(String messageId, AiReply reply, List<String> segments) {
    int index = 0;
    final StringBuffer shown = StringBuffer();
    _thinking = false;
    _activeReply = reply;
    _activeMessageId = messageId;
    setState(() {
      final int i = _indexOf(messageId);
      if (i >= 0) {
        _messages[i] = _messages[i].copyWith(pending: false, streaming: true);
      }
    });

    _streamTimer = Timer.periodic(const Duration(milliseconds: 200), (
      Timer timer,
    ) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (index >= segments.length) {
        timer.cancel();
        _streamTimer = null;
        _commit(messageId, reply, fullText: reply.text);
        return;
      }
      shown.write(segments[index]);
      index++;
      final int i = _indexOf(messageId);
      if (i < 0) {
        timer.cancel();
        return;
      }
      setState(() {
        _messages[i] = _messages[i].copyWith(text: shown.toString());
      });
      _scrollToBottom();
    });
  }

  /// 一段还没吐完时被「减少动画」打断：立刻给完整文字与卡片。
  ///
  /// 只取消定时器不补全，界面会停在半句话上——比不做动效更糟。
  void _finishStreaming() {
    _streamTimer?.cancel();
    _streamTimer = null;
    final String? id = _activeMessageId;
    final AiReply? reply = _activeReply;
    if (id == null || reply == null) {
      return;
    }
    _commit(id, reply, fullText: reply.text);
  }

  /// 一次回复落地：补全文字、挂上卡片、结束流式状态。
  void _commit(String messageId, AiReply reply, {required String fullText}) {
    _thinking = false;
    _activeReply = null;
    _activeMessageId = null;
    final int i = _indexOf(messageId);
    if (i < 0) {
      return;
    }
    setState(() {
      _messages[i] = _messages[i].copyWith(
        text: fullText,
        streaming: false,
        pending: false,
        cardKind: reply.cardKind,
        card: reply.card,
      );
    });
    _scrollToBottom();
  }

  int _indexOf(String id) =>
      _messages.indexWhere((AiChatMessage m) => m.id == id);

  void _openArrangementId(String id) {
    Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: id),
    );
  }

  void _showHistory() {
    final List<(String, String)> items = AiMockData.history(now);
    AppBottomSheet.show<void>(
      context,
      title: '历史会话',
      subtitle: '演示占位：本阶段没有持久化，重启后不留记录',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final (String title, String time) in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.s),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 17,
                    color: context.palette.textSecondary,
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title, style: AppTypography.body(context)),
                        Text(time, style: AppTypography.caption(context)),
                      ],
                    ),
                  ),
                  StatusTag(label: '演示', tone: StatusTone.neutral),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.s),
          Text(
            '真实会话记录会随本地数据库一起在后续项目接入；'
            '现在点任何一条都只会回到当前这次对话。',
            style: AppTypography.caption(context),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return AppScaffold(
      title: 'AI 助手',
      subtitle: _sourceSubtitle,
      trailing: Row(
        children: <Widget>[
          TextButton(
            key: const Key('assistant-model-select'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    const ModelSelectionPage(consumer: ModelConsumer.assistant),
              ),
            ),
            child: const Text('更换'),
          ),
          const SizedBox(width: AppSpacing.xs),
          if (!kReleaseMode) ...[
            _HeaderIcon(
              icon: Icons.chat_bubble_outline_rounded,
              label: '历史会话',
              onTap: _showHistory,
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          _HeaderIcon(
            icon: Icons.add_comment_outlined,
            label: '新建对话',
            onTap: _newConversation,
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Stack(
              children: <Widget>[
                // 极淡网格背景：科技感只到这里，不做渐变与粒子。
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _GridPainter(color: palette.divider),
                    ),
                  ),
                ),
                ListView.builder(
                  controller: _scroll,
                  // 回复末尾可能挂一张很高的卡片（任务/考试清单）。默认
                  // cacheExtent（250）不会提前构建它，ListView 只能用已构建
                  // 子项估算总高度，`maxScrollExtent` 会偏小；自动滚到底部
                  // 就会停在卡片上沿之外，画面上留下一段空白、卡片看不见。
                  // 预先多构建一屏半，让总高度估算包含卡片。
                  scrollCacheExtent: ScrollCacheExtent.pixels(1600),
                  padding: const EdgeInsets.only(
                    top: AppSpacing.xs,
                    bottom: AppSpacing.l,
                  ),
                  itemCount: _messages.length + 1,
                  itemBuilder: (BuildContext context, int index) {
                    if (index == _messages.length) {
                      return _buildFootnote(context);
                    }
                    return _buildMessage(context, _messages[index]);
                  },
                ),
              ],
            ),
          ),
          _buildComposer(context),
        ],
      ),
    );
  }

  Widget _buildFootnote(BuildContext context) {
    final LocalModelStatus status = _model.status;
    final bool ready = status.usable;
    final bool loaded = status.engineLoaded;
    if (_cloudEnabled) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text(
          '云端模型：对话及相关日程摘要会发送至所选服务，可能产生费用。',
          textAlign: TextAlign.center,
        ),
      );
    }
    if (!CloudModelStore.instance.assistantUsesLocal) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('所选模型不可用，请重新选择模型。', textAlign: TextAlign.center),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.l, bottom: AppSpacing.s),
      child: Column(
        children: <Widget>[
          StatusTag(
            label: ready
                ? '本地模型对话 · 不联网'
                : (loaded ? '本地模型 · 待验证' : '未加载模型'),
            tone: ready
                ? StatusTone.success
                : (loaded ? StatusTone.warning : StatusTone.neutral),
            compact: true,
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            ready
                ? '本地模型已启用，创建安排前会核对内容。'
                : (loaded ? '模型已加载，发送时将先验证。' : '选择并加载模型后即可对话。'),
            textAlign: TextAlign.center,
            style: AppTypography.caption(context),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(BuildContext context, AiChatMessage message) {
    if (message.isUser) {
      return _UserBubble(text: message.text);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _AssistantBubble(message: message),
        if (!message.pending && message.cardKind != null) ...<Widget>[
          const SizedBox(height: AppSpacing.s),
          Padding(
            // 卡片比气泡窄一点，视觉上从属于这条回复。
            padding: const EdgeInsets.only(left: 34),
            child: _buildCard(message),
          ),
        ],
      ],
    );
  }

  Widget _buildCard(AiChatMessage message) {
    final Object? payload = message.card;
    switch (message.cardKind) {
      case AiCardKind.list:
        final AiListPayload data = payload! as AiListPayload;
        // 卡片里的行是快照；点一行按 arrangementId 再取最新值，与清单 / 日历
        // 打开的是同一条安排。
        return AiListCard(payload: data, onOpen: _openArrangementId);
      case AiCardKind.analysis:
        final AiAnalysisPayload data = payload! as AiAnalysisPayload;
        return AiAnalysisCard(
          completed: data.completed,
          total: data.total,
          overdue: data.overdue,
          pending: data.pending,
          conclusion: data.conclusion,
          rangeLabel: data.rangeLabel,
        );
      case AiCardKind.createdTask:
        final AiCreatedTaskPayload data = payload! as AiCreatedTaskPayload;
        return AiResponseCard(
          icon: Icons.playlist_add_check_rounded,
          title: '已加入清单',
          subtitle: data.note ?? '点「查看」可以改时间、类型或删除',
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  data.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(context),
                ),
              ),
              TextButton(
                onPressed: () => _openArrangementId(data.arrangementId),
                child: const Text('查看'),
              ),
            ],
          ),
        );
      case null:
        return const SizedBox.shrink();
    }
  }

  Widget _buildComposer(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.page,
        AppSpacing.s,
        AppSpacing.page,
        AppSpacing.m,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: AiMockData.quickCommands.length,
              separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.s),
              itemBuilder: (BuildContext context, int index) {
                final String command = AiMockData.quickCommands[index];
                // 卡片点按**直接把意图交给页面**：不靠模型从这句话里猜。
                // 这是「点了卡片却回一句『还没听出要记的是哪件事』」的根治点。
                return _QuickChip(
                  label: command,
                  onTap: _thinking || _generating
                      ? null
                      : () => _send(
                          command,
                          AssistantQueryEngine.fromQuickCommand(command),
                        ),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.s),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: palette.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: palette.divider),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _inputFocus,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.newline,
                          style: AppTypography.body(context),
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: '问点什么，或粘贴一件待办…',
                            hintStyle: AppTypography.body(context)
                                .copyWith(color: palette.textHint),
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: '语音输入（尚未接入）',
                        child: IconButton(
                          onPressed: () =>
                              AppFeedback.comingSoon(context, feature: '语音输入'),
                          icon: Icon(
                            Icons.mic_none_rounded,
                            size: 20,
                            color: palette.textHint,
                          ),
                          tooltip: '语音输入（尚未接入）',
                          splashRadius: 20,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              if (_generating || _thinking)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.s),
                  child: Semantics(
                    button: true,
                    label: '停止生成',
                    child: InkWell(
                      onTap: _generating ? _stopGenerating : null,
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: palette.surfaceAlt,
                          shape: BoxShape.circle,
                          border: Border.all(color: palette.divider),
                        ),
                        child: Icon(
                          Icons.stop_rounded,
                          size: 20,
                          color: _generating
                              ? palette.danger
                              : palette.textHint,
                        ),
                      ),
                    ),
                  ),
                ),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _input,
                builder:
                    (BuildContext context, TextEditingValue value, Widget? _) {
                      final bool enabled =
                          value.text.trim().isNotEmpty &&
                          !_thinking &&
                          !_generating;
                      return Semantics(
                        button: true,
                        label: '发送',
                        child: InkWell(
                          onTap: enabled ? () => _send() : null,
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: enabled
                                  ? palette.brandFill
                                  : palette.neutralSoft,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.arrow_upward_rounded,
                              size: 20,
                              color: enabled
                                  ? palette.onBrand
                                  : palette.textHint,
                            ),
                          ),
                        ),
                      );
                    },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 助手气泡。
class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({required this.message});

  final AiChatMessage message;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFFDB927),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(
              Icons.auto_awesome_rounded,
              size: 15,
              color: const Color(0xFF0A0A0A),
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          Flexible(
            child: Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(AppRadius.md),
                  bottomLeft: Radius.circular(AppRadius.md),
                  bottomRight: Radius.circular(AppRadius.md),
                ),
                border: Border.all(
                  color: Theme.of(context).brightness == Brightness.dark
                      ? palette.divider
                      : const Color(0xFF0A0A0A),
                ),
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.m,
                vertical: AppSpacing.m,
              ),
              child: message.pending
                  // 思考中：静态三点提示，不做无限循环动画（也会让 pumpAndSettle 卡住）
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.more_horiz_rounded,
                          size: 18,
                          color: palette.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text('正在思考…', style: AppTypography.caption(context)),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        AssistantMessageContent(
                          text: message.text,
                          style: AppTypography.body(context)
                              .copyWith(height: 1.6),
                        ),
                        if (message.suggesting) ...<Widget>[
                          const SizedBox(height: AppSpacing.s),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.more_horiz_rounded,
                                size: 16,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                CloudModelStore
                                            .instance
                                            .assistantConfig
                                            ?.assistantEnabled ==
                                        true
                                    ? '正在生成云端模型建议…（不影响继续对话）'
                                    : '正在生成本地模型建议…（不影响继续对话）',
                                style: AppTypography.caption(context),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 用户气泡。
class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(left: 48, bottom: AppSpacing.m),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          decoration: BoxDecoration(
            color: palette.brandFill,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(AppRadius.md),
              topRight: Radius.circular(4),
              bottomLeft: Radius.circular(AppRadius.md),
              bottomRight: Radius.circular(AppRadius.md),
            ),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.m,
          ),
          child: Text(
            text,
            style: AppTypography.body(context)
                .copyWith(color: palette.onBrand, height: 1.5),
          ),
        ),
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool enabled = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.brand.withValues(alpha: 0.25)),
          ),
          child: Text(
            label,
            style: AppTypography.overline(context).copyWith(
              fontSize: 12,
              letterSpacing: 0,
              color: enabled ? palette.brandInk : palette.textHint,
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(icon, size: AppSpacing.icon, color: palette.brandInk),
        ),
      ),
    );
  }
}

/// 极淡网格：每 32dp 一根线，透明度压到 4%。
///
/// 只在浅色下有可见的层次，深色下几乎不可见——这正是想要的：
/// 深色主题的「科技感」靠色阶与边框，不靠再叠一层网格。
class _GridPainter extends CustomPainter {
  const _GridPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 0.5;
    const double step = 32;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.color != color;
}
