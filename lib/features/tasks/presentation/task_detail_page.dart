import 'package:flutter/material.dart';

import '../../../navigation/navigation_config.dart';
import 'arrangement_detail_page.dart';

/// 旧「任务详情」入口的**兼容壳**（项目二收口 V2.9.7）。
///
/// ## 为什么整页换成一层转发
///
/// 旧实现只吃 `TaskItem` 快照：没有安排类型维度，也没有「图片附件」区。
/// 从 AI 助手的任务查询卡点进同一条安排时，看到的是另一套详情、看不到附件，
/// 和清单 / 概览 / 日历 / 消息四个入口对不上。
///
/// 现在所有入口统一落到 [ArrangementDetailPage]：它只按稳定 ID 回中央
/// [ArrangementStore] 取最新值，三类安排（考试 / 任务 / 个人安排）都能显示
/// 正确的类型、时间、来源与图片附件，被删掉的记录显示「已被删除」状态页。
///
/// 保留这个类而不是直接删文件，是因为历史代码 / 测试可能仍会直接构造它；
/// 只要构造它，就照样进同一个详情页，不会再出现第二套详情 UI。
/// 新代码请直接用 `AppRoutes.arrangementDetail` + [ArrangementDetailArgs]。
class TaskDetailPage extends StatelessWidget {
  const TaskDetailPage({super.key, required this.args});

  final TaskDetailArgs? args;

  @override
  Widget build(BuildContext context) {
    final String? id = args?.task.id;
    return ArrangementDetailPage(
      args: id == null ? null : ArrangementDetailArgs(id: id),
    );
  }
}
