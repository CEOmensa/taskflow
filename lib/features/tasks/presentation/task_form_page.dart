import '../../../core/utils/app_clock.dart';
import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../core/utils/date_utils.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_card.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/spacing.dart';
import '../../../design_system/typography.dart';
import '../../../shared/models/task_item.dart';

/// 新建任务表单占位页：输入、选择、必填校验、日期选择都是真的，
/// 提交只给演示反馈，不写入任何持久化数据。
class TaskFormPage extends StatefulWidget {
  const TaskFormPage({super.key});

  @override
  State<TaskFormPage> createState() => _TaskFormPageState();
}

class _TaskFormPageState extends State<TaskFormPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _dueController = TextEditingController();
  TaskCategory _category = TaskCategory.homework;
  TaskPriority _priority = TaskPriority.medium;
  DateTime? _dueDate;

  @override
  void dispose() {
    _titleController.dispose();
    _dueController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final DateTime now = AppClock.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? now,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: '选择截止日期',
    );
    if (picked == null) {
      return;
    }
    setState(() {
      _dueDate = picked;
      _dueController.text =
          '${picked.year}年${picked.month}月${picked.day}日 '
          '周${AppDateUtils.weekdayLabels[picked.weekday - 1]}';
    });
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) {
      AppFeedback.message(context, AppStrings.formRequired);
      return;
    }
    AppFeedback.message(
      context,
      '演示模式：任务内容未保存，退出应用后不会保留',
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
        title: Text('新建任务', style: AppTypography.cardTitle(context)),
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
                          '当前为界面演示，内容不会保存：项目一未接入本地数据库。'
                          '输入、日期选择与必填校验都是真实交互，提交不会写入任何数据。',
                          style: AppTypography.caption(context)
                              .copyWith(color: palette.brandInk),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('任务名称', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                AppTextField(
                  controller: _titleController,
                  hintText: '例如：完成高数第 3 章习题',
                  validator: (String? value) {
                    if (value == null || value.trim().isEmpty) {
                      return AppStrings.formRequired;
                    }
                    if (value.trim().length > 40) {
                      return '任务名称请控制在 40 字以内';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('截止时间', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                AppTextField(
                  controller: _dueController,
                  hintText: '点此选择日期',
                  prefixIcon: Icons.event_outlined,
                  readOnly: true,
                  onTap: _pickDate,
                  validator: (String? value) {
                    if (_dueDate == null) {
                      return '请选择截止日期';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('任务分类', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    for (final TaskCategory category
                        in TaskCategory.values) ...<Widget>[
                      AppFilterChip(
                        label: category.label,
                        selected: _category == category,
                        onTap: () => setState(() => _category = category),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
                Text('优先级', style: AppTypography.sectionTitle(context)),
                const SizedBox(height: AppSpacing.m),
                Wrap(
                  spacing: AppSpacing.s,
                  runSpacing: AppSpacing.s,
                  children: <Widget>[
                    for (final TaskPriority priority
                        in TaskPriority.values) ...<Widget>[
                      AppFilterChip(
                        label: priority.label,
                        selected: _priority == priority,
                        onTap: () => setState(() => _priority = priority),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: AppSpacing.xxl),
                PrimaryButton(
                  // 不叫「创建任务」：当前不会创建任何东西，避免误解。
                  label: '体验提交',
                  icon: Icons.check_rounded,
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
