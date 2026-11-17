import 'inbox_message.dart';

/// 消息列表的筛选维度（对齐策划案 4.4）。
///
/// 放在 shared 层而不是 inbox_page.dart：工作台、概览、AI 卡片都可能需要
/// 指定「打开消息并只看未处理」，它们不该为了一个枚举去 import 整个页面。
///
/// ## 口径约定（三处必须一致）
///
/// 概览页的「待处理消息」统计、「我的 → 消息」格子、消息页的筛选 chips
/// 读的都是这里 [matches] 的判断，不各自写 if。
///
/// - [pending] 「未处理」是**合集**：待识别 + 识别失败 + 待确认 + 疑似重复。
///   这四态的共同点是「还需要用户做点什么」。
/// - [converted] 与 [archived] 是**两个独立口径**：归档不创建任务，
///   所以归档的消息绝不能出现在「已生成任务」里，两者计数也不能合并。
enum InboxFilter {
  all('全部'),
  pending('未处理'),
  analyzing('待识别'),
  review('待确认'),
  converted('已生成任务'),
  duplicate('疑似重复'),
  archived('已归档');

  const InboxFilter(this.label);

  final String label;

  /// 这条消息是否属于当前筛选。
  bool matches(InboxMessage message) {
    switch (this) {
      case InboxFilter.all:
        return true;
      case InboxFilter.pending:
        return message.isPending;
      // 「待识别」把「AI 还在提取」和「提取失败」放在一起：
      // 对用户来说两者都是「AI 还没给我结果」，分开反而要多点一次。
      case InboxFilter.analyzing:
        return message.isAnalyzing || message.isFailed;
      case InboxFilter.review:
        return message.isReview;
      case InboxFilter.converted:
        return message.isConverted;
      case InboxFilter.duplicate:
        return message.isDuplicate;
      case InboxFilter.archived:
        return message.isArchived;
    }
  }

  /// 列表里实际展示的筛选项。
  ///
  /// 「全部」在最前，「未处理」紧随其后（最常用），其余按处理流程排列。
  /// 七项在窄屏上会换行，所以页面用的是 `Wrap` 而不是横向 `ListView`。
  static const List<InboxFilter> chips = <InboxFilter>[
    InboxFilter.all,
    InboxFilter.pending,
    InboxFilter.analyzing,
    InboxFilter.review,
    InboxFilter.duplicate,
    InboxFilter.converted,
    InboxFilter.archived,
  ];
}
