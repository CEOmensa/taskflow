import 'package:flutter/material.dart';

import '../../../../../design_system/colors.dart';
import '../../../../../design_system/components/app_card.dart';
import '../../../../../design_system/components/status_tag.dart';
import '../../../../../design_system/spacing.dart';
import '../../../../../design_system/typography.dart';
import '../../../../../shared/models/course_item.dart';

/// 首页「今日课程」。
class CourseList extends StatelessWidget {
  const CourseList({
    super.key,
    required this.courses,
    required this.onTap,
  });

  final List<CourseItem> courses;
  final ValueChanged<CourseItem> onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    if (courses.isEmpty) {
      return AppCard(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Center(
            child: Text('今天没有课程，好好安排自主时间',
                style: AppTypography.caption(context)),
          ),
        ),
      );
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < courses.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpacing.itemGap),
          AppCard(
            onTap: () => onTap(courses[i]),
            padding: const EdgeInsets.all(AppSpacing.l),
            child: Row(
              children: <Widget>[
                Container(
                  width: 46,
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
                  decoration: BoxDecoration(
                    color: palette.infoSoft,
                    borderRadius: BorderRadius.circular(AppSpacing.s),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text(
                        courses[i].startLabel,
                        style: AppTypography.bodyStrong(context)
                            .copyWith(fontSize: 12, color: palette.info),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '开始',
                        style: AppTypography.overline(context).copyWith(
                          fontSize: 9,
                          color: palette.info,
                          letterSpacing: 0,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        courses[i].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.cardTitle(context),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: <Widget>[
                          Icon(Icons.place_outlined,
                              size: 13, color: palette.textHint),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              courses[i].location,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.caption(context),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                StatusTag(
                  label: courses[i].timeRange,
                  tone: StatusTone.neutral,
                  compact: true,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
