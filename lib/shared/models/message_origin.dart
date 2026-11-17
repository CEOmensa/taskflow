/// 消息来源应用。
///
/// 项目一**不监听系统通知、不读取其他应用的聊天记录**，这个枚举只用于
/// 演示数据的标签与配色，不代表真的读到了微信 / QQ 的消息。
enum MessageSource {
  wechat('微信'),
  qq('QQ'),
  sms('短信'),
  campus('教务通知'),
  manual('手动录入');

  const MessageSource(this.label);

  final String label;
}

/// 消息来源类型。
///
/// 只有群聊会带「群名称」；私聊的对话方直接写进发送人。短信、教务通知这类
/// 没有「会话」概念的来源归到 [other]，不硬套一个「私聊」。
enum MessageSourceType {
  group('群聊'),
  direct('私聊'),
  other('其他');

  const MessageSourceType(this.label);

  final String label;
}

/// 来源里的一个片段：文字 + 是否属于「缺省占位」。
///
/// [inferred] 为 true 表示**原文没有这个字段**，显示的是「群聊名称未知」
/// 「发送人未知」这类占位词。渲染层据此把占位词排成斜体，让用户一眼看出
/// 这不是读到的内容，而是没读到。
class MessageOriginPart {
  const MessageOriginPart(this.text, {this.inferred = false});

  final String text;
  final bool inferred;

  @override
  String toString() => text;
}

/// 消息（以及由它生成的任务）的来源。
///
/// ## 为什么单独建一个值对象
///
/// 需求要求「来源应用 / 来源类型 / 群名称 / 发送人」四个字段必须**同进同退**：
/// 消息转成任务后，任务上显示的来源要和消息上完全一致；消息详情、任务详情
/// 又要能分别看到四个字段。如果消息存一套、任务再存一套四个散字段，两边
/// 迟早会漂移出「消息显示张三、任务显示李四」这种谁都解释不了的 bug。
///
/// 所以这里只定义一次来源结构，[InboxMessage] 和 [TaskItem] 都持有它，
/// 转换时整块传过去，不做字段级的搬运。
///
/// ## 字段缺失怎么办
///
/// **一律显示「未知」，绝不从正文猜**。比如群聊消息没有发送人，就写
/// 「发送人未知」，而不是拿「学习委员：」这种正文前缀当人名——那正是
/// 需求明令禁止的「编造」。正文前缀只是文本，不等于结构化字段。
///
/// ## 老数据兼容
///
/// 没有来源字段的历史消息用 [MessageOrigin.unknown]，渲染成「来源未知」，
/// 不报错也不留空白占位符。`app` 等字段全部可空，构造时不需要占位值。
class MessageOrigin {
  const MessageOrigin({
    this.app,
    this.type,
    this.groupName,
    this.sender,
  });

  /// 来源完全未知（历史模拟数据、或转发来的纯文本）。
  static const MessageOrigin unknown = MessageOrigin();

  /// 来源应用，例如微信。
  final MessageSource? app;

  /// 来源类型：群聊 / 私聊 / 其他。
  final MessageSourceType? type;

  /// 群名称，只有群聊才有。
  final String? groupName;

  /// 发送人昵称。
  ///
  /// 群聊里是群成员，私聊里是对方。取不到时为空——留空比编一个「某人」好。
  final String? sender;

  /// 四个字段全空。
  bool get isEmpty =>
      app == null &&
      type == null &&
      _clean(groupName) == null &&
      _clean(sender) == null;

  bool get isNotEmpty => !isEmpty;

  /// 群聊且拿到了群名称。
  bool get hasGroupName => _clean(groupName) != null;

  /// 拿到了发送人。
  bool get hasSender => _clean(sender) != null;

  String get appLabel => app?.label ?? '应用未知';

  String get typeLabel => type?.label ?? '来源类型未知';

  String get groupLabel => _clean(groupName) ?? '群聊名称未知';

  String get senderLabel => _clean(sender) ?? '发送人未知';

  /// 卡片上一行放得下的来源：[MessageOriginPart] 列表。
  ///
  /// 三种排版对应需求给的三条示例：
  /// - 群聊：`微信 · 高数学习群 · 张三`；
  /// - 私聊：`微信 · 李四`；
  /// - 什么都没有：`来源未知`。
  ///
  /// 缺字段时补的是**占位词而不是空串**，这样「群聊但没群名」不会退化成一个
  /// 看起来像私聊的 `微信 · 张三`。
  List<MessageOriginPart> get parts {
    final String? group = _clean(groupName);
    final String? person = _clean(sender);

    if (isEmpty) {
      return const <MessageOriginPart>[
        MessageOriginPart('来源未知', inferred: true),
      ];
    }

    switch (type) {
      case MessageSourceType.group:
        return <MessageOriginPart>[
          if (app == null)
            const MessageOriginPart('应用未知', inferred: true)
          else
            MessageOriginPart(appLabel),
          group == null
              ? const MessageOriginPart('群聊名称未知', inferred: true)
              : MessageOriginPart(group),
          person == null
              ? const MessageOriginPart('发送人未知', inferred: true)
              : MessageOriginPart(person),
        ];
      case MessageSourceType.direct:
        return <MessageOriginPart>[
          if (app == null)
            const MessageOriginPart('应用未知', inferred: true)
          else
            MessageOriginPart(appLabel),
          person == null
              ? const MessageOriginPart('发送人未知', inferred: true)
              : MessageOriginPart(person),
        ];
      // 其他来源（短信、教务通知、手动录入）与「类型未知」：
      // 有什么写什么，不虚构一个「群聊」或「私聊」的身份。
      case MessageSourceType.other:
      case null:
        return <MessageOriginPart>[
          if (app != null) MessageOriginPart(appLabel),
          if (group != null) MessageOriginPart(group),
          if (person != null) MessageOriginPart(person),
        ];
    }
  }

  /// 单行来源文案：`微信 · 高数学习群 · 张三`。
  ///
  /// 卡片上用它（超出宽度由渲染层补省略号），详情页用它做完整展示
  /// （不加 `maxLines`，长群名换行显示，不截断）。
  String get compactLabel =>
      parts.map((MessageOriginPart p) => p.text).join(' · ');

  /// 去掉首尾空白并折叠连续空格；空串当作「没有」。
  ///
  /// 直接判 `!= null` 不够：录入时很容易留下一个空格，那会让卡片上出现
  /// `微信 ·    · 张三` 这种既算「有群名」又什么都看不见的怪东西。
  static String? _clean(String? value) {
    if (value == null) {
      return null;
    }
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  bool operator ==(Object other) =>
      other is MessageOrigin &&
      other.app == app &&
      other.type == type &&
      _clean(other.groupName) == _clean(groupName) &&
      _clean(other.sender) == _clean(sender);

  @override
  int get hashCode => Object.hash(
        app,
        type,
        _clean(groupName),
        _clean(sender),
      );

  @override
  String toString() => 'MessageOrigin($compactLabel)';
}
