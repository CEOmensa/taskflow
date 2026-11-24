import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/constants/app_strings.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/check_circle.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';

import 'support/fake_arrangement_repository.dart';
import 'support/workbench_nav.dart';

/// 写库失败时**用户看到什么**（V2.9 R1 修补）。
///
/// ## 为什么这条必须用 widget 测试
///
/// `write_through_contract_test.dart` 已经验证了 store 层：
/// 失败时抛异常、内存不变、库不变。但那只是"内核"的行为。
/// 用户看不到 store，他看到的是：勾选圈有没有变绿、有没有弹"已标记完成"。
///
/// 如果页面在 `await` 之前就播了成功动画，或失败后没提示，
/// store 层全绿也照样是"界面说成功、数据没保存"——那正是 R1 要消灭的东西。
///
/// 所以这里断言三件事：
/// 1. **不显示成功**：不出现「已标记完成」提示，卡片不进入已完成分组；
/// 2. **明确提示失败**：出现「本地保存失败…」的 SnackBar，且不是沉默；
/// 3. **内存与库一致**：store 里的状态没变，仓储一次提交都没有。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 22, 10, 0);
  late FailingArrangementRepository repo;

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    ArrangementStore.instance.detachRepositoryForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
  });

  Future<void> openTasks(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 3000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    repo = FailingArrangementRepository();
    await ArrangementStore.instance.loadFromRepository(
      repo,
      seedIfEmpty: ArrangementStore.buildInitialSeed(),
    );
    // 播种完成后才打开失败开关：先失败连库都建不起来。
    repo.failWrites = true;

    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '清单');
  }

  /// 卡片上的勾选圈。
  ///
  /// 按 [CheckCircle] 定位而不是 `InkResponse`：卡片里可能还有别的可点区域，
  /// 按类型取第一个容易点到"打开详情"那一层，测试就会在错误的页面上断言。
  Finder circleOf(String title) {
    return find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(ArrangementCard),
      ),
      matching: find.byType(CheckCircle),
    );
  }

  testWidgets('勾选时写库失败：不显示成功、提示保存失败、状态不动', (WidgetTester tester) async {
    await openTasks(tester);

    const String title = '高等数学第 3 章习题';
    expect(find.text(title), findsOneWidget);

    final int commitsBefore = repo.commits;
    final bool completedBefore = _isCompleted(title);

    await tester.tap(circleOf(title));
    // 让异步提交跑完（它会失败），再让失败提示与回退动画走完
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    // 1. 绝不能出现"成功"提示
    expect(find.text('已标记完成'), findsNothing,
        reason: '写库失败时不能告诉用户"已标记完成"');

    // 2. 必须明确提示保存失败
    expect(find.text(AppStrings.writeFailed), findsOneWidget,
        reason: '失败要有可读的提示，不能静默吞掉');

    // 3. 内存与库都停在原状态
    expect(_isCompleted(title), completedBefore,
        reason: 'store 里的完成状态不该被改动');
    expect(repo.commits, commitsBefore,
        reason: '失败的事务一次都不该提交');

    // 4. 在途标记必须清掉
    //
    // 这条不是凑数：写队列的尾巴如果卡住，`_pending` 会永远留着这个 id，
    // 界面就会一直显示"处理中"并挡掉用户的每一次重试——比报错更糟，
    // 因为用户连"再点一次"都做不到。详见 ArrangementStore._tail 的注释。
    expect(ArrangementStore.instance.hasPendingWrites, isFalse,
        reason: '失败也要把这条从"在途"里摘掉，否则卡片永久卡在处理中');

    // 5. 卡片还在原来的分组里（没跳进「已完成」）
    expect(find.text('已完成 · 2'), findsOneWidget,
        reason: '演示种子有 2 条已完成；失败后不该变成 3 条');
  });

  testWidgets('失败之后再成功一次：提示切换，状态正常落库', (WidgetTester tester) async {
    await openTasks(tester);

    const String title = '高等数学第 3 章习题';

    // 先失败
    await tester.tap(circleOf(title));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(AppStrings.writeFailed), findsOneWidget);

    // 恢复后重试：这次必须成功，而且提示是"已标记完成"
    repo.failWrites = false;
    final int commitsBefore = repo.commits;

    await tester.tap(circleOf(title));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('已标记完成'), findsOneWidget,
        reason: '这次提交成功了，就该给成功提示');
    expect(find.text(AppStrings.writeFailed), findsNothing);
    expect(repo.commits, greaterThan(commitsBefore));
    expect(_isCompleted(title), isTrue);
  });
}

bool _isCompleted(String title) {
  for (final Arrangement item in ArrangementStore.instance.all) {
    if (item.displayTitle == title) {
      return item.isCompleted;
    }
  }
  throw StateError('找不到安排：$title');
}
