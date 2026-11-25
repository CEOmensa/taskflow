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

  /// 「当前这批内容是演示种子」的说明。
  ///
  /// V2.8 之前这里写的是「尚未接入本地数据库，内容不会保存」——**那句话
  /// 已经不成立**：项目二把数据落进了 SQLCipher 加密库，退出应用后还在。
  /// 继续沿用旧文案就是在骗用户，所以连同页面里的「退出后不保存」一起改掉。
  static const String demoOnly = '演示数据：保存在本机加密数据库里，退出应用后仍然保留';

  /// 本地写入失败的统一提示。
  ///
  /// 措辞必须包含「没有生效」：用户看到「保存失败」时最想知道的是
  /// 「那我刚才改的东西还在不在」。
  static const String writeFailed =
      '本地保存失败，这次改动没有生效。请重试；若反复失败，请到「我的 → 数据管理」检查数据库状态';

  static const String formRequired = '请先填写必填内容';

  /// 编辑面板打开期间，记录被别的入口改过（V2.9.9）。
  ///
  /// 必须说清两件事：**保存没生效**、**现有内容是最新的**。
  /// 这样用户不会以为自己刚才输入的标题丢了，也不会再点一次撤销去碰它。
  static const String editDuringConflict =
      '这条安排在编辑期间已被其他入口修改，本次保存没有生效，内容保持最新';

  static const String arrangementGone = '这条安排已经不在清单里了，改动没有保存';
}
