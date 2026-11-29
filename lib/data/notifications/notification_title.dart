/// 列表标题的生成规则（2026-11-29 长正文与标题专项）。
///
/// ## 要解决的两件事
///
/// 1. **通知标题常常不是「消息标题」**。微信私聊的标题是联系人名，群聊的标题
///    是群名，飞书 / 钉钉的标题是「群名: 发送人」——把它们当摘要，卡片上就会
///    出现一条「小明」，用户点进去才发现正文是「明天交作业」。
/// 2. **标题必须能由正文兜底**。系统没给标题、或标题只是会话名时，用本地规则
///    从正文里提一个短标题；提不出可靠主题就用正文开头。
///
/// ## 三条不许越界
///
/// - **不猜来源**：这里只判断「标题能不能当摘要」，绝不因为标题长得像人名就
///   把它写进 `sender`。发送人 / 群名只认 `MessagingStyle` 的结构字段。
/// - **不改原文**：生成标题只读正文，[CapturedNotification] 与最终入库的
///   `originalText` 一个字符都不动。
/// - **不编内容**：正文里没有的东西不会出现在标题里；提不出主题就老实退回
///   正文开头，正文为空就返回空标题，由界面给占位。
///
/// ## 与分类器的关系
///
/// 前缀剥离（`【教务通知】`、`学习委员：`）与主题词表和
/// `ArrangementClassifier` 同一套口径，但**没有直接 import**：那是
/// `features/` 里的分类逻辑，`data/` 反过来依赖它会把职责搅在一起。
/// 这里只保留标题需要的部分，并由 `notification_title_test.dart` 逐条钉住行为。
library;

import '../../shared/models/message_origin.dart';
import 'captured_notification.dart';
import 'notification_source_catalog.dart';

/// 系统标题在这条通知里扮演什么角色。
///
/// [subject] 之外的每一种都意味着「这个标题不能当消息摘要」。
enum NotificationTitleRole {
  /// 没有标题。
  absent,

  /// 标题就是发送人（`MessagingStyle` 的发送人与标题逐字相同）。
  sender,

  /// 标题就是会话名 / 群名（与 `conversationTitle` 逐字相同）。
  conversation,

  /// 标题是「群名: 发送人」这类拼接——结构字段能把它拆开，能证明它不是主题。
  senderInGroup,

  /// 标题是应用名（很多机型折叠通知写「微信」）。
  appLabel,

  /// 短标签：**撑不住一句主题**，本机也没有依据判断它到底是人名、群名
  /// 还是应用自拟的路标。
  ///
  /// 两种来源会落到这里：
  /// 1. 聊天类应用（或 `category=msg`）里那个短、无句读、无主题词的标题——
  ///    微信私聊的「小明」、群聊的「高数A班交流群」都是它；
  /// 2. **任何**应用给的、只有几个字又没有任何主题词的标题——它同样不足以
  ///    说明这条通知在讲什么（模拟器上用 `cmd notification post` 复现过：
  ///    应用名是 Shell，标题「小明」、正文却是「明天考试注意事项」）。
  ///
  /// 命中后只做一件事：**不拿它当消息摘要**，改从正文生成。
  /// 绝不把它写进 `sender` / `groupName`——「长得像人名」不是证据。
  shortLabel,

  /// 应用自己给的标题，可以当摘要。
  subject,
}

/// 标题是怎么来的 —— 详情页据此如实说明「这行字不是原文」。
enum BrowsingTitleSource {
  /// 用系统标题（它本身就是主题）。
  systemTitle,

  /// 从正文里提取到的主题短句。
  bodyTopic,

  /// 正文开头（提不出主题时的兜底）。
  bodyOpening,

  /// 没有任何可用文本。
  none,
}

/// 一个「只用于列表浏览」的标题。
class BrowsingTitle {
  const BrowsingTitle(this.text, this.source);

  const BrowsingTitle.none() : text = '', source = BrowsingTitleSource.none;

  final String text;
  final BrowsingTitleSource source;

  bool get isEmpty => text.trim().isEmpty;

  /// 给用户看的一句话，说明这行标题是哪来的。
  String get sourceLabel {
    switch (source) {
      case BrowsingTitleSource.systemTitle:
        return '取自系统通知标题';
      case BrowsingTitleSource.bodyTopic:
        return '从正文里提取的主题';
      case BrowsingTitleSource.bodyOpening:
        return '正文开头（没提到明确主题）';
      case BrowsingTitleSource.none:
        return '没有可用文本';
    }
  }

  @override
  String toString() => 'BrowsingTitle($text, ${source.name})';
}

/// 标题最多这么长（字符）。超了按字符截断并补省略号。
///
/// 30：卡片最多两行，中文两行大约就是这个量级；再长就只是把正文搬到卡片上。
const int kBrowsingTitleMaxChars = 30;

/// 主题词：出现这些说法的短句可以当标题。
///
/// 刻意**不含**单字「交」——它会把「学习交流群」这种群名当成主题。
/// 「提交 / 上交 / 交作业」这些带宾语的写法保留下来，指向性明确得多。
const List<String> kTopicKeywords = <String>[
  // 考试与学业
  '考试', '测验', '小测', '期中', '期末', '补考', '体测', '答辩', '考核',
  '作业', '实验', '报告', '论文', '选课', '成绩', '复习', '上课', '停课',
  '调课', '补课', '讲座', '班会', '签到',
  // 事务与通知
  '会议', '开会', '通知', '报名', '截止', '提交', '上交', '交作业', '补交',
  '缴费', '领取', '集合', '汇报', '面试', '值班', '检查', '安排', '提醒',
  // 活动
  '活动', '比赛', '竞赛', '演出', '展览',
];

/// 聊天类应用：这些应用的标题几乎总是联系人 / 群名，而不是消息主题。
///
/// 短信也算：系统短信的标题是联系人或号码。
const Set<MessageSource> _chatSources = <MessageSource>{
  MessageSource.wechat,
  MessageSource.qq,
  MessageSource.wecom,
  MessageSource.dingtalk,
  MessageSource.feishu,
  MessageSource.sms,
};

/// 判定标题角色。
///
/// [sender] / [groupName] 必须是 `MessagingStyle` 给出的结构字段；
/// [appLabel] 是映射出的应用显示名。三者都没有时才可能落到
/// [NotificationTitleRole.chatLabel] 或 [NotificationTitleRole.subject]。
NotificationTitleRole titleRoleOf(
  CapturedNotification captured, {
  String? sender,
  String? groupName,
  String? appLabel,
}) {
  final String title = (captured.title ?? '').trim();
  if (title.isEmpty) {
    return NotificationTitleRole.absent;
  }

  final String normalized = _normalize(title);
  final String? senderKey = _normalizeOrNull(sender);
  final String? groupKey = _normalizeOrNull(groupName);

  // ① 结构字段能逐字对上：这就不再是「主题」，而是来源信息。
  if (senderKey != null && normalized == senderKey) {
    return NotificationTitleRole.sender;
  }
  if (groupKey != null && normalized == groupKey) {
    return NotificationTitleRole.conversation;
  }
  if (groupKey != null &&
      senderKey != null &&
      _isGroupSenderLabel(normalized, groupKey, senderKey)) {
    return NotificationTitleRole.senderInGroup;
  }
  // 多位发送人时拿不到「唯一发送人」，但标题以**群名 + 分隔符**开头、
  // 后面只剩一个短标签（无句读、无主题词），结构上仍然是「群名: 谁」。
  // 这里只认逐字的群名前缀，不认「长得像人名」的尾巴。
  if (groupKey != null) {
    final String? tail = _tailAfterGroup(normalized, groupKey);
    if (tail != null &&
        tail.isNotEmpty &&
        tail.length <= 20 &&
        !RegExp(r'[，。！？；、,.!?;:]').hasMatch(tail) &&
        !_hasTopicKeyword(tail)) {
      return NotificationTitleRole.senderInGroup;
    }
  }

  // ② 标题是应用名（「微信」这两个字不是消息内容）。
  final String? appKey = _normalizeOrNull(appLabel);
  if (appKey != null && normalized == appKey) {
    return NotificationTitleRole.appLabel;
  }

  // ③ 撑不住一句主题的短标签。这只是「不敢拿来当摘要」，不会被写成
  //    发送人或群名。
  if (_looksLikeShortLabel(captured, title)) {
    return NotificationTitleRole.shortLabel;
  }

  return NotificationTitleRole.subject;
}

/// 生成列表标题。
///
/// [body] 是已经选好的正文（[bodyOf] 的产物），与入库的原文是同一份。
BrowsingTitle browsingTitleOf(
  CapturedNotification captured, {
  required String body,
  String? sender,
  String? groupName,
  String? appLabel,
}) {
  final NotificationTitleRole role = titleRoleOf(
    captured,
    sender: sender,
    groupName: groupName,
    appLabel: appLabel,
  );

  if (role == NotificationTitleRole.subject) {
    final String title = (captured.title ?? '').trim();
    if (title.isNotEmpty) {
      return BrowsingTitle(_cap(title), BrowsingTitleSource.systemTitle);
    }
  }

  final String? topic = _topicOfBody(body);
  if (topic != null) {
    return BrowsingTitle(topic, BrowsingTitleSource.bodyTopic);
  }

  final String? opening = _openingOfBody(body);
  if (opening != null) {
    return BrowsingTitle(opening, BrowsingTitleSource.bodyOpening);
  }

  return const BrowsingTitle.none();
}

// ---------------------------------------------------------------------------
// 正文里取标题
// ---------------------------------------------------------------------------

/// 从正文里找一个「像标题」的短句。
///
/// 只扫前面几行：正文可能很长（长通知、多行消息），但标题相关的句子几乎
/// 总在前面；扫全篇会让一条随笔里的某句话莫名变成标题。
String? _topicOfBody(String body) {
  int scanned = 0;
  for (final String rawLine in body.split('\n')) {
    final String line = _collapse(rawLine);
    if (line.isEmpty) {
      continue;
    }
    scanned += 1;
    if (scanned > 6) {
      break;
    }
    final String cleaned = _stripPrefixes(line);
    // 一句话里有多个分句时逐句找：「各位同学请注意，明天考试」的题眼在第二句。
    for (final String clause in _clauses(cleaned)) {
      if (clause.length < 4 || clause.length > kBrowsingTitleMaxChars) {
        continue;
      }
      if (!_hasTopicKeyword(clause)) {
        continue;
      }
      return clause;
    }
  }
  return null;
}

/// 提不出主题时的兜底：正文第一行有内容的文本。
String? _openingOfBody(String body) {
  for (final String rawLine in body.split('\n')) {
    final String line = _collapse(rawLine);
    if (line.isEmpty) {
      continue;
    }
    final String cleaned = _stripPrefixes(line);
    if (cleaned.isEmpty) {
      continue;
    }
    return _cap(cleaned);
  }
  return null;
}

/// 按中英文标点切分句，忽略空句。
///
/// 冒号也算分隔：`明天考试注意事项：带学生证` 的前半句是标题，
/// 后半句是细节，粘在一起会得到一个「标题 + 一长串说明」。
///
/// **但 `8:00` 里的冒号不算**：它夹在两个数字之间，是时间不是分隔符。
/// 上一版把它当分隔，`明天上午 8:00 在 A101 集合` 会被切成
/// `明天上午 8` / `00 在 A101 集合`，后者正好含主题词「集合」，
/// 于是列表标题变成「00 在 A101 集合」（2026-11-29 模拟器实见）。
List<String> _clauses(String text) {
  const String separators = '，。；！？、,.;!?';
  final List<String> out = <String>[];
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < text.length; i++) {
    final String ch = text[i];
    final bool isColon = ch == '：' || ch == ':';
    if (isColon && _isDigitNeighbour(text, i)) {
      // 时间里的冒号：原样留在句子里。
      buffer.write(ch);
      continue;
    }
    if (isColon || separators.contains(ch)) {
      final String clause = buffer.toString().trim();
      if (clause.isNotEmpty) {
        out.add(clause);
      }
      buffer.clear();
    } else {
      buffer.write(ch);
    }
  }
  final String tail = buffer.toString().trim();
  if (tail.isNotEmpty) {
    out.add(tail);
  }
  return out;
}

/// 这个冒号是不是夹在两个数字之间（`8:00`、`19：30`）。
bool _isDigitNeighbour(String text, int index) {
  if (index == 0 || index + 1 >= text.length) {
    return false;
  }
  final String before = text[index - 1];
  final String after = text[index + 1];
  return _isDigit(before) && _isDigit(after);
}

bool _isDigit(String ch) {
  final int? code = int.tryParse(ch);
  return code != null && code >= 0 && code <= 9;
}

/// 去掉「【教务通知】」「学习委员：」这类来源前缀。
///
/// 三条约束：
/// 1. 冒号前**不允许出现数字**：`19:30 开会` 里的 `19` 是时间，不是说话人。
/// 2. 前缀必须**不含主题词**：`明天考试注意事项：带学生证` 的前缀本身就是
///    主题，剥掉它等于把标题扔掉，只剩「带学生证」这种细节。
/// 3. 不超过 8 个字，否则多半是句子而不是标签。
String _stripPrefixes(String text) {
  String value = text.replaceFirst(RegExp(r'^【[^】]{0,12}】\s*'), '');
  final RegExpMatch? colon = RegExp(r'^([^：:\d]{1,8})[：:]\s*').firstMatch(value);
  if (colon != null) {
    final String prefix = colon.group(1) ?? '';
    if (!_hasTopicKeyword(prefix)) {
      value = value.substring(colon.end);
    }
  }
  return value.trim();
}

bool _hasTopicKeyword(String text) {
  for (final String keyword in kTopicKeywords) {
    if (text.contains(keyword)) {
      return true;
    }
  }
  return false;
}

String _cap(String value) {
  final String text = value.trim();
  if (text.length <= kBrowsingTitleMaxChars) {
    return text;
  }
  return '${text.substring(0, kBrowsingTitleMaxChars)}…';
}

/// 把连续空白（含制表、全角空格）压成一个半角空格，去掉首尾空白。
///
/// 只用于**标题**：正文一个字都不动。
String _collapse(String value) =>
    value.replaceAll(RegExp(r'[\s\u3000]+'), ' ').trim();

// ---------------------------------------------------------------------------
// 标题角色判定的小工具
// ---------------------------------------------------------------------------

/// 归一化：去掉所有空白、全角冒号转半角。
///
/// 系统给「测试群A: 成员乙」时，标题里可能有空格也可能没有；比较时不关心。
String _normalize(String value) => value
    .replaceAll(RegExp(r'[\s\u3000]+'), '')
    .replaceAll('：', ':')
    .trim();

String? _normalizeOrNull(String? value) {
  if (value == null) {
    return null;
  }
  final String normalized = _normalize(value);
  return normalized.isEmpty ? null : normalized;
}

/// 标题去掉逐字的群名前缀后剩下什么（不是这个群名开头就返回 null）。
String? _tailAfterGroup(String normalizedTitle, String group) {
  for (final String sep in const <String>[':', '·', '-', '|', '/']) {
    final String prefix = '$group$sep';
    if (normalizedTitle.startsWith(prefix)) {
      return normalizedTitle.substring(prefix.length);
    }
  }
  for (final List<String> pair in const <List<String>>[
    <String>['(', ')'],
    <String>['（', '）'],
  ]) {
    final String prefix = '$group${pair[0]}';
    if (normalizedTitle.startsWith(prefix) && normalizedTitle.endsWith(pair[1])) {
      return normalizedTitle.substring(
        prefix.length,
        normalizedTitle.length - pair[1].length,
      );
    }
  }
  return null;
}

/// 「群名 + 分隔符 + 发送人」（或反过来）这种拼接标题。
///
/// 只认明确的分隔符：冒号、间隔号、竖线、括号。不认空格——
/// 「高数 群」和「高数群」在中文里没法可靠区分。
bool _isGroupSenderLabel(String normalizedTitle, String group, String sender) {
  const List<String> separators = <String>[':', '·', '-', '|', '/'];
  for (final String sep in separators) {
    if (normalizedTitle == '$group$sep$sender' ||
        normalizedTitle == '$sender$sep$group') {
      return true;
    }
  }
  return normalizedTitle == '$group($sender)' ||
      normalizedTitle == '$group（$sender）';
}

/// 非聊天类应用里，「短到不足以说明主题」的标题上限（字符）。
///
/// 4：中文四个字大约还能放下一个动宾短语（「开工会议」），再短就只剩名字或
/// 路标了（「小明」「教务处」「提醒」）。这一条只决定「敢不敢拿它当摘要」，
/// 宁可多退回正文一次，也不把一个人名印在卡片标题上。
const int kShortLabelMaxChars = 4;

/// 这个标题是不是「短标签」（不能当消息摘要）。
///
/// 判据：
/// 1. 含主题词的一律不算短标签——「开会通知」「期中考试」这种明显是主题；
/// 2. 含句读的一律不算——有句读说明它是一句话，不是名字；
/// 3. 聊天类应用（或 `category=msg`）里放宽到 20 字：那里的标题几乎总是
///    联系人或群名，长一点也还是会话名；
/// 4. 其他应用只对 [kShortLabelMaxChars] 以内的标题谨慎处理。
bool _looksLikeShortLabel(CapturedNotification captured, String title) {
  if (_hasTopicKeyword(title)) {
    return false;
  }
  if (RegExp(r'[，。！？；、,.!?;]').hasMatch(title)) {
    return false;
  }
  final bool chatApp =
      _chatSources.contains(messageSourceOf(captured.packageName)) ||
          (captured.category ?? '').toLowerCase() == 'msg';
  if (chatApp) {
    return title.length <= 20;
  }
  return title.length <= kShortLabelMaxChars;
}
