/// Explainable policy for the text actually supplied by a system notification.
library;

enum NotificationDisposition { visible, review, filtered }

class NotificationDecision {
  const NotificationDecision(this.disposition, this.ruleId, this.reason);
  final NotificationDisposition disposition;
  final String ruleId;
  final String reason;
  static const int version = 6;
}

class NotificationContentPolicy {
  static final RegExp _exam = RegExp(
    r'考试|测验|小测|期中|期末|补考|机考|笔试|考场|准考证|监考|考试安排|考试日程',
  );
  static final RegExp _task = RegExp(
    r'作业|实验|报告|论文|课程设计|练习|习题|预习|复习|任务|打卡|签到|课程调查|材料|项目',
  );
  static final RegExp _action = RegExp(
    r'提交|上交|交(?:给|到|作业|报告|材料|一下|至)|交(?=实验|课程|论文|练习|作业|报告|材料|任务)|(?:作业|报告|材料|论文|练习|习题|任务).{0,8}交(?:了|上|到|给|前|$)|完成|上传|补交|修改|填写|填报|参加|报名|打印|准备|查(?:看|阅)|确认|领取|截止|缴费',
  );
  static final RegExp _time = RegExp(
    r'截止|\d{1,2}\s*[月/\-]\s*\d{1,2}|\d{1,2}[:：]\d{2}|今天|明天|后天|本周|下周|周[一二三四五六日天]|星期[一二三四五六日天]',
  );
  static final RegExp _schedule = RegExp(r'安排|时间|地点|考场|座位|场次|调整|取消|延期|发布');
  // Reminder intent is a strong keep signal. It must be evaluated before
  // generic chat/noise rules: “记得明天带电脑” is actionable even though it
  // has no course or assignment keyword.
  static final RegExp _reminder = RegExp(
    r'记得|别忘(?:了|啦)?|不要忘|请注意|提醒(?:一下)?|务必|需要(?:在|于)?|请在|请于',
  );
  static final RegExp _academic = RegExp(r'课程|上课|下课|调课|停课|补课|开课|课堂|讲座|教室|教学');
  static final RegExp _academicContext = RegExp(
    r'通知|安排|时间|地点|调整|取消|延期|发布|明天|今天|下周|周[一二三四五六日天]|星期[一二三四五六日天]',
  );
  static final RegExp _uncertain = RegExp(
    r'可能|也许|或许|不确定|(?:有没有|是否|是不是|会不会|吗[？?]?)',
  );
  static final RegExp _noAction = RegExp(
    r'(?:不用|无需|不需要|不要|禁止|暂停)(?:再)?(?:交|提交|上传|参加|完成|报名)|考试辛苦|考试加油|考完了|考试(?:已经|已)?结束|(?:作业|报告|任务)(?:已经|已)(?:提交|完成|交了)|已(?:经)?(?:提交|完成|交了)',
  );
  static final RegExp _noise = RegExp(
    r'聚餐|约饭|拼车|闲聊|欢迎加入|加入了群聊|退出了群聊|修改群名|红包|点赞|广告|促销|优惠券|支付成功|收款成功|转账成功',
  );
  static final RegExp _greeting = RegExp(
    r'^(?:早上好|晚上好|中午好|早安|晚安|你好|大家好|在吗|在干嘛|吃了吗|吃饭了吗|哈哈+)[！!。.,，？?\s]*$',
  );
  static final RegExp _simple = RegExp(
    r'^(?:好的|收到|谢谢|辛苦了|嗯+|哦+|哈哈+|早上好|晚上好|晚安|你好|再见|\[动画表情\]|\[表情\])[！!。.,，\s]*$',
  );

  // Supplemental vocabulary. Original rules above remain in place; these
  // terms require context rather than matching a single broad word.
  static final RegExp _extraEvent = RegExp(
    r'生活会|长跑|集体活动|校园活动|班级活动|社团活动|主题活动|实践活动|志愿活动|活动|联欢晚会|文艺晚会|联欢会|晚会|演出|汇演|音乐会|演唱会|讲座|报告会|分享会|交流会|研讨会|沙龙|宣讲会|会议|开会|班会|例会|年会|座谈会|动员会|见面会|比赛|竞赛|赛事|竞标赛|选拔赛|决赛|运动会|展览|展会|展演|开放日|体验活动|参观|聚会活动|聚会|聚餐|约饭|联谊|团建|迎新|欢送会|志愿服务|社会实践|约会|面试|体检|看病|复诊|预约|旅行|出行',
  );
  static final RegExp _extraEducation = RegExp(
    r'课程安排|课程通知|课程表|课表|课程|上课|授课|课堂|课时|教学|有课|的课|这门课|那门课|必修课|选修课|专业课|公共课|通识课|实验课|实践课|实训课|体育课|理论课|线上课|线下课|(?:早|晚)课|课(?=调|改|换|停|取消|在|表|程)|调课|改课|换课|挪课|课时调整|停课|补课|加课|开课|结课|换教室|调教室|更换教室|自习|晚自习|早自习|晨读|自主学习|集中学习|学习讨论|点名|查到|考勤|签到|签退|打卡|查寝|查人数|记录出勤|补签',
  );
  static final RegExp _extraTask = RegExp(
    r'家庭作业|课后作业|课堂作业|课程作业|实验作业|实践作业|作业|习题|练习|实验报告|读书报告|课程设计|报告|论文|任务|待办|事项|工作|计划|安排|事情|申请表|报名表|证明|表格|文件|文档|材料|资料|问卷|名单|报名费|费用|项目',
  );
  static final RegExp _extraExam = RegExp(
    r'考试|测试|测验|小测|考核|统考|期中|期末|补考|缓考|重修考试|笔试|机考|上机考试|口试|面试|实操考试|线上考试|答辩|考场|座位号|准考证|成绩发布|成绩查询|考试结果|成绩复核',
  );
  static final RegExp _extraTime = RegExp(
    r'元旦|春节|清明|五一|端午|中秋|国庆|下了晚自习|晚自习结束后|下课后|会议结束后|今天|明天|后天|明晚|今晚|本周|下周|这周末|下周末|周[一二三四五六日天]|星期[一二三四五六日天]|\d{1,2}\s*[月/\-]\s*\d{1,2}|\d{1,2}[:：]\d{2}|(?:早上|上午|中午|下午|晚上|凌晨)?\s*[0-9一二三四五六七八九十两]{1,3}\s*[点时](?:半|[0-9一二三四五六七八九十]{1,2}分?)?|截止|截至|之前|以前|前完成|最晚|不晚于',
  );
  static final RegExp _extraAction = RegExp(
    r'布置|发布|提交|上交|递交|上传|报送|补交|交付|填写|填报|填表|登记|录入|补充|完善|完成|做完|办完|处理|办理|解决|落实|准备|携带|带上|备好|打印|复印|领取|取件|参加|出席|参与|报名|签到|签退|打卡|查看|查阅|核对|确认|检查|回复|反馈|缴费|交费|付款|缴纳|申请|预约|重做|订正|批改',
  );
  static final RegExp _extraEventAction = RegExp(
    r'开展|组织|举办|举行|召开|安排|参加|参与|出席|集合|报名|开始|开幕|演出',
  );
  static final RegExp _extraChange = RegExp(
    r'调课|改课|换课|挪课|停课|补课|加课|课时调整|取消上课|暂停授课|恢复上课|正常上课|提前下课|延迟下课|换教室|调教室|更换教室|地点变更|改在线上|改为线下|腾讯会议上课|延期|改期|取消|暂停|恢复|调整|改到|调到|推迟|提前|延后|顺延|不用提交了|无需提交|重新提交',
  );
  static final RegExp _extraRequired = RegExp(
    r'请及时|请注意|注意|务必|必须|需要|应当|抓紧|必须到场|按时到场|准时到达|全员参加|不得迟到|请假|缺勤|补签',
  );
  static final RegExp _extraUncertain = RegExp(
    r'可能|也许|或许|暂定|待定|不确定|是否|有没有|是不是|会不会|吗[？?]?|[？?]',
  );
  static final RegExp _extraPast = RegExp(
    r'昨天|前天|上周|上个月|去年|已经结束|已结束|已经完成|已完成|已经提交|已提交|考完了|昨天参加了',
  );
  static final RegExp _extraPlace = RegExp(r'教室|实验室|教学楼|线上会议室|礼堂|校门口|地点|考场|食堂');
  static final RegExp _extraGroupOnly = RegExp(r'(?:交流|通知|讨论|聊天)?群(?:聊)?$');

  static final RegExp _priorityIntake = RegExp(r'晚自习|早自习|点名|停课|调课|补课|调到');
  static final RegExp _invitation = RegExp(
    r'请(?:大家|同学们|各位|全体|同学)?(?:积极|踊跃|准时)?(?:参与|参加|报名|出席)|欢迎(?:大家)?(?:参与|参加|报名|出席)|积极参与|踊跃参与|积极报名',
  );
  static final RegExp _uncertainWords = RegExp(r'可能|也许|或许|暂定|待定|不确定');
  static final RegExp _question = RegExp(r'[？?]|是否|是不是|会不会|有没有|吗(?:[。！!\s]|$)');
  static final RegExp _concreteEvent = RegExp(
    r'长跑|晚会|联欢会|演出|汇演|音乐会|讲座|报告会|分享会|交流会|研讨会|宣讲会|生活会|班会|座谈会|动员会|比赛|竞赛|赛事|运动会|志愿服务|社会实践|聚餐|团建|体检|面试',
  );
  static final RegExp _stayRequest = RegExp(
    r'不要走|别走|不要离开|别离开|先留下|请留下|大家留下|同学们留下|留在(?:教室|原地|现场)|原地等候',
  );
  static final RegExp _locationNotice = RegExp(
    r'(?:更改|改到|换到|变更|调整|改为|更换|地点|在).{0,12}(?:[A-Za-z]{1,5}\s*\d{2,5}|[一二三四五六七八九十\d]+(?:教|号楼|楼|教室)|礼堂|报告厅|图书馆|实验室|校门口)',
  );

  static final RegExp _englishExam = RegExp(
    r'四六级|英语四级|英语六级|四级考试|六级考试|(?<![A-Za-z])CET[ -]?[46](?![A-Za-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _examAudioNotice = RegExp(r'试音|试听|调频|调试耳机|听力测试|听力设备');

  static bool _additionalIntake(String text) {
    if (_priorityIntake.hasMatch(text)) return true;
    for (final match in RegExp(r'[^\n。；;！？!?]+[？?]?').allMatches(text)) {
      final sentence = match.group(0)!;
      if (_question.hasMatch(sentence) || _extraPast.hasMatch(sentence))
        continue;
      if (_englishExam.hasMatch(sentence) &&
          _examAudioNotice.hasMatch(sentence))
        return true;
      if (_stayRequest.hasMatch(sentence)) return true;
      if (_locationNotice.hasMatch(sentence)) return true;
      if (RegExp(r'改到|调整为|调整到|改为|推迟到|提前到').hasMatch(sentence) &&
          _extraTime.hasMatch(sentence))
        return true;
      if (_extraEvent.hasMatch(sentence) && _invitation.hasMatch(sentence))
        return true;
      if (_concreteEvent.hasMatch(sentence) &&
          _uncertainWords.hasMatch(sentence))
        return true;
    }
    return false;
  }

  static bool _supplementalStrong(String clause) {
    if (clause.trim().isEmpty ||
        _extraUncertain.hasMatch(clause) ||
        _extraPast.hasMatch(clause) ||
        _extraGroupOnly.hasMatch(clause.trim()))
      return false;
    final event = _extraEvent.hasMatch(clause);
    final education = _extraEducation.hasMatch(clause);
    final task = _extraTask.hasMatch(clause);
    final exam = _extraExam.hasMatch(clause);
    final time = _extraTime.hasMatch(clause);
    final action = _extraAction.hasMatch(clause);
    final change = _extraChange.hasMatch(clause);
    final place = _extraPlace.hasMatch(clause);
    final required = _extraRequired.hasMatch(clause);
    final eventAction = _extraEventAction.hasMatch(clause);
    // A generic action such as “参加” without time/place remains as before;
    // the extra event rule requires either a schedule, or an organized event.
    if (event &&
        (time ||
            change ||
            (eventAction && place) ||
            RegExp(r'开展|组织|举办|举行|召开').hasMatch(clause)))
      return true;
    if (education && (time || change || required || action || place))
      return true;
    if (exam && (time || change || required || action || place)) return true;
    if (task &&
        ((action && (time || required || RegExp(r'布置|发布').hasMatch(clause))) ||
            (change && (time || RegExp(r'取消作业|无需提交|不用提交了').hasMatch(clause)))))
      return true;
    return false;
  }

  static NotificationDecision classify(String text) {
    final String value = text.trim();
    if (value.isEmpty ||
        RegExp(r'^(?:\[图片\]|\[文件\]|\[语音\]|https?://\S+)$').hasMatch(value)) {
      return const NotificationDecision(
        NotificationDisposition.review,
        'incomplete',
        '通知正文不完整',
      );
    }
    // Strong intent signals are checked before generic noise. A reminder with
    // substantive text belongs in the inbox even when it is a personal action.
    if (value.contains('记得')) {
      return const NotificationDecision(
        NotificationDisposition.visible,
        'reminder.jide',
        '包含记得提醒词',
      );
    }
    if (_additionalIntake(value)) {
      return const NotificationDecision(
        NotificationDisposition.visible,
        'notice.additional',
        '包含自习、活动、暂留或变更信息',
      );
    }
    final reminderMatch = _reminder.hasMatch(value);
    final reminderMeaningful =
        reminderMatch &&
        value
                .replaceFirst(_reminder, '')
                .replaceAll(RegExp(r'[：:，,。！？!?\s]'), '')
                .length >=
            2 &&
        !_noAction.hasMatch(value) &&
        !value.contains('？') &&
        !value.contains('?');
    if (reminderMeaningful) {
      return const NotificationDecision(
        NotificationDisposition.visible,
        'reminder.explicit',
        '包含提醒或待办意图',
      );
    }
    final academicMeaningful =
        _academic.hasMatch(value) &&
        (_academicContext.hasMatch(value) || _exam.hasMatch(value)) &&
        !_noAction.hasMatch(value);
    if (academicMeaningful && !value.contains('？') && !value.contains('?')) {
      return const NotificationDecision(
        NotificationDisposition.visible,
        'academic.notice',
        '包含课程、上课或考试通知信息',
      );
    }
    // Evaluate each clause separately: unrelated text cannot veto a real task.
    final clauses = value.split(RegExp(r'[\n。；;！!]+'));
    bool possible = false;
    for (final sentence in clauses) {
      // Preserve whole-sentence context for “考试，周五举行”. When it also
      // contains uncertainty or a negation, inspect comma-separated clauses
      // so an unrelated warning cannot hide a separate definite task.
      final clausesToCheck = <String>[
        sentence,
        if (_uncertain.hasMatch(sentence) ||
            _noAction.hasMatch(sentence) ||
            sentence.contains('？') ||
            sentence.contains('?'))
          ...sentence.split(RegExp(r'[，,]')),
      ];
      for (final clause in clausesToCheck) {
        final exam = _exam.hasMatch(clause);
        final task = _task.hasMatch(clause);
        final action = _action.hasMatch(clause);
        final uncertain =
            _uncertain.hasMatch(clause) ||
            _noAction.hasMatch(clause) ||
            clause.contains('？') ||
            clause.contains('?');
        final strong =
            (task && action) ||
            (exam &&
                (action ||
                    _time.hasMatch(clause) ||
                    _schedule.hasMatch(clause)));
        if (strong && !uncertain) {
          return NotificationDecision(
            NotificationDisposition.visible,
            exam ? 'exam.explicit' : 'task.explicit',
            exam ? '包含考试或考试安排' : '包含任务和动作',
          );
        }
        if (exam || task) possible = true;
      }
    }
    for (final match in RegExp(r'[^\n。；;！!？?]+[？?]?').allMatches(value)) {
      final sentence = match.group(0)!;
      final parts = <String>[sentence];
      if (_extraUncertain.hasMatch(sentence) || _extraPast.hasMatch(sentence)) {
        parts.addAll(sentence.split(RegExp(r'[，,]')));
      }
      for (final part in parts) {
        if (_supplementalStrong(part)) {
          return const NotificationDecision(
            NotificationDisposition.visible,
            'schedule.supplemental',
            '包含课程、活动、考勤或事项安排',
          );
        }
      }
    }
    // Do not let the old noise list hide an uncertain event or appointment.
    if (_extraEvent.hasMatch(value) && _extraUncertain.hasMatch(value)) {
      return const NotificationDecision(
        NotificationDisposition.review,
        'schedule.uncertain',
        '活动或安排信息不确定',
      );
    }
    if (_simple.hasMatch(value) ||
        _greeting.hasMatch(value) ||
        (_noise.hasMatch(value) && !possible)) {
      return const NotificationDecision(
        NotificationDisposition.filtered,
        'noise.explicit',
        '明确的闲聊或系统提醒',
      );
    }
    return const NotificationDecision(
      NotificationDisposition.review,
      'intent.uncertain',
      '未能可靠判断是否为任务或考试',
    );
  }

  /// Strip display-only notification wrappers; never mutate the stored original.
  static String contentWithoutSource(
    String body, {
    String? groupName,
    String? sender,
    String? notificationTitle,
  }) {
    var value = body.trim();
    final count = RegExp(r'^\s*[\[【（(]\s*\d+\s*条(?:消息)?\s*[\]】）)]\s*');
    final match = count.firstMatch(value);
    final hasCount = match != null;
    if (match != null) value = value.substring(match.end).trimLeft();
    final labels = <String?>[sender, groupName, notificationTitle];
    for (var i = 0; i < 2; i++) {
      var removed = false;
      for (final label in labels) {
        final name = label?.trim() ?? '';
        if (name.isEmpty) continue;
        for (final separator in const ['：', ':']) {
          final prefix = '$name$separator';
          if (value.startsWith(prefix) &&
              value.substring(prefix.length).trim().isNotEmpty) {
            value = value.substring(prefix.length).trimLeft();
            removed = true;
            break;
          }
        }
        if (removed) break;
      }
      if (!removed) break;
    }
    // The count wrapper is evidence this is a merged notification line. Only
    // then accept an otherwise unknown, short sender label before the colon.
    if (hasCount && value == body.trim().substring(match.end).trimLeft()) {
      final prefix = RegExp(r'^([^：:,，。！？!?\n]{1,20})[：:]\s*(.+)$')
          .firstMatch(value);
      if (prefix != null &&
          !RegExp(r'^(?:通知|提醒|时间|地点|事项|任务|考试安排|课程安排)$')
              .hasMatch(prefix.group(1)!.trim())) {
        value = prefix.group(2)!.trimLeft();
      }
    }
    return value;
  }

  /// Extract only text present in the notification; prefer clauses with both
  /// an object and an action, followed by exam scheduling information.
  static String summary(
    String body, {
    String? groupName,
    String? sender,
    String? notificationTitle,
  }) {
    final value = contentWithoutSource(
      body,
      groupName: groupName,
      sender: sender,
      notificationTitle: notificationTitle,
    );
    if (_uncertainWords.hasMatch(value) &&
        _extraEvent.hasMatch(value) &&
        !value.contains('\n') &&
        value.length <= 60)
      return value;
    if (value != body.trim() && !value.contains('\n') && value.length <= 60) {
      return value;
    }
    final lines = value
        .split(RegExp(r'[\n。；;！？!?]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    String? best;
    int score = -1;
    for (final line in lines) {
      final parts = line.split(RegExp(r'[，,]'));
      for (var i = 0; i < parts.length; i++) {
        final part = parts[i].trim().replaceFirst(
          RegExp(r'^(?:大家(?:好|晚上好)?|老师提醒(?:一下)?|提醒(?:一下)?|通知)\s*[：:]?\s*'),
          '',
        );
        if (part.isEmpty ||
            part == groupName ||
            part == sender ||
            part == notificationTitle)
          continue;
        final object =
            _task.hasMatch(part) ||
            _exam.hasMatch(part) ||
            _extraEvent.hasMatch(part) ||
            _extraEducation.hasMatch(part) ||
            _extraExam.hasMatch(part) ||
            _extraTask.hasMatch(part);
        final action = _action.hasMatch(part);
        final s =
            (object ? 4 : 0) +
            (action ? 3 : 0) +
            ((_time.hasMatch(part) || _extraTime.hasMatch(part)) ? 2 : 0) +
            (_schedule.hasMatch(part) ? 1 : 0);
        if (s > score) {
          score = s;
          best = part;
          if (object &&
              i + 1 < parts.length &&
              (_time.hasMatch(parts[i + 1]) ||
                  _extraTime.hasMatch(parts[i + 1]) ||
                  RegExp(r'地点|考场|教室').hasMatch(parts[i + 1]))) {
            best = '$part，${parts[i + 1].trim()}';
          }
        }
      }
    }
    final result = best ?? '';
    if (result.isEmpty) return '有一项待处理事项，请查看详情';
    return result.length > 60 ? '${result.substring(0, 60)}…' : result;
  }
}
