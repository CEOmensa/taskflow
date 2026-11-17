import 'package:flutter/foundation.dart';

/// AI 会话条数的**只读统计**。
///
/// 为什么需要单独一个类：AI 助手的消息列表是页面局部状态（流式输出、
/// 定时器、滚动位置都和它绑在一起），为了在「我的」页面显示一个数字
/// 就把整个消息表提成全局单例，代价大于收益。
///
/// 所以改成「**页面上报条数**」：AI 页面每次消息变化调用 [report]，
/// 这里只持有最新数字并通知监听者。「我的 → 数据管理 → 聊天记录」
/// 读的是这个数字，与 AI 页面当前显示的会话条数一致。
///
/// 它只记数，不存内容——不构成第二份消息数据源。
class AiChatStats extends ChangeNotifier {
  AiChatStats._();

  static final AiChatStats instance = AiChatStats._();

  int _messageCount = 0;

  /// 当前会话的消息条数（用户消息 + AI 回复，都算）。
  int get messageCount => _messageCount;

  /// AI 页面在消息增删后上报。
  void report(int count) {
    if (_messageCount == count) {
      return;
    }
    _messageCount = count;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _messageCount = 0;
  }
}
