import 'package:flutter/material.dart';

import '../../../../../core/utils/date_utils.dart';
import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/message_origin_view.dart';
import '../../../../../design_system/components/status_tag.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/inbox_message.dart';
import '../../../../../design_system/components/swipe_confirm_card.dart';

/// 收集箱消息卡片。
///
/// 依据《设计规范》第 11 节：
/// - 上方极小来源 Icon + 来源名称 + 时间，主体为提取摘要。
/// - AI 状态指示器：闪烁蓝点「AI 提取中…」或绿色对勾「已生成任务」。
/// - 支持左滑删除 / 右滑手动转化为任务。
///
/// 左滑删除自第五轮起**必须二次确认**：滑到触发位松手会停在原地等用户回答，
/// 而不是像 [Dismissible] 那样先把卡片滑出屏幕再问。
class InboxMessageCard extends StatelessWidget {
  const InboxMessageCard({
    super.key,
    required this.message,
    required this.now,
    required this.onTap,
    this.onDelete,
    this.onConfirmDelete,
    this.onConvert,
  });

  final InboxMessage message;
  final DateTime now;
  final VoidCallback onTap;

  /// 已确认删除后真正执行移除（含底部提示条与撤销）。
  final VoidCallback? onDelete;

  /// 左滑越过触发位时询问是否删除；返回 true 才继续。
  /// 为 null 表示不弹确认（直接删），仅用于不需要确认的场景。
  final Future<bool> Function()? onConfirmDelete;

  /// 右滑越过触发位时打开「转为任务」确认面板。
  ///
  /// **异步**：面板没关之前卡片会停在触发位等它，关了才滑回原位——左右两侧的
  /// 等待方式因此完全一致（左滑等的是删除确认弹窗）。
  final Future<void> Function()? onConvert;

  IconData _sourceIcon() {
    // 来源应用可能为空（历史数据 / 转发文本没带来源），给个中性图标，
    // 不要为了「总得有个图标」随便挑一个微信图标——那是编造来源。
    switch (message.origin.app) {
      case MessageSource.wechat:
        return Icons.chat_bubble_outline_rounded;
      case MessageSource.qq:
        return Icons.forum_outlined;
      case MessageSource.sms:
        return Icons.sms_outlined;
      case MessageSource.campus:
        return Icons.account_balance_outlined;
      case MessageSource.manual:
        return Icons.edit_note_outlined;
      case null:
        return Icons.help_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Widget card = AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: palette.brandSoft,
              borderRadius: BorderRadius.circular(AppSpacing.s),
            ),
            child: Icon(_sourceIcon(), size: 18, color: palette.brand),
          ),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 来源在左、时间在右。用 spaceBetween + 来源侧 Flexible：
                // 空间富余时时间贴右边，空间不够时**先压来源标签**，
                // 时间（「11月12日 周三」这类，信息量更大）不会被挤掉。
                //
                // 来源是**结构化字段**拼出来的「应用 · 群名 · 发送人」，
                // 不是从正文里截的：正文里那句「学习委员：」不是发送人。
                // 群名太长时这里省略，点开详情能看到完整来源。
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Flexible(
                      child: MessageOriginLine(
                        origin: message.origin,
                        maxLines: 1,
                        baseStyle: AppTypography.overline(context)
                            .copyWith(letterSpacing: 0),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      AppDateUtils.relativeLabel(message.receivedAt, now),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(context),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  message.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body(context),
                ),
                const SizedBox(height: AppSpacing.s),
                // 处理过的消息给一个明确的标签，而不是继续显示「AI 提取中」
                // 这种过程态——用户需要一眼看出这条处理完了、是怎么处理的。
                // 「已转化」与「已归档」是两个不同结果：前者建了任务，
                // 后者只标记处理完毕，所以标签文案与色调都要分开。
                if (message.isConverted)
                  const StatusTag(
                    label: '已转化（演示）',
                    tone: StatusTone.success,
                    icon: Icons.task_alt_rounded,
                  )
                else if (message.isArchived)
                  const StatusTag(
                    label: '已归档（演示）',
                    tone: StatusTone.neutral,
                    icon: Icons.inventory_2_outlined,
                  )
                else
                  _AiIndicator(message: message),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Icon(Icons.chevron_right_rounded,
              size: 18, color: palette.textHint),
        ],
      ),
    );

    if (onDelete == null && onConvert == null) {
      return card;
    }

    // 第 15 节：左滑删除，右滑手动转化为任务。
    // 两侧走同一个 SwipeConfirmCard 状态机：滑到触发位停住 → 等外部确认 →
    // 确认则继续、取消则回弹。左滑确认后滑出屏幕并移除；右滑确认后归位，
    // 消息本身不删，只由页面把状态改成「已转化」。
    return SwipeConfirmCard(
      key: ValueKey<String>(message.id),
      onDismissed: onDelete,
      onConfirmEnd: onDelete == null
          ? null
          : () async {
              final Future<bool> Function()? ask = onConfirmDelete;
              if (ask == null) {
                return true;
              }
              return ask();
            },
      onStartAction: onConvert,
      startBackground: onConvert == null
          ? null
          : _SwipeBackground(
              alignment: Alignment.centerLeft,
              color: palette.brandFill,
              icon: message.isConverted
                  ? Icons.task_alt_rounded
                  : Icons.playlist_add_check_rounded,
              // 已转化的消息仍可右滑（会提示不能重复创建），背景字样如实改成
              // 「已转化」，而不是继续写「转为任务」引诱用户再点一次。
              label: message.isConverted ? '已转化' : '转为任务',
            ),
      endBackground: _SwipeBackground(
        alignment: Alignment.centerRight,
        color: palette.danger,
        icon: Icons.delete_outline_rounded,
        label: '删除',
      ),
      child: card,
    );
  }
}

/// 未处理状态指示器（四态各一句）。
///
/// | 状态 | 显示 | 颜色 |
/// |---|---|---|
/// | AI 提取中 | 闪烁圆点 + 「AI 提取中（演示）」 | info（蓝） |
/// | 识别失败 | 感叹号 + 「识别失败（演示）」 | warning（琥珀） |
/// | 待确认 | 勾选框 + 「待确认（演示）」 | brand（蓝） |
/// | 疑似重复 | 复制图标 + 「疑似重复（演示）」 | warning（琥珀） |
///
/// **只负责「还没处理完」的四种状态**：已生成任务 / 已归档是处理结果，
/// 由 [StatusTag] 表达（见 `InboxMessageCard.build`）。两者混在这一个组件里时，
/// 归档会被显示成「已生成任务」的绿勾，等于谎报建过任务。
///
/// **所有文案都带「（演示）」**：首页已经明确写「AI 功能尚未启用」，
/// 如果这里再裸写「AI 提取中…」「已生成任务」，两处说法会互相打脸，
/// 用户会以为 AI 真的在分析他的消息、真的建了任务。
///
/// **只有「提取中」会闪**：闪烁是无限循环动画，`pumpAndSettle` 碰到就卡死。
/// 把四种状态都做成闪烁，会让一半消息卡片变成测试和低端机上的定时器负担。
class _AiIndicator extends StatelessWidget {
  const _AiIndicator({required this.message});

  final InboxMessage message;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    final (String text, Color ink, IconData? icon) = switch (message.status) {
      MessageStatus.analyzing => ('AI 提取中（演示）', palette.infoInk, null),
      MessageStatus.failed => (
          '识别失败（演示）',
          palette.warningInk,
          Icons.error_outline_rounded,
        ),
      MessageStatus.review => (
          '待确认（演示）',
          palette.brandInk,
          Icons.radio_button_unchecked_rounded,
        ),
      MessageStatus.duplicate => (
          '疑似重复（演示）',
          palette.warningInk,
          Icons.content_copy_rounded,
        ),
      // 已转化的状态由外层 StatusTag 接走，走不到这里；真走到了也不谎报。
      MessageStatus.converted ||
      MessageStatus.archived =>
        ('已处理（演示）', palette.textSecondary, Icons.check_rounded),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (message.isAnalyzing)
          _BlinkingDot(color: palette.info)
        else if (icon != null)
          Icon(icon, size: 14, color: ink),
        const SizedBox(width: AppSpacing.xs),
        // 窄屏 + 大字体下「疑似重复（演示）」会略宽于可用宽度，交给
        // Flexible + 省略号收住，不让它在 320dp 上挤出 0.5px 的黄黑条。
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.caption(context).copyWith(color: ink),
          ),
        ),
      ],
    );
  }
}

/// 闪烁蓝点（AI 提取中）。
class _BlinkingDot extends StatefulWidget {
  const _BlinkingDot({required this.color});

  final Color color;

  @override
  State<_BlinkingDot> createState() => _BlinkingDotState();
}

class _BlinkingDotState extends State<_BlinkingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  bool _running = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 动画的启停在 didChangeDependencies 里同步：build 里启动动画会
    // 触发监听者 markNeedsBuild，直接抛「setState during build」。
    _syncAnimation();
  }

  void _syncAnimation() {
    final bool reduce = context.reduceMotion;
    if (reduce && _running) {
      _controller.stop();
      _running = false;
    } else if (!reduce && !_running) {
      _controller.repeat(reverse: true);
      _running = true;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
    );
    // 系统开启「减少动画」时只显示常亮点：反复呼吸对前庭敏感用户不友好。
    if (context.reduceMotion) {
      return dot;
    }
    return FadeTransition(
      opacity: Tween<double>(begin: 0.3, end: 1.0).animate(_controller),
      child: dot,
    );
  }
}

/// 滑动漏出的底层操作图标。
class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      margin: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 20, color: palette.onBrand),
          const SizedBox(width: AppSpacing.xs),
          Text(label,
              style: AppTypography.bodyStrong(context)
                  .copyWith(color: palette.onBrand, fontSize: 13)),
        ],
      ),
    );
  }
}
