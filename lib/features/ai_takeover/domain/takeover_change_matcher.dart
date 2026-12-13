import '../../../shared/models/arrangement.dart';

/// Suggests an existing arrangement only when a change names it uniquely.
class TakeoverChangeMatcher {
  static final _change = RegExp(r'调到|改到|换到|更改|调整|改期|延期|推迟|取消|停课|换教室');

  static String? changeFragment(String body) {
    final change = _change.firstMatch(body);
    if (change == null) return null;
    final tail = body.substring(change.start).trim();
    return tail.length <= 80 ? tail : '${tail.substring(0, 80)}…';
  }

  static Arrangement? uniqueMatch(String body, Iterable<Arrangement> items) {
    final change = _change.firstMatch(body);
    if (change == null) return null;
    final subject = body.substring(0, change.start);
    final matches = items.where((item) {
      if (!item.isActive || item.isAiSuggested || item.isCompleted)
        return false;
      final title = (item.arrangementTitle ?? '').trim();
      final name = title.replaceFirst(RegExp(r'^(?:参加|参与|上|进行|完成|提交)'), '');
      return name.runes.length >= 3 && subject.contains(name);
    }).toList();
    return matches.length == 1 ? matches.single : null;
  }
}
