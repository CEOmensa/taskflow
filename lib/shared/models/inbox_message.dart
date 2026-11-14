import '../../core/utils/date_utils.dart';

/// 消息来源应用。项目一不监听通知、不接收分享，仅演示来源标签。
enum MessageSource {
  wechat('微信'),
  qq('QQ'),
  sms('短信'),
  campus('教务通知'),
  manual('手动录入');

  const MessageSource(this.label);

  final String label;
}

/// 消息处理状态。
enum MessageStatus {
  pending('待处理'),
  recognized('已识别'),
  converted('已转任务'),
  archived('已归档');

  const MessageStatus(this.label);

  final String label;
}

/// 收集箱消息（项目一仅用于 UI 演示）。
class InboxMessage {
  const InboxMessage({
    required this.id,
    required this.source,
    required this.summary,
    required this.detail,
    required this.receivedAt,
    required this.status,
    this.convertedToTask = false,
  });

  final String id;
  final MessageSource source;
  final String summary;
  final String detail;
  final DateTime receivedAt;
  final MessageStatus status;
  final bool convertedToTask;

  String get sourceLabel => source.label;

  String get statusLabel => status.label;

  String get receivedLabel =>
      AppDateUtils.relativeLabel(receivedAt, DateTime.now());
}
