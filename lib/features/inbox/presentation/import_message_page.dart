import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../shared/data/write_failure.dart';
import '../../../core/utils/app_clock.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/inbox_message.dart';
import '../../ai_takeover/data/ai_takeover_store.dart';
import '../data/demo_inbox_store.dart';

/// 手动导入消息（V2.7 B7 起**真的会写入**）。
///
/// ## 为什么改了
///
/// B7 之前这里只给一句「演示模式：消息未保存」——因为那时消息域没有
/// 「新消息」的来源。AI 接管上线后必须有个地方能产生新消息，否则
/// 「AI 处理新消息」这条流程在真机上根本没法走。
///
/// 现在它做三件事，全部是真的：
/// 1. 把内容存成一条 `pending` 消息（带来源四件套与接收时间）；
/// 2. 插到待处理列表最前面；
/// 3. 如果 AI 接管开着，立刻跑一遍识别（全自动模式可能当场变成安排）。
///
/// 仍然不做的：不监听通知、不读其他应用、不联网。所以标题里的「手动」
/// 两个字要保留——这是用户自己贴进来的文本，不是抓来的。
class ImportMessagePage extends StatefulWidget {
  const ImportMessagePage({super.key});

  @override
  State<ImportMessagePage> createState() => _ImportMessagePageState();
}

class _ImportMessagePageState extends State<ImportMessagePage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _group = TextEditingController();
  final TextEditingController _sender = TextEditingController();
  MessageSource _source = MessageSource.manual;

  @override
  void dispose() {
    _controller.dispose();
    _group.dispose();
    _sender.dispose();
    super.dispose();
  }

  /// 摘要就是首行（卡片上那句短标题），原文是整段内容。
  String _summaryOf(String content) {
    for (final String line in content.split('\n')) {
      final String trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        return trimmed.length > 40 ? '${trimmed.substring(0, 40)}…' : trimmed;
      }
    }
    return content;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      AppFeedback.message(context, AppStrings.formRequired);
      return;
    }
    final String content = _controller.text.trim();
    final String group = _group.text.trim();
    final String sender = _sender.text.trim();
    final DateTime now = AppClock.now();
    final InboxMessage message = InboxMessage(
      id: 'import-${now.microsecondsSinceEpoch}',
      origin: MessageOrigin(
        app: _source,
        // 群名→群聊，只有发送人→私聊，都没有→其他。不硬套一个身份。
        type: group.isNotEmpty
            ? MessageSourceType.group
            : (sender.isNotEmpty ? MessageSourceType.direct : MessageSourceType.other),
        groupName: group.isEmpty ? null : group,
        sender: sender.isEmpty ? null : sender,
      ),
      summary: _summaryOf(content),
      detail: content,
      receivedAt: now,
      status: MessageStatus.review,
    );

    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    final bool added;
    try {
      added = await DemoInboxStore.instance.addMessage(message);
    } on LocalWriteException {
      // 导入失败：留在本页，用户填的内容一个字都没丢，可以直接重试。
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(AppStrings.writeFailed),
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }
    if (!added) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('导入失败：这条消息已经存在'), duration: Duration(seconds: 2)),
      );
      return;
    }
    final ({int drafted, int converted})? result =
        AiTakeoverStore.instance.enabled
            ? await AiTakeoverStore.instance.runPending()
            : null;
    Navigator.of(context).pop();
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          result == null
              ? '已收进待处理（AI 接管未开启）'
              : result.converted > 0
                  ? '已收进待处理 · AI 自动加入 ${result.converted} 条安排'
                  : '已收进待处理 · ${result.drafted} 条已有待确认内容',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Scaffold(
      backgroundColor: palette.background,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        backgroundColor: palette.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text('手动导入消息', style: AppTypography.cardTitle(context)),
        iconTheme: IconThemeData(color: palette.textPrimary),
      ),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                AppCard(
                  backgroundColor: palette.brandSoft,
                  borderColor: Colors.transparent,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(Icons.info_outline_rounded,
                          size: 18, color: palette.brand),
                      const SizedBox(width: AppSpacing.m),
                      Expanded(
                        child: Text(
                          '这里保存的是你自己贴进来的文本，不会监听通知、不读取其他应用。'
                          '导入后会进入「待处理」，AI 接管开启时会立即识别一次。',
                          style: AppTypography.caption(context)
                              .copyWith(color: palette.brandInk),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('消息内容', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                AppTextField(
                  controller: _controller,
                  hintText: '粘贴或输入想收集的内容',
                  maxLines: 5,
                  validator: (String? value) {
                    if (value == null || value.trim().isEmpty) {
                      return AppStrings.formRequired;
                    }
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('来源', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    // 「其他应用」只由系统通知的包名映射产生，手动录入时选不出来：
                    // 用户自己录的消息，来源应用是他自己填的，不存在「不知道是哪个」。
                    for (final MessageSource source in MessageSource.values
                        .where((MessageSource s) =>
                            s != MessageSource.other)) ...<Widget>[
                      AppFilterChip(
                        label: source.label,
                        selected: _source == source,
                        onTap: () => setState(() => _source = source),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.m),
                AppTextField(
                  controller: _group,
                  hintText: '群聊名称（可选）',
                  prefixIcon: Icons.groups_outlined,
                  textInputAction: TextInputAction.next,
                ),
                const SizedBox(height: AppSpacing.s),
                AppTextField(
                  controller: _sender,
                  hintText: '发送人（可选）',
                  prefixIcon: Icons.person_outline_rounded,
                  textInputAction: TextInputAction.done,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '留空就显示「群聊名称未知」「发送人未知」——不会从正文里猜一个人名出来。',
                  style: AppTypography.caption(context),
                ),
                const SizedBox(height: AppSpacing.xxl),
                PrimaryButton(
                  label: '收进待处理',
                  icon: Icons.inbox_rounded,
                  onPressed: _submit,
                ),
                const SizedBox(height: AppSpacing.m),
                Center(
                  child: Text(
                    AppStrings.demoOnly,
                    textAlign: TextAlign.center,
                    style: AppTypography.caption(context),
                  ),
                ),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}
