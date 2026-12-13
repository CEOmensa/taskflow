import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_takeover/domain/takeover_change_matcher.dart';
import 'package:taskflow/shared/models/arrangement.dart';

void main() {
  Arrangement item(String id, String title, {bool completed = false}) =>
      Arrangement(
        id: id,
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        arrangementTitle: title,
        arrangementType: ArrangementType.personal,
        isCompleted: completed,
      );
  test('仅在变更通知明确指向唯一事项时提供候选', () {
    final course = item('one', '上高数课');
    expect(
      TakeoverChangeMatcher.uniqueMatch('明天高数课调到博1C501', [course])?.id,
      'one',
    );
    expect(TakeoverChangeMatcher.uniqueMatch('更改一下，在博1C501', [course]), isNull);
    expect(
      TakeoverChangeMatcher.uniqueMatch('明天高数课调到博1C501', [
        course,
        item('two', '高数课'),
      ]),
      isNull,
    );
    expect(
      TakeoverChangeMatcher.uniqueMatch('明天高数课调到博1C501', [
        item('done', '高数课', completed: true),
      ]),
      isNull,
    );
    expect(TakeoverChangeMatcher.uniqueMatch('明天上高数课', [course]), isNull);
  });
}
