import 'package:flutter/material.dart';

import '../../../core/constants/app_strings.dart';
import '../../../design_system/colors.dart';
import '../../../design_system/components/app_buttons.dart';
import '../../../design_system/components/app_feedback.dart';
import '../../../design_system/components/app_scaffold.dart';
import '../../../design_system/components/app_state_view.dart';
import '../../../design_system/components/app_text_field.dart';
import '../../../design_system/components/filter_chip.dart';
import '../../../design_system/components/section_header.dart';
import '../../../design_system/components/status_tag.dart';
import '../../../design_system/components/task_card.dart';
import '../../../design_system/spacing.dart';
import '../../../navigation/navigation_config.dart';
import '../../../shared/models/task_item.dart';
import '../mock/tasks_mock_data.dart';

/// 任务筛选维度。
enum TaskFilter {
  all('全部'),
  today('今日'),
  pending('待完成'),
  completed('已完成'),
  overdue('已逾期');

  const TaskFilter(this.label);

  final String label;
}

/// 任务页：项目一不接入真实任务数据库，
/// 但筛选、分类、搜索、详情跳转、新建入口都是真实交互。
class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  final TextEditingController _searchController = TextEditingController();
  late final DateTime _now = DateTime.now();
  late final List<TaskItem> _tasks = TasksMockData.items(_now);
  String _query = '';
  TaskFilter _filter = TaskFilter.all;
  TaskCategory? _category;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _matches(TaskItem task) {
    if (_category != null && task.category != _category) {
      return false;
    }
    switch (_filter) {
      case TaskFilter.all:
        break;
      case TaskFilter.today:
        if (!task.isToday(_now)) {
          return false;
        }
      case TaskFilter.pending:
        if (task.status(_now) != TaskStatus.pending) {
          return false;
        }
      case TaskFilter.completed:
        if (task.status(_now) != TaskStatus.completed) {
          return false;
        }
      case TaskFilter.overdue:
        if (task.status(_now) != TaskStatus.overdue) {
          return false;
        }
    }
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) {
      return true;
    }
    return '${task.title} ${task.categoryLabel} ${task.note}'
        .toLowerCase()
        .contains(q);
  }

  void _reset() {
    _searchController.clear();
    setState(() {
      _query = '';
      _filter = TaskFilter.all;
      _category = null;
    });
  }

  void _openDetail(TaskItem task) {
    Navigator.of(context).pushNamed(
      AppRoutes.taskDetail,
      arguments: TaskDetailArgs(task: task, now: _now),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final List<TaskItem> visible =
        _tasks.where(_matches).toList(growable: false);

    return AppScaffold(
      title: AppStrings.tasks,
      subtitle: '共 ${_tasks.length} 项 · ${AppStrings.demoBadge}',
      trailing: _newTaskButton(context, palette),
      body: ListView(
        padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
        children: <Widget>[
          AppTextField(
            controller: _searchController,
            hintText: '搜索任务名称或分类',
            prefixIcon: Icons.search_rounded,
            onChanged: (String value) => setState(() => _query = value),
            suffix: _query.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close_rounded,
                        size: 18, color: palette.textHint),
                    onPressed: _reset,
                    tooltip: '清空搜索',
                  ),
          ),
          const SizedBox(height: AppSpacing.m),
          _chipRow(
            <Widget>[
              for (final TaskFilter filter in TaskFilter.values) ...<Widget>[
                AppFilterChip(
                  label: filter.label,
                  selected: _filter == filter,
                  onTap: () => setState(() => _filter = filter),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          _chipRow(
            <Widget>[
              AppFilterChip(
                label: '全部分类',
                selected: _category == null,
                onTap: () => setState(() => _category = null),
              ),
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
          const SizedBox(height: AppSpacing.sectionGap),
          SectionHeader(
            title: '任务列表',
            subtitle: '当前显示 ${visible.length} 项',
          ),
          const SizedBox(height: AppSpacing.m),
          AppStateView(
            state: visible.isEmpty
                ? AppViewState.empty
                : AppViewState.normal,
            emptyTitle: '没有符合条件的任务',
            emptyMessage: '换个筛选条件，或清除搜索内容',
            emptyActionLabel: '清除筛选',
            onEmptyAction: _reset,
            child: Column(
              children: <Widget>[
                for (int i = 0; i < visible.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: AppSpacing.itemGap),
                  TaskCard(
                    task: visible[i],
                    now: _now,
                    onTap: () => _openDetail(visible[i]),
                    onToggle: () => AppFeedback.demoOnly(context),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          PrimaryButton(
            label: '新建任务',
            icon: Icons.add_task_rounded,
            onPressed: () =>
                Navigator.of(context).pushNamed(AppRoutes.taskForm),
          ),
          const SizedBox(height: AppSpacing.m),
          Center(
            child: StatusTag(
              label: AppStrings.demoBadge,
              tone: StatusTone.neutral,
              compact: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipRow(List<Widget> chips) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: <Widget>[
          for (final Widget chip in chips) ...<Widget>[
            Padding(padding: const EdgeInsets.only(right: AppSpacing.s), child: chip),
          ],
        ],
      ),
    );
  }

  Widget _newTaskButton(BuildContext context, AppPalette palette) {
    return Semantics(
      button: true,
      label: '新建任务',
      child: InkWell(
        onTap: () => Navigator.of(context).pushNamed(AppRoutes.taskForm),
        borderRadius: BorderRadius.circular(AppSpacing.s),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.s),
          decoration: BoxDecoration(
            color: palette.brandSoft,
            borderRadius: BorderRadius.circular(AppSpacing.s),
          ),
          child: Icon(Icons.add_rounded,
              size: AppSpacing.icon, color: palette.brand),
        ),
      ),
    );
  }
}
