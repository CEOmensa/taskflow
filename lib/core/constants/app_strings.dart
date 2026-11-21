/// 全局文案常量：避免同一句中文在多个页面里重复硬编码。
class AppStrings {
  const AppStrings._();

  static const String workbench = '工作台';
  static const String calendar = '日历';
  static const String aiAssistant = 'AI 助手';
  static const String inbox = '消息';

  /// 清单页的名字（V2.7 B9 起）。
  ///
  /// 原来这里叫 `tasks`、值是「任务」——那是 V2.6 及以前「清单 = 任务列表」
  /// 的遗留。B4 起清单里三类平权，页面再叫「任务」就等于把考试与个人安排
  /// 藏起来了。类型名「任务」仍由 ArrangementType.task 提供，两件事分开。
  static const String checklist = '清单';
  static const String profile = '我的';

  static const String search = '搜索';
  static const String cancel = '取消';
  static const String confirm = '确定';
  static const String close = '关闭';
  static const String save = '保存';
  static const String all = '全部';
  static const String today = '今天';
  static const String empty = '暂无内容';
  static const String retry = '重试';

  static const String demoBadge = '演示数据';
  static const String comingSoon = '该功能将在后续版本开放';
  static const String demoOnly =
      '当前为界面演示，尚未接入本地数据库，内容不会保存';
  static const String formRequired = '请先填写必填内容';
}
