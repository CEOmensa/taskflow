import 'inbox_message.dart';

/// 消息的筛选口径（V2.7 起**只作为语义标识**，不再是界面上的一排 Chip）。
///
/// ## 为什么还留着
///
/// 「我的 → 数据管理 → 消息」和概览的统计格在跳进消息页时会带一个
/// `InboxFilter.pending`，表达「我是从『待处理』这个数点进来的」。V2.7 B3
/// 之后消息页只有「待处理 + 已处理汇总卡」两层结构，这个参数**不影响界面**，
/// 保留它只为不动三处调用点。
///
/// ## 为什么删掉了 label 与 chips
///
/// 原来这里有七个带中文名的筛选项（「待识别」「待确认」「已生成任务」
/// 「疑似重复」…），B8 收口时确认：**没有任何界面在渲染它们**，而
/// 「已生成任务」这类措辞还停在「任务」的旧命名上（现在叫清单）。
/// 留着标签就等于留着一段随时会被误用的旧文案，所以整组删除。
/// 判定逻辑 [matches] 保留：它表达的「哪些状态算待处理」仍然是对的。
enum InboxFilter {
  /// 全部消息。
  all,

  /// 还需要用户做点什么（待识别 / 识别失败 / 待确认 / 疑似重复的合集）。
  pending,

  /// 已识别、等用户确认。
  analyzing,

  /// 用户确认后才可能转成安排。
  review,

  /// 已转成安排。
  converted,

  /// 疑似重复，等用户判断。
  duplicate,

  /// 处理完了但没建安排（例如只是一条通知）。
  archived;

  /// 这条消息是否属于当前筛选。
  bool matches(InboxMessage message) {
    switch (this) {
      case InboxFilter.all:
        return true;
      case InboxFilter.pending:
        return message.isPending;
      // 「待识别」把「还在提取」和「提取失败」放在一起：
      // 对用户来说两者都是「还没给我结果」，分开反而要多点一次。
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
}
