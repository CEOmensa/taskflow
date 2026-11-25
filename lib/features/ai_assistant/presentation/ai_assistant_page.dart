import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/utils/date_utils.dart';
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
import '../../../shared/models/calendar_event.dart';
import '../../../shared/models/task_item.dart';
import '../../quick_add/presentation/quick_add_fab.dart';
import '../../tasks/data/demo_task_store.dart';
import '../data/ai_chat_stats.dart';
import '../mock/ai_mock_data.dart';
import '../model/ai_chat_message.dart';

/// AI 助手页。
///
/// 定位（策划案 2.3）：不是「聊天软件换皮」，而是把 AI 的查询 / 分析 /
/// 计划能力具象成结构化卡片。
///
/// 诚实边界（与策划案 2.3 一致，也写死在界面里）：
/// - 没有模型推理：回复由关键词 + 预设文案生成；
/// - 不联网：全应用没有 INTERNET 权限；
/// - 「确认加入」会真的写进演示任务源（内存），其余批量操作只演示流程；
/// - 页头常驻「演示模式」，不伪造模型已加载或内存占用。
class AiAssistantPage extends StatefulWidget {
  const AiAssistantPage({super.key});

  @override
  State<AiAssistantPage> createState() => _AiAssistantPageState();
}

class _AiAssistantPageState extends State<AiAssistantPage>
    with TodayAwareMixin<AiAssistantPage> {
  final DemoTaskStore _store = DemoTaskStore.instance;
  final ScrollController _scroll = ScrollController();
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  final List<AiChatMessage> _messages = <AiChatMessage>[];

  /// 已经确认过的卡片（按消息 id）。卡片本身是不可变对象，
  /// 「已确认」这种交互状态放在页面里，避免为了一个按钮改数据模型。
  final Set<String> _confirmed = <String>{};

  Timer? _thinkingTimer;
  Timer? _streamTimer;
  bool _thinking = false;
  bool _followTail = true;
  int _seq = 0;

  /// 正在吐字的那条回复。用户在流式过程中打开系统「减少动画」时，
  /// 需要靠它把完整文字与卡片一次性补上，而不是停在半句上。
  AiReply? _activeReply;
  String? _activeMessageId;

  @override
  void initState() {
    super.initState();
    _messages.add(AiMockData.greeting(now, _store.items));
    _reportStats();
    _scroll.addListener(_onScroll);
    _store.addListener(_onStoreChanged);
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
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) {
      setState(() {});
    }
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
    _thinkingTimer?.cancel();
    _streamTimer?.cancel();
    _activeReply = null;
    _activeMessageId = null;
    setState(() {
      _thinking = false;
      _messages
        ..clear()
        ..add(AiMockData.greeting(now, _store.items));
      _confirmed.clear();
    });
    _followTail = true;
    _scrollToBottom(animate: false);
  }

  void _send([String? preset]) {
    final String text = (preset ?? _input.text).trim();
    if (text.isEmpty) {
      AppFeedback.message(context, '先输入一句话，或者点上面的快捷指令');
      return;
    }
    if (_thinking) {
      AppFeedback.message(context, '上一条还在生成，稍等一下');
      return;
    }
    _input.clear();
    _inputFocus.unfocus();

    final int userSeq = _seq++;
    final int aiSeq = _seq++;
    setState(() {
      _messages.add(AiChatMessage(
        id: 'u-$userSeq',
        role: AiRole.user,
        text: text,
      ));
      _messages.add(AiChatMessage(
        id: 'a-$aiSeq',
        role: AiRole.assistant,
        text: '',
        pending: true,
      ));
      _thinking = true;
    });
    _reportStats();
    _followTail = true;
    _scrollToBottom();

    final AiReply reply = AiMockData.reply(
      input: text,
      now: now,
      tasks: _store.items,
    );
    final List<String> segments = AiMockData.segments(reply.text);
    final String messageId = 'a-$aiSeq';

    // 先「思考」450ms 再吐字：直接瞬间出现会显得这不是生成出来的，
    // 但也不能让用户等太久。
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

    _streamTimer = Timer.periodic(const Duration(milliseconds: 200), (Timer timer) {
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

  int _indexOf(String id) => _messages.indexWhere((AiChatMessage m) => m.id == id);

  void _openTask(TaskItem task) {
    // 项目二收口：AI 助手的「任务查询」卡和清单 / 概览 / 日历 / 消息
    // 打开的是**同一条安排**，统一按稳定 ID 进 ArrangementDetailPage。
    // 不能再用旧的 TaskDetailArgs + TaskItem 快照：那条路没有类型维度，
    // 也看不到图片附件。卡片上的快照只用于展示，详情一律回 Store 取最新值。
    Navigator.of(context).pushNamed(
      AppRoutes.arrangementDetail,
      arguments: ArrangementDetailArgs(id: task.id),
    );
  }

  /// 「确认并设置安排」走**统一安排设置**（B7 第十一节）。
  ///
  /// 三条变化，都是硬要求：
  /// 1. 不再自己构造 `TaskItem`、不再写死成「个人计划」分类；
  /// 2. 用户必须先选类型（考试 / 任务 / 个人安排）——三类都在同一个面板里；
  /// 3. 写入走中央 Store（`openQuickAdd` 内部就是 `ArrangementStore`），
  ///    所以清单、概览、日历会一起出现。
  ///
  /// 用户取消则什么都不写，卡片仍可再点。
  Future<void> _confirmPlan(String messageId, AiStudyPlanPayload plan) async {
    if (_confirmed.contains(messageId)) {
      return;
    }
    final bool added = await openQuickAdd(
      context,
      initialTitle: plan.content,
      sheetTitle: '把建议设为安排',
    );
    if (!added || !mounted) {
      return;
    }
    setState(() => _confirmed.add(messageId));
  }

  void _confirmAction(String messageId) {
    if (_confirmed.contains(messageId)) {
      return;
    }
    setState(() => _confirmed.add(messageId));
    AppFeedback.message(context, '演示模式：确认流程已走完，未执行批量修改');
  }

  void _cancelAction(String messageId) {
    setState(() => _confirmed.add(messageId));
    AppFeedback.message(context, '已取消，数据未改动');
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
                  Icon(Icons.chat_bubble_outline_rounded,
                      size: 17, color: context.palette.textSecondary),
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
      subtitle: '演示模式 · 未加载本地模型，回复由预设规则生成',
      trailing: Row(
        children: <Widget>[
          _HeaderIcon(
            icon: Icons.chat_bubble_outline_rounded,
            label: '历史会话',
            onTap: _showHistory,
          ),
          const SizedBox(width: AppSpacing.xs),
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
                    child: CustomPaint(painter: _GridPainter(color: palette.divider)),
                  ),
                ),
                ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.l),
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
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.l, bottom: AppSpacing.s),
      child: Column(
        children: <Widget>[
          StatusTag(label: '演示对话 · 无模型推理', tone: StatusTone.neutral, compact: true),
          const SizedBox(height: AppSpacing.s),
          Text(
            '回复由本地固定规则生成，不联网；「确认加入」会写入本机加密数据库，'
            '关掉应用再打开也还在。',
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
      case AiCardKind.taskQuery:
        final AiTaskQueryPayload data = payload! as AiTaskQueryPayload;
        // 任务可能已被删掉：卡片里显示的是快照，点进去会按 id 再取最新值。
        return AiTaskQueryCard(
          tasks: data.tasks,
          title: data.title,
          subtitle: data.subtitle,
          onOpen: _openTask,
        );
      case AiCardKind.examQuery:
        final AiExamQueryPayload data = payload! as AiExamQueryPayload;
        return AiResponseCard(
          icon: Icons.event_note_rounded,
          title: '近期考试',
          subtitle: data.exams.isEmpty ? '没有未来考试' : '共 ${data.exams.length} 场',
          child: data.exams.isEmpty
              ? Text('日历里还没有登记未来的考试。', style: AppTypography.body(context))
              : Column(
                  children: <Widget>[
                    for (final CalendarEvent exam in data.exams)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.s),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(exam.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.body(context)),
                                  Text(
                                    '${exam.dateLabel} · ${exam.timeRange}',
                                    style: AppTypography.caption(context),
                                  ),
                                ],
                              ),
                            ),
                            StatusTag(
                              label: '还有 ${AppDateUtils.daysUntil(exam.date, data.now)} 天',
                              tone: StatusTone.exam,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        );
      case AiCardKind.studyPlan:
        final AiStudyPlanPayload data = payload! as AiStudyPlanPayload;
        final bool confirmed = _confirmed.contains(message.id);
        return AiStudyPlanCard(
          dateLabel: data.dateLabel,
          timeRange: data.timeRange,
          content: data.content,
          durationLabel: data.durationLabel,
          conflictLabel: data.conflictLabel,
          confirmed: confirmed,
          onConfirm: () => _confirmPlan(message.id, data),
          onAdjust: () => AppFeedback.comingSoon(context, feature: '调整计划'),
        );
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
      case AiCardKind.actionConfirm:
        final AiConfirmPayload data = payload! as AiConfirmPayload;
        final bool confirmed = _confirmed.contains(message.id);
        return AiActionConfirmCard(
          operation: data.operation,
          impact: data.impact,
          description: data.description,
          confirmed: confirmed,
          onConfirm: () => _confirmAction(message.id),
          onCancel: () => _cancelAction(message.id),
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
                return _QuickChip(
                  label: command,
                  onTap: _thinking ? null : () => _send(command),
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
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 12),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: '语音输入（尚未接入）',
                        child: IconButton(
                          onPressed: () => AppFeedback.comingSoon(
                            context,
                            feature: '语音输入',
                          ),
                          icon: Icon(Icons.mic_none_rounded,
                              size: 20, color: palette.textHint),
                          tooltip: '语音输入（尚未接入）',
                          splashRadius: 20,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _input,
                builder: (BuildContext context, TextEditingValue value, Widget? _) {
                  final bool enabled = value.text.trim().isNotEmpty && !_thinking;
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
                          color: enabled ? palette.brandFill : palette.neutralSoft,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.arrow_upward_rounded,
                          size: 20,
                          color: enabled ? palette.onBrand : palette.textHint,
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
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(Icons.auto_awesome_rounded, size: 15, color: palette.brandInk),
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
                border: Border.all(color: palette.divider),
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
                        Icon(Icons.more_horiz_rounded,
                            size: 18, color: palette.textSecondary),
                        const SizedBox(width: 6),
                        Text('正在思考…', style: AppTypography.caption(context)),
                      ],
                    )
                  : Text(
                      message.text,
                      style: AppTypography.body(context).copyWith(height: 1.6),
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
      padding: const EdgeInsets.only(
        left: 48,
        bottom: AppSpacing.m,
      ),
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
            style: AppTypography.body(context).copyWith(
              color: palette.onBrand,
              height: 1.5,
            ),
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
  bool shouldRepaint(covariant _GridPainter oldDelegate) => oldDelegate.color != color;
}
