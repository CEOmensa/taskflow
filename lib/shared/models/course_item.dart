/// 今日课程（首页课程区演示数据）。
class CourseItem {
  const CourseItem({
    required this.id,
    required this.name,
    required this.startLabel,
    required this.location,
    this.endLabel = '',
    this.teacher = '',
  });

  final String id;
  final String name;
  final String startLabel;
  final String endLabel;
  final String location;
  final String teacher;

  String get timeRange =>
      endLabel.isEmpty ? startLabel : '$startLabel - $endLabel';
}
