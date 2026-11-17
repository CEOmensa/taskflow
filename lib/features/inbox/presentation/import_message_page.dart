import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/inbox_message.dart';

/// 手动导入占位表单：输入、来源选择、必填校验都是真的，
/// 但提交只给演示反馈，不写入任何数据，明确不伪装成已完成功能。
class ImportMessagePage extends StatefulWidget {
  const ImportMessagePage({super.key});

  @override
  State<ImportMessagePage> createState() => _ImportMessagePageState();
}

class _ImportMessagePageState extends State<ImportMessagePage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _controller = TextEditingController();
  MessageSource _source = MessageSource.manual;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      AppFeedback.message(context, AppStrings.formRequired);
      return;
    }
    AppFeedback.message(
      context,
      '演示模式：消息未保存，收集箱不会新增条目',
    );
    Navigator.of(context).pop();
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
                          '当前为界面演示，内容不会保存。后续版本才会接入通知监听、'
                          '系统分享接收与本地识别；现在这里只验证输入与校验交互。',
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
                    for (final MessageSource source
                        in MessageSource.values) ...<Widget>[
                      AppFilterChip(
                        label: source.label,
                        selected: _source == source,
                        onTap: () => setState(() => _source = source),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xxl),
                PrimaryButton(
                  label: '体验导入',
                  icon: Icons.input_rounded,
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
