import '../../../core/utils/date_utils.dart';
import '../../../shared/models/task_item.dart';
import '../domain/assistant_query.dart';
import '../model/ai_chat_message.dart';

/// 一次模拟回复：文字 + 可选的一张结构化卡片。
class AiReply {
  const AiReply({required this.text, this.cardKind, this.card});

  final String text;
  final AiCardKind? cardKind;
  final Object? card;
}

/// 演示模式的**文案与占位数据**。
///
/// ## v3.1.2 删掉了什么
///
/// 旧版本在这里用关键词匹配生成四类答复，其中两条是编的：
/// - 「帮我安排今天」固定吐出「晚上 19:00–20:30，避开白天的课」——应用
///   没有空闲时段表，这个时间段是写死的；
/// - 「分析本周效率」把「已完成 / 全部任务」当成本周完成率。
///
/// 四张快捷卡片现在走 `AssistantQueryEngine`：真正读本机的安排、按真实
/// 截止时间分组排序。这里只剩欢迎语、历史占位和一句「没听懂」。
class AiMockData {
  const AiMockData._();

  /// 快捷指令。定义在 [AssistantQueryEngine] 里，卡片点按走精确映射——
  /// 保证「显示的指令」和「识别的指令」不会因为两处各写一份而漂移。
  static List<String> get quickCommands => AssistantQueryEngine.quickCommands;

  /// 首次进入时的欢迎语。
  ///
  /// [modelReady] 必须传**真实**状态：本地模型可用时还写「演示模式」，
  /// 会让用户以为回复是预设的；反过来，模型没加载却写「由本地模型生成」，
  /// 就是伪造。两句话都只描述此刻为真的那一句。
  static AiChatMessage greeting(
    DateTime now,
    List<TaskItem> tasks, {
    bool modelReady = false,
    bool modelLoaded = false,
  }) {
    return AiChatMessage(
      id: 'ai-greeting',
      role: AiRole.assistant,
      text: greetingText(
        now,
        tasks,
        modelReady: modelReady,
        modelLoaded: modelLoaded,
      ),
    );
  }

  /// 欢迎语正文。单独拆出来，是为了在模型加载完成后能就地换掉这句话。
  ///
  /// 三种状态都要能如实说：已验证可用 / 已加载但还没验证 / 没有模型。
  static String greetingText(
    DateTime now,
    List<TaskItem> tasks, {
    bool modelReady = false,
    bool modelLoaded = false,
  }) {
    final int pending = tasks.where((TaskItem t) => !t.isCompleted).length;
    if (modelReady) {
      return '你好，我是 TaskFlow 助手。本地模型已加载。\n'
          '你有 $pending 项未完成任务。可以问我安排，也可以让我帮你记录。';
    }
    if (modelLoaded) {
      return '你好，我是 TaskFlow 助手。本地模型已加载，发送时将先验证。\n'
          '你有 $pending 项未完成任务。';
    }
    return '你好，我是 TaskFlow 助手。尚未加载模型，请先选择模型。\n'
        '你有 $pending 项未完成任务，可以先查看已有安排。';
  }

  /// 历史会话（演示占位，点开只有说明，没有真实记录）。
  static List<(String title, String timeLabel)> history(DateTime now) {
    return <(String, String)>[
      ('今天的学习安排', AppDateUtils.dayOnlyLabel(now, now)),
      ('本周效率复盘', '演示记录 · 2 天前'),
      ('高数期中复习计划', '演示记录 · 5 天前'),
    ];
  }

  /// 没有加载模型时，对「不是查询」的输入如实说明能力边界。
  ///
  /// 不假装理解、不编答案、更不会写库。查询类输入走不到这里——它们由
  /// [AssistantQueryEngine] 直接回答。
  static AiReply reply({
    required String input,
    required DateTime now,
    required List<TaskItem> tasks,
  }) {
    return const AiReply(
      text:
          '当前是演示模式：没有加载本地模型，这句话我理解不了，也不会替你把事情记下来。\n'
          '上面的四张卡片可以直接点——它们不依赖模型，会用本机数据算出结果。'
          '要记新建的任务，请先在「AI 模型管理」里导入并加载一个模型。',
    );
  }

  // ---------------------------------------------------------------------------
  // 模拟流式输出
  // ---------------------------------------------------------------------------

  /// 把一段文字切成「逐段显示」的片段。
  ///
  /// 按句末标点与换行切，不按字符切：逐字跳动会让人盯着光标而不是内容，
  /// 而且中文字符逐字淡入的开销比整句高得多。
  static List<String> segments(String text) {
    final List<String> result = <String>[];
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      buffer.write(text[i]);
      final String ch = text[i];
      final bool end = ch == '。' || ch == '！' || ch == '？' || ch == '\n';
      if (end) {
        result.add(buffer.toString());
        buffer.clear();
      }
    }
    if (buffer.isNotEmpty) {
      result.add(buffer.toString());
    }
    return result;
  }
}
