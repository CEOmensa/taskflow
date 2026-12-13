import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/features/ai_assistant/presentation/widgets/assistant_message_content.dart';

void main() {
  testWidgets('普通回复保持原文', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AssistantMessageContent(text: '普通中文回复', style: TextStyle()),
        ),
      ),
    );
    expect(find.text('普通中文回复'), findsOneWidget);
  });

  testWidgets('行内与独立公式可以排版，公式后的中文保留', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AssistantMessageContent(
            text:
                r'公式\(\tan(x/2)\)可以写为：'
                '\n\n'
                r'\[\frac{\sin x}{1+\cos x}\]',
            style: TextStyle(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('代码块中的公式标记作为代码显示', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AssistantMessageContent(
            text:
                '```text\n'
                r'\(\tan x\)'
                '\n```',
            style: TextStyle(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏深色主题显示多行半角公式，长公式可横向滚动', (tester) async {
    final longSum = List.filled(25, r'\sin x').join('+');
    final reply = [
      r'使用$x$作为变量。',
      r'\[',
      r'\tan(x/2)=',
      r'\frac{\sin x}{1+\cos x}',
      r'\]',
      r'$$',
      longSum,
      r'$$',
      r'同样有$$x+x=2x$$。',
    ].join('\n');
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: AssistantMessageContent(
              text: reply,
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Math), findsNWidgets(4));
    final scrollables = tester.stateList<ScrollableState>(
      find.byType(Scrollable),
    );
    expect(
      scrollables.any(
        (s) =>
            s.position.axis == Axis.horizontal &&
            s.position.maxScrollExtent > 0,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('公式无法排版时保留正文和后续段落', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AssistantMessageContent(
            text:
                r'\(\notAValidTexCommand\)'
                '\n\n'
                r'$$'
                '\n\n后续段落',
            style: TextStyle(),
          ),
        ),
      ),
    );
    expect(find.text(r'\notAValidTexCommand'), findsOneWidget);
    expect(find.text('后续段落', findRichText: true), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
