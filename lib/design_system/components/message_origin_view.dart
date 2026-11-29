import 'package:flutter/material.dart';

import '../../shared/models/message_origin.dart';
import '../colors.dart';
import '../spacing.dart';
import '../typography.dart';

/// 单行来源文案：`微信 · 高数学习群 · 张三`。
///
/// 用在消息卡片与任务卡片这种「一行放不下就省略」的位置：
///
/// - 应用名加粗，群名与发送人常规字重——三者共用一个 `·` 分隔符，靠字重
///   与顺序区分，不必为「群名」再造一个彩色标签（那会让卡片变成标签墙）；
/// - **占位词（「发送人未知」这类）用斜体**：斜体是「这不是读到的内容」的
///   视觉信号，比换颜色安全——两种主题下斜体都不影响对比度；
/// - 只给 [maxLines] 行、超出补省略号。完整来源由详情页的
///   [MessageOriginBlock] 逐行列出，这里截断不会丢信息。
class MessageOriginLine extends StatelessWidget {
  const MessageOriginLine({
    super.key,
    required this.origin,
    this.icon,
    this.maxLines = 1,
    this.baseStyle,
  });

  final MessageOrigin origin;

  /// 行首小图标（任务卡片用；消息卡片左侧已有来源应用图标，传 null）。
  final IconData? icon;

  final int maxLines;

  /// 覆盖基础字号。默认跟随 `caption`（12sp / 次要色）。
  ///
  /// 消息卡片顶部用的是更小的 `overline`，那里传进来即可——不再为「小一号的
  /// 来源行」复制一个组件。
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final TextStyle base = (baseStyle ?? AppTypography.caption(context))
        .copyWith(color: palette.textSecondary);

    final List<MessageOriginPart> parts = origin.parts;
    final List<InlineSpan> spans = <InlineSpan>[];
    for (int i = 0; i < parts.length; i++) {
      if (i > 0) {
        spans.add(TextSpan(
          text: ' · ',
          style: base.copyWith(color: palette.textHint),
        ));
      }
      final MessageOriginPart part = parts[i];
      spans.add(TextSpan(
        text: part.text,
        style: part.inferred
            ? base.copyWith(fontStyle: FontStyle.italic)
            // 第一个片段是应用名，加粗拉开层级。
            : (i == 0 ? base.copyWith(fontWeight: FontWeight.w600) : base),
      ));
    }

    final Widget text = Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: base,
    );

    if (icon == null) {
      return text;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 13, color: palette.textHint),
        const SizedBox(width: 5),
        Flexible(child: text),
      ],
    );
  }
}

/// 完整的来源信息块：应用 / 类型 / 群名称 / 发送人 逐行列出。
///
/// 用在**详情**里（消息详情面板、任务详情页）：卡片上被省略号截掉的长群名
/// 在这里换行显示完整内容，缺字段的行如实写「未知」。
///
/// 只在群聊里列「群名称」——给私聊摆一行「群名称 未知」是凭空告诉用户
/// 「这里本该有个群名」，那是误导。
class MessageOriginBlock extends StatelessWidget {
  const MessageOriginBlock({
    super.key,
    required this.origin,
    this.labelWidth = 64,
    this.missingSuffix = '未知',
  });

  final MessageOrigin origin;

  /// 左侧标签列宽。任务详情页与消息详情面板共用同一个值，两边对齐。
  final double labelWidth;

  /// 缺字段时接在字段名后面的词（`发送人` + 后缀）。
  ///
  /// 默认「未知」——手动录入 / 历史数据里这一项本来就没填。
  /// 系统通知来的消息传「未提供」：**系统没有给**这一项，与「我们没填」
  /// 不是一回事，用词不能含混（2026-11-29 长正文专项）。
  final String missingSuffix;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    if (origin.isEmpty) {
      // 老模拟数据 / 转发文本：不摆四行「未知」，一句话说清楚就够了。
      return Text(
        '来源未知：这条消息没有携带来源信息'
        '（手动录入时没选来源，或历史数据本身缺这一项）',
        style: AppTypography.caption(context).copyWith(
          color: palette.textSecondary,
          fontStyle: FontStyle.italic,
        ),
      );
    }

    final bool isGroup = origin.type == MessageSourceType.group;
    final List<Widget> rows = <Widget>[
      _row(
        context,
        '来源应用',
        // 项目五：系统通知来的消息，`app` 只能粗分成「微信 / QQ / … / 其他应用」，
        // 真正有用的是由包名映射出的 [MessageOrigin.appName]。
        // 这里必须走 [MessageOrigin.appLabel]（优先 appName），
        // 否则 `com.android.shell` 这种包会在详情里显示成「其他应用」，
        // 与卡片上方的「Shell」自相矛盾。
        origin.hasApp ? origin.appLabel : null,
        missing: '应用$missingSuffix',
      ),
      _row(
        context,
        '来源类型',
        origin.type?.label,
        missing: '来源类型$missingSuffix',
      ),
      if (isGroup || origin.hasGroupName)
        _row(
          context,
          '群名称',
          origin.groupName,
          missing: '群聊名称$missingSuffix',
        ),
      _row(
        context,
        '发送人',
        // 一条通知里有好几个人说话：写「多位发送人」，并把每一条的
        // 发送人留在正文的逐条列表里，不在这里挑一个人代表全部。
        origin.multipleSenders ? '多位发送人' : origin.sender,
        missing: '发送人$missingSuffix',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < rows.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.s),
          rows[i],
        ],
      ],
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String? value, {
    required String missing,
  }) {
    final AppPalette palette = context.palette;
    final bool absent = value == null || value.trim().isEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: labelWidth,
          child: Text(
            label,
            style: AppTypography.caption(context),
          ),
        ),
        Expanded(
          child: Text(
            absent ? missing : value.trim(),
            // 长群名、长昵称在这里**换行**，不截断：详情页就是给用户看全的地方。
            style: AppTypography.body(context).copyWith(
              color: absent ? palette.textSecondary : palette.textPrimary,
              fontStyle: absent ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ),
      ],
    );
  }
}
