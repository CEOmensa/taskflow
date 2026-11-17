import '../../../core/utils/app_clock.dart';
import '../../../shared/models/inbox_message.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 项目一不监听 Android 通知、不接收系统分享、不做 AI 识别。
/// 这些消息仅用于验证搜索、筛选、卡片点击与空状态。
///
/// **状态分布是刻意配的**（V2.1 对齐策划案 4.4 的六态）：
/// 7 条里「未处理」5 条，分别是 AI 提取中 1、待确认 2、疑似重复 1、识别失败 1，
/// 另外已生成任务 1、已归档 1。这个 5 条的口径被概览统计、消息筛选、
/// 「我的」格子三处共用，改种子数据时三处会一起变——这是有意为之。
class InboxMockData {
  const InboxMockData._();

  static List<InboxMessage> items([DateTime? now]) {
    final DateTime base = now ?? AppClock.now();

    return <InboxMessage>[
      InboxMessage(
        id: 'msg-001',
        source: MessageSource.campus,
        summary: '【教务通知】关于第 10 周课程调整的说明',
        detail: '因运动会场地占用，11 月 18 日（周三）下午第 5-6 节课程调整至周六上午，请相互转告。',
        receivedAt: base.subtract(const Duration(minutes: 26)),
        // 刚进来 26 分钟、还没出识别结果 —— 卡片上显示「AI 提取中」的转圈。
        status: MessageStatus.analyzing,
      ),
      InboxMessage(
        id: 'msg-007',
        source: MessageSource.wechat,
        summary: '社团部长：明天下午五点前把活动策划发我',
        detail: '社团部长：明天下午五点前把活动策划发我，记得带上预算表。',
        receivedAt: base.subtract(const Duration(minutes: 40)),
        status: MessageStatus.review,
      ),
      InboxMessage(
        id: 'msg-002',
        source: MessageSource.wechat,
        summary: '学习委员：高数作业明天上课前交，别忘啦',
        detail: '学习委员：高数作业明天上课前交，别忘啦，教材 P78 第 1、4、7 题。',
        receivedAt: base.subtract(const Duration(hours: 2)),
        status: MessageStatus.review,
      ),
      InboxMessage(
        id: 'msg-003',
        source: MessageSource.qq,
        summary: '实验小组：周六早上九点实验室集合',
        detail: '实验小组：周六早上九点实验室集合，记得带打印好的预习报告。',
        receivedAt: base.subtract(const Duration(hours: 5)),
        status: MessageStatus.converted,
        convertedToTask: true,
      ),
      InboxMessage(
        id: 'msg-004',
        source: MessageSource.sms,
        summary: '【图书馆】您预约的研讨间将于 19:30 到期',
        detail: '【图书馆】您预约的研讨间 2 将于 19:30 到期，如需续用请在小程序内操作。',
        receivedAt: base.subtract(const Duration(days: 1, hours: 3)),
        // 图书馆的到期提醒里没有「要做的事」，规则提取不出结果 —— 识别失败。
        status: MessageStatus.failed,
      ),
      InboxMessage(
        id: 'msg-005',
        source: MessageSource.manual,
        summary: '记一笔：买电路实验用的面包板',
        detail: '手动录入：下周二之前买一块面包板和若干杜邦线。',
        receivedAt: base.subtract(const Duration(days: 2)),
        status: MessageStatus.archived,
      ),
      InboxMessage(
        id: 'msg-006',
        source: MessageSource.wechat,
        summary: '班长：四级模拟考准考证记得打印',
        detail: '班长：四级模拟考准考证记得打印，考场在教三楼 401。',
        receivedAt: base.subtract(const Duration(days: 3, hours: 4)),
        // 「准考证记得打印」与已有的「英语四级模拟考」高度相似 —— 疑似重复。
        status: MessageStatus.duplicate,
      ),
    ];
  }
}
