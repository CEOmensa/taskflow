/// 消息来源应用。
///
/// ## 项目五的语义变化
///
/// 项目一起这个枚举只用于演示数据的标签与配色。项目五接入 Android
/// 系统通知监听之后，[wechat] / [qq] 这些值**可能真的来自系统通知**——
/// 但来源永远是「用户手机弹出的那条通知」，不是应用内部的聊天记录。
/// 详情页的「接收方式」字段会明确写出这一点（见 `CaptureChannel`）。
///
/// ## 为什么不靠枚举装下所有应用
///
/// 手机上装什么应用无法穷举。枚举只覆盖常见来源，用来给卡片配色 / 图标；
/// 真正的应用名走 [MessageOrigin.appName]（由包名映射得到，可以是任意
/// 字符串）。映射不到枚举时归到 [other]，界面显示真实应用名而不是「其他」。
enum MessageSource {
  wechat('微信'),
  qq('QQ'),
  sms('短信'),
  campus('教务通知'),
  manual('手动录入'),

  // ---- 项目五：系统通知里常见的来源 ----
  wecom('企业微信'),
  dingtalk('钉钉'),
  feishu('飞书'),
  chaoxing('学习通'),

  /// 包名映射不到上面任何一个。界面显示 [MessageOrigin.appName]，
  /// 拿不到应用名时显示「应用未知」——**不会**把真名换成「其他应用」。
  other('其他应用');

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
/// ## 项目五补的第五个字段
///
/// 系统通知只给包名，应用名要映射出来。枚举 [MessageSource] 装不下任意
/// 应用，所以加了 [appName]：它就是「由包名映射出的应用显示名」。
/// 它不改变四个字段的语义，也不参与「是不是群聊」这类判断，只负责显示。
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
    this.appName,
    this.type,
    this.groupName,
    this.sender,
    this.multipleSenders = false,
  });

  /// 一条通知里出现了**多位发送人**（V2.18）。
  ///
  /// 系统给的结构化消息里逐条带了发送人，且不止一个。这种情况下
  /// [sender] 必须留空——把其中一位写成「这条消息的发送人」，等于让
  /// 他替整段对话发言。界面改显示「多位发送人」，具体每句话是谁说的
  /// 在详情页逐条列出。
  ///
  /// 为 `true` 时 [sender] 恒为 null，两者不并存。
  final bool multipleSenders;

  /// 来源完全未知（历史模拟数据、或转发来的纯文本）。
  static const MessageOrigin unknown = MessageOrigin();

  /// 来源应用，例如微信。
  final MessageSource? app;

  /// 由包名映射出来的**应用显示名**（项目五）。
  ///
  /// 为什么不只用 [app] 的枚举标签：手机上装什么应用无法穷举，同一个
  /// 枚举也可能对应不同发行版（例如 "微信" 与 "WeChat"）。系统通知里
  /// 拿到的是包名，映射出来的名字才是最接近事实的那个。
  ///
  /// 为空表示「没有拿到应用名」，此时回退到 [app] 的标签；两者都没有
  /// 才显示「应用未知」。**不从正文里猜应用名。**
  final String? appName;

  /// 来源类型：群聊 / 私聊 / 其他。
  final MessageSourceType? type;

  /// 群名称，只有群聊才有。
  final String? groupName;

  /// 发送人昵称。
  ///
  /// 群聊里是群成员，私聊里是对方。取不到时为空——留空比编一个「某人」好。
  final String? sender;

  /// 有没有拿到应用这一层信息（枚举或名字任一即可）。
  bool get hasApp => app != null || _clean(appName) != null;

  /// 四个字段全空（「多位发送人」也算一条来源信息，不算空）。
  bool get isEmpty =>
      app == null &&
      _clean(appName) == null &&
      type == null &&
      _clean(groupName) == null &&
      _clean(sender) == null &&
      !multipleSenders;

  bool get isNotEmpty => !isEmpty;

  /// 群聊且拿到了群名称。
  bool get hasGroupName => _clean(groupName) != null;

  /// 拿到了发送人（或确认有多个发送人）。
  bool get hasSender => multipleSenders || _clean(sender) != null;

  /// 应用显示名：映射出的真名优先，其次枚举标签，最后「应用未知」。
  String get appLabel {
    final String? name = _clean(appName);
    if (name != null) {
      return name;
    }
    return app?.label ?? '应用未知';
  }

  String get typeLabel => type?.label ?? '来源类型未知';

  String get groupLabel => _clean(groupName) ?? '群聊名称未知';

  String get senderLabel {
    if (multipleSenders) {
      return '多位发送人';
    }
    return _clean(sender) ?? '发送人未知';
  }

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
    // 「多位发送人」时 sender 必为空，这里统一走占位分支。
    final String? person = multipleSenders ? null : _clean(sender);
    // 这是从系统结构里**数出来的**事实（≥2 位），不是猜的名字，
    // 所以不加 inferred 斜体；真正缺发送人时才用斜体占位。
    final MessageOriginPart senderPart = multipleSenders
        ? const MessageOriginPart('多位发送人')
        : (person == null
            ? const MessageOriginPart('发送人未知', inferred: true)
            : MessageOriginPart(person));

    if (isEmpty) {
      return const <MessageOriginPart>[
        MessageOriginPart('来源未知', inferred: true),
      ];
    }

    switch (type) {
      case MessageSourceType.group:
        return <MessageOriginPart>[
          if (!hasApp)
            const MessageOriginPart('应用未知', inferred: true)
          else
            MessageOriginPart(appLabel),
          group == null
              ? const MessageOriginPart('群聊名称未知', inferred: true)
              : MessageOriginPart(group),
          senderPart,
        ];
      case MessageSourceType.direct:
        return <MessageOriginPart>[
          if (!hasApp)
            const MessageOriginPart('应用未知', inferred: true)
          else
            MessageOriginPart(appLabel),
          senderPart,
        ];
      // 其他来源（短信、教务通知、手动录入）与「类型未知」：
      // 有什么写什么，不虚构一个「群聊」或「私聊」的身份。
      case MessageSourceType.other:
      case null:
        return <MessageOriginPart>[
          if (hasApp) MessageOriginPart(appLabel),
          if (group != null) MessageOriginPart(group),
          if (multipleSenders || person != null) senderPart,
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
      _clean(other.appName) == _clean(appName) &&
      other.type == type &&
      _clean(other.groupName) == _clean(groupName) &&
      _clean(other.sender) == _clean(sender) &&
      other.multipleSenders == multipleSenders;

  @override
  int get hashCode => Object.hash(
        app,
        _clean(appName),
        type,
        _clean(groupName),
        _clean(sender),
        multipleSenders,
      );

  @override
  String toString() => 'MessageOrigin($compactLabel)';
}
