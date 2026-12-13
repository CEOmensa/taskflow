import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/features/inbox/presentation/widgets/message_detail_sheet.dart';
import 'package:taskflow/shared/models/arrangement.dart';

void main() {
  testWidgets('变更候选显示查看入口', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const message = Arrangement(
      id: 'message',
      messageId: 'message',
      originalText: '明天高数课调到博1C501',
      messageState: MessageState.pending,
      arrangementState: ArrangementState.none,
    );
    const candidate = Arrangement(
      id: 'course',
      arrangementTitle: '高数课',
      messageState: MessageState.processed,
      arrangementState: ArrangementState.active,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: MessageDetailSheet(
              message: message,
              possibleChange: candidate,
            ),
          ),
        ),
      ),
    );
    expect(find.text('可能关联：高数课'), findsOneWidget);
    expect(find.text('查看并手动修改'), findsOneWidget);
    expect(find.text('原安排：时间未设置'), findsOneWidget);
    expect(find.text('新通知：调到博1C501'), findsOneWidget);
  });
}
