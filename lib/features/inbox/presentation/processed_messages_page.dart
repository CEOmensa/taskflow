import 'package:flutter/material.dart';

import '../../../core/utils/app_clock.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/data/arrangement_store.dart';
import '../../../shared/models/arrangement.dart';
import 'inbox_message_actions.dart';
import 'widgets/processed_message_card.dart';

/// 已处理消息的二级页（B3）。
///
/// 为什么单独一页而不是在一级页展开：一级页只有「待处理 + 已处理汇总卡」，
/// 已处理往往越积越多，直接铺开会把真正要处理的挤到屏幕外。
///
/// 这一页**不显示旧状态标签**（已生成任务 / 已归档 / 疑似重复…），
/// 只回答三件事：是什么消息、什么时候收到的、跟安排现在什么关系。
/// 三条形态（有关联安排 / 未生成安排 / 安排已删除）在这里必须分得清。
class ProcessedMessagesPage extends StatefulWidget {
  const ProcessedMessagesPage({super.key});

  @override
  State<ProcessedMessagesPage> createState() => _ProcessedMessagesPageState();
}

class _ProcessedMessagesPageState extends State<ProcessedMessagesPage> {
  final ArrangementStore _store = ArrangementStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final DateTime now = AppClock.now();
    final List<Arrangement> items = _store.processedMessages;

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: IconThemeData(color: palette.textPrimary),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('已处理', style: AppTypography.cardTitle(context)),
            const SizedBox(height: 2),
            Text(
              items.isEmpty ? '还没有已处理的消息' : '共 ${items.length} 条',
              style: AppTypography.caption(context)
                  .copyWith(fontSize: 11, color: palette.textHint),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
          child: items.isEmpty ? _empty(context) : _list(context, items, now),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, List<Arrangement> items, DateTime now) {
    final AppPalette palette = context.palette;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
      itemCount: items.length + 1,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: AppSpacing.s),
      itemBuilder: (BuildContext context, int index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Text(
              '已处理的消息不会被删除，原文与来源都能回看；'
              '需要重新建一条安排时，先删除再进回收站选择「恢复到清单」。',
              style: AppTypography.caption(context)
                  .copyWith(color: palette.textHint),
            ),
          );
        }
        final Arrangement item = items[index - 1];
        return ProcessedMessageCard(
          key: ValueKey<String>(item.id),
          message: item,
          now: now,
          onTap: () => InboxMessageActions.openDetail(context, item),
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    final AppPalette palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.inbox_outlined,
              size: 44,
              color: palette.textHint,
            ),
            const SizedBox(height: AppSpacing.m),
            Text('还没有已处理的消息', style: AppTypography.bodyStrong(context)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '在消息页把待处理消息「转为清单」或「转化为已处理」之后，'
              '它会出现在这里。',
              textAlign: TextAlign.center,
              style: AppTypography.caption(context),
            ),
            const SizedBox(height: AppSpacing.m),
            TextButton(
              onPressed: () {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                } else {
                  // 理论上进不来（这一页只从消息页 push），兜底给一句提示，
                  // 不放一个点了没反应的按钮。
                  AppFeedback.message(context, '返回消息页处理待处理消息');
                }
              },
              child: const Text('返回消息页'),
            ),
          ],
        ),
      ),
    );
  }
}
