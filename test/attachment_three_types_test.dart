import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/data/attachments/attachment_service.dart';
import 'package:taskflow/features/tasks/presentation/widgets/attachment_section.dart';
import 'package:taskflow/navigation/app_navigation.dart';
import 'package:taskflow/navigation/navigation_config.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

/// P4b：三类安排共用同一个详情页，图片附件区域**三类都要有**。
///
/// 这条守的是"不要为某一类单独开小灶"：只要有一类漏了附件区，从那一类
/// 点进去就看不到已存的图，用户会以为图片丢了。
///
/// 另外守一条：附件区拿到的 ID 必须**是这条安排自己的 ID**——三个入口
/// （清单 / 概览 / 日历）最后都走 `ArrangementDetailArgs(id: arrangement.id)`，
/// 所以只要详情页把 `id` 原样传下去，三处看到的就是同一组。
ArrangementStore get store => ArrangementStore.instance;

void main() {
  setUp(() {
    store.resetForTest();
    AttachmentService.detachRuntimeForTest();
  });

  tearDown(() {
    store.resetForTest();
    AttachmentService.detachRuntimeForTest();
  });

  testWidgets('考试 / 任务 / 个人安排：详情页都有「图片附件」，且拿到的是自己的 ID',
      (WidgetTester tester) async {
    final Arrangement exam = await store.createArrangement(
      type: ArrangementType.exam,
      title: '结构力学考试',
      dueAt: DateTime(2026, 11, 26, 9),
      durationMinutes: 120,
    );
    final Arrangement task = await store.createArrangement(
      type: ArrangementType.task,
      title: '交活动策划',
      dueAt: DateTime(2026, 11, 25, 17),
      durationMinutes: 60,
    );
    final Arrangement personal = await store.createArrangement(
      type: ArrangementType.personal,
      title: '社团例会',
      dueAt: DateTime(2026, 11, 27, 19),
      durationMinutes: 90,
    );

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => Column(
            children: <Widget>[
              for (final (String key, Arrangement a)
                  in <(String, Arrangement)>[
                ('open-exam', exam),
                ('open-task', task),
                ('open-personal', personal),
              ])
                TextButton(
                  onPressed: () => Navigator.of(context).pushNamed(
                    AppRoutes.arrangementDetail,
                    arguments: ArrangementDetailArgs(id: a.id),
                  ),
                  child: Text(key),
                ),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    for (final (String key, Arrangement expected)
        in <(String, Arrangement)>[
      ('open-exam', exam),
      ('open-task', task),
      ('open-personal', personal),
    ]) {
      await tester.tap(find.text(key));
      await tester.pumpAndSettle();

      expect(find.text('安排详情'), findsOneWidget);
      expect(find.text('图片附件'), findsOneWidget,
          reason: '${expected.arrangementType?.label ?? '这一类'}也该有附件区');

      // 关键断言：附件区收到的 ID 就是这条安排的 ID。
      // 三张卡片点进来的页面各自拿到自己的 ID，所以附件不会串。
      final AttachmentSection section =
          tester.widget<AttachmentSection>(find.byType(AttachmentSection));
      expect(section.arrangementId, expected.id);

      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('没有附件服务时不崩，给出「当前不可用」而不是假装没有图片',
      (WidgetTester tester) async {
    final Arrangement one = await store.createArrangement(
      type: ArrangementType.task,
      title: '一条任务',
    );

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      onGenerateRoute: AppNavigation.onGenerateRoute,
      home: Builder(
        builder: (BuildContext context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).pushNamed(
              AppRoutes.arrangementDetail,
              arguments: ArrangementDetailArgs(id: one.id),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('附件功能当前不可用'), findsOneWidget);
    expect(find.text('还没有图片'), findsNothing,
        reason: '拿不到服务时说"没有图片"会让用户以为图没了');
  });
}
