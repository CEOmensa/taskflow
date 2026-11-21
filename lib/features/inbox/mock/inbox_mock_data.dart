import '../../../core/utils/app_clock.dart';
import '../../../shared/models/inbox_message.dart';

/// ⚠️ 演示数据（DEMO ONLY）
///
/// 项目一不监听 Android 通知、不接收系统分享、不做 AI 识别。
/// 这些消息仅用于验证搜索、筛选、卡片点击与空状态。
///
/// **状态分布是刻意配的**（V2.1 对齐策划案 4.4 的六态）：
/// 10 条里「未处理」8 条，分别是 AI 提取中 2、待确认 4、疑似重复 1、识别失败 1，
/// 另外已生成任务 1、已归档 1。这个 8 条的口径被概览统计、消息筛选、
/// 「我的」格子三处共用，改种子数据时三处会一起变——这是有意为之。
///
/// **来源分布同样是刻意配的**（V2.2 消息来源优化），十条覆盖全部形态：
///
/// | 形态 | 卡片显示 | 哪条 |
/// |---|---|---|
/// | 群聊，字段齐全 | `微信 · 2024级高数A班学习交流群 · 李静` | msg-002 |
/// | 群聊，超长群名 | 同上，卡片省略、详情换行 | msg-002 |
/// | 群聊，缺发送人 | `微信 · 考研数学冲刺群 · 发送人未知` | msg-008 |
/// | 群聊，缺群名 | `微信 · 群聊名称未知 · 赵敏` | msg-009 |
/// | 私聊 | `微信 · 陈浩` | msg-006 |
/// | 其他来源（有发送人） | `短信 · 图书馆` | msg-004 |
/// | 只有应用 | `教务通知` | msg-001 |
/// | 手动录入 | `手动录入` | msg-005 |
/// | 来源完全缺失 | `来源未知` | msg-010 |
///
/// 「缺发送人 / 缺群名 / 完全缺失」这三条不是凑数：它们验证「界面必须明确
/// 提示、且绝不从正文猜测」——正文里明明写着「辅导员：」，但发送人字段
/// 该空就是空。
class InboxMockData {
  const InboxMockData._();

  /// 演示用「模拟新消息」的模板（V2.7 B7）。
  ///
  /// 为什么要有它：项目一不监听通知，所以「新消息」只可能来自手动导入或
  /// 这个按钮。五条模板刻意覆盖四种识别结果，方便真机走查 AI 接管：
  ///
  /// | # | 内容 | 分类器结果 |
  /// |---|---|---|
  /// | 0 | 高数期中考试 | 考试（高置信度） |
  /// | 1 | 高数作业提交 | 任务（高置信度） |
  /// | 2 | 约饭 | 个人安排（高置信度） |
  /// | 3 | 活动策划 + 社团 | **低置信度**（同时命中两类） |
  /// | 4 | 体能测试 | 考试（高置信度） |
  ///
  /// 每条都带完整来源（应用 / 类型 / 群名 / 发送人）与接收时间，
  /// 因为它们要签过「消息详情」的四件套展示。
  static const List<
      ({String summary, String detail, MessageOrigin origin})> simulatedTemplates =
      <({String summary, String detail, MessageOrigin origin})>[
    (
      summary: '班长：下周三上午 9:00 高等数学期中考试，教三楼 401',
      detail: '班长：下周三上午 9:00 在教三楼 401 进行高等数学期中考试，'
          '请带学生证和计算器，提前 15 分钟到场。',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '2024级高数A班学习交流群',
        sender: '李静',
      ),
    ),
    (
      summary: '学习委员：高数作业周五 17:00 前提交',
      detail: '学习委员：本周高数作业请在周五 17:00 前提交到学习通，'
          '逾期不补，题目在教材 P92 第 2、5、9 题。',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '2024级高数A班学习交流群',
        sender: '王宇',
      ),
    ),
    (
      summary: '室友：周六晚上一起去南门约饭',
      detail: '室友：周六晚上六点半在南门集合，一起去新开的那家店约饭，'
          '人多就换一家。',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.direct,
        sender: '陈浩',
      ),
    ),
    (
      summary: '社团部长：下周的活动策划要交，顺便约个时间',
      detail: '社团部长：下周的活动策划要交，顺便约个时间讨论一下流程和预算。',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '社团部长群',
        sender: '王宇',
      ),
    ),
    (
      summary: '体育委员：11 月 25 日上午体能测试',
      detail: '体育委员：11 月 25 日上午 8:30 进行体能测试，地点在田径场，'
          '请穿运动服和运动鞋，提前热身。',
      origin: MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '2024级电子 1 班',
        sender: '赵敏',
      ),
    ),
  ];

  /// 生成一条「模拟新消息」。
  ///
  /// [seq] 既是模板下标（取模），也是 id 的一部分——固定时钟下连续点两次
  /// 也必须得到两条不同的消息，否则第二次会撞主键被当成同一条。
  static InboxMessage simulated(DateTime now, int seq) {
    final ({String summary, String detail, MessageOrigin origin}) template =
        simulatedTemplates[seq % simulatedTemplates.length];
    return InboxMessage(
      id: 'sim-${now.microsecondsSinceEpoch}-$seq',
      origin: template.origin,
      summary: template.summary,
      detail: template.detail,
      receivedAt: now,
      status: MessageStatus.review,
    );
  }

  static List<InboxMessage> items([DateTime? now]) {
    final DateTime base = now ?? AppClock.now();

    return <InboxMessage>[
      InboxMessage(
        id: 'msg-001',
        // 只有应用，没有群名也没有发送人：教务通知是公告，本来就没有「谁」。
        origin: const MessageOrigin(
          app: MessageSource.campus,
          type: MessageSourceType.other,
        ),
        summary: '【教务通知】关于第 10 周课程调整的说明',
        detail: '因运动会场地占用，11 月 18 日（周三）下午第 5-6 节课程调整至周六上午，请相互转告。',
        receivedAt: base.subtract(const Duration(minutes: 26)),
        // 刚进来 26 分钟、还没出识别结果 —— 卡片上显示「AI 提取中」的转圈。
        status: MessageStatus.analyzing,
      ),
      InboxMessage(
        id: 'msg-007',
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '社团部长群',
          sender: '王宇',
        ),
        summary: '社团部长：明天下午五点前把活动策划发我',
        detail: '社团部长：明天下午五点前把活动策划发我，记得带上预算表。',
        receivedAt: base.subtract(const Duration(minutes: 40)),
        status: MessageStatus.review,
      ),
      InboxMessage(
        id: 'msg-002',
        // 超长群名（13 个字）：用来验证卡片省略 + 详情完整换行。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '2024级高数A班学习交流群',
          sender: '李静',
        ),
        summary: '学习委员：高数作业明天上课前交，别忘啦',
        detail: '学习委员：高数作业明天上课前交，别忘啦，教材 P78 第 1、4、7 题。',
        receivedAt: base.subtract(const Duration(hours: 2)),
        status: MessageStatus.review,
      ),
      InboxMessage(
        id: 'msg-003',
        origin: const MessageOrigin(
          app: MessageSource.qq,
          type: MessageSourceType.group,
          groupName: '大学物理实验第 3 小组',
          sender: '张岩',
        ),
        summary: '实验小组：周六早上九点实验室集合',
        detail: '实验小组：周六早上九点实验室集合，记得带打印好的预习报告。',
        receivedAt: base.subtract(const Duration(hours: 5)),
        status: MessageStatus.converted,
        convertedToTask: true,
      ),
      InboxMessage(
        id: 'msg-004',
        // 系统短信：不属于群聊也不属于私聊，归到「其他」，发送人是发送方名称。
        origin: const MessageOrigin(
          app: MessageSource.sms,
          type: MessageSourceType.other,
          sender: '图书馆',
        ),
        summary: '【图书馆】您预约的研讨间将于 19:30 到期',
        detail: '【图书馆】您预约的研讨间 2 将于 19:30 到期，如需续用请在小程序内操作。',
        receivedAt: base.subtract(const Duration(days: 1, hours: 3)),
        // 图书馆的到期提醒里没有「要做的事」，规则提取不出结果 —— 识别失败。
        status: MessageStatus.failed,
      ),
      InboxMessage(
        id: 'msg-005',
        origin: const MessageOrigin(
          app: MessageSource.manual,
          type: MessageSourceType.other,
        ),
        summary: '记一笔：买电路实验用的面包板',
        detail: '手动录入：下周二之前买一块面包板和若干杜邦线。',
        receivedAt: base.subtract(const Duration(days: 2)),
        status: MessageStatus.archived,
      ),
      InboxMessage(
        id: 'msg-006',
        // 私聊：没有群名，对方直接就是发送人。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.direct,
          sender: '陈浩',
        ),
        summary: '班长：四级模拟考准考证记得打印',
        detail: '班长：四级模拟考准考证记得打印，考场在教三楼 401。',
        receivedAt: base.subtract(const Duration(days: 3, hours: 4)),
        // 「准考证记得打印」与已有的「英语四级模拟考」高度相似 —— 疑似重复。
        status: MessageStatus.duplicate,
      ),
      InboxMessage(
        id: 'msg-008',
        // 群聊但拿不到发送人（例如群成员设了不显示昵称）。
        // 正文里写着「辅导员：」，**不能**拿它当发送人——那是正文不是字段。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          groupName: '考研数学冲刺群',
        ),
        summary: '辅导员：奖学金材料下周一前交到办公室',
        detail: '辅导员：奖学金材料下周一前交到办公室，成绩单和获奖证明各一份。',
        receivedAt: base.subtract(const Duration(hours: 8)),
        status: MessageStatus.review,
      ),
      InboxMessage(
        id: 'msg-009',
        // 群聊类型但群名没取到（例如群已解散、或通知里不带会话名）。
        origin: const MessageOrigin(
          app: MessageSource.wechat,
          type: MessageSourceType.group,
          sender: '赵敏',
        ),
        summary: '赵敏：帮我在三教门口带一份实验报告',
        detail: '赵敏：帮我在三教门口带一份实验报告，我上午有课走不开。',
        receivedAt: base.subtract(const Duration(minutes: 14)),
        status: MessageStatus.analyzing,
      ),
      InboxMessage(
        id: 'msg-010',
        // 来源完全未知：典型的「转发文本」「历史数据」「通知里没带来源」。
        // 不写 origin 就走 MessageOrigin.unknown，卡片显示「来源未知」。
        summary: '周三前把实验预习报告交到 3 号楼 205',
        // 详情只显示原文。这里以前夹了一句「（原文只有这句话，没有携带任何
        // 来源信息）」——那是给开发者看的注解，放在原文位置会被用户当成
        // 消息正文的一部分。V2.5 起清理掉，原文就是原文。
        detail: '周三前把实验预习报告交到 3 号楼 205。',
        receivedAt: base.subtract(const Duration(days: 1, hours: 9)),
        status: MessageStatus.review,
      ),
    ];
  }
}
