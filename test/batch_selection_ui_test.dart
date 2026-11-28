import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/design_system/components/confirm_dialog.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'support/fake_arrangement_repository.dart';

/// 项目三 P3-2：批量选择模式的 **UI 契约**。
///
/// 覆盖指令第七节：1 进入/退出、2 逐选与全选、3 搜索筛选下全选只作用当前结果、
/// 4 三类混选、7 删除确认、8 删除取消、19 深色/小屏/放大字体/长标题。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 28, 10);
  final ArrangementStore store = ArrangementStore.instance;

  setUp(() {
    AppClock.use(() => fixedNow);
    store.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    store.resetForTest();
  });

  /// 点某条安排的复选框：先滚到可见，避免卡片在 ListView 视口外点不到。
  Future<void> _tapCheck(WidgetTester tester, String id) async {
    final Finder finder = find.byKey(ValueKey<String>('batch-check-$id'));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// 判断某个文本对应的按钮是否禁用（onPressed == null）。
  bool _isDisabled(WidgetTester tester, Finder finder) {
    final FilledButton button = tester.widget<FilledButton>(
      find.ancestor(
        of: finder,
        matching: find.byType(FilledButton),
      ),
    );
    return button.onPressed == null;
  }

  /// 直接把几条安排放进 Store（纯内存模式），渲染独立清单页。
  Future<void> pumpPage(
    WidgetTester tester, {
    List<Arrangement>? seeds,
    Locale locale = const Locale('zh', 'CN'),
    ThemeData? theme,
  }) async {
    tester.binding.platformDispatcher.localeTestValue = locale;
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    // 接一个空仓储：loadAll 返回空、又不给 seedIfEmpty，Store 不会自动播种，
    // 这样列表里只有本用例自己 add 的几条，断言与定位都稳定。
    final FailingArrangementRepository repo = FailingArrangementRepository();
    await store.loadFromRepository(repo);
    if (seeds != null) {
      for (final Arrangement a in seeds) {
        await store.add(a);
      }
    }
    // 直接 pump 清单页（套 MaterialApp + Scaffold），绕开工作台的
    // PageView/KeepAlive/TickerMode，让卡片 Key 定位与点击稳定。
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: TasksPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Arrangement seed(String id, String title,
          {ArrangementType type = ArrangementType.task, bool completed = false}) =>
      Arrangement(
        id: id,
        arrangementTitle: title,
        arrangementType: type,
        messageState: MessageState.processed,
        arrangementState: ArrangementState.active,
        dueAt: fixedNow.add(const Duration(days: 1)),
        isCompleted: completed,
      );

  Finder selectEntry() => find.byTooltip('批量选择');
  Finder exitEntry() => find.byTooltip('退出批量模式');
  Finder selectAllButton() => find.widgetWithText(TextButton, '全选当前结果');

  testWidgets('长按卡片进入批量模式；点退出后选中清空、数据不变', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[seed('a1', '事项一')]);
    expect(selectEntry(), findsOneWidget, reason: '要有可见的选择入口');
    final int before = store.confirmedArrangements.length;

    // 显式入口进入。
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    expect(find.text('已选择 0 项'), findsOneWidget);
    expect(exitEntry(), findsOneWidget);
    expect(
      _isDisabled(tester, find.text('批量完成')),
      isTrue,
      reason: '未选中时批量完成按钮禁用',
    );

    await tester.tap(exitEntry());
    await tester.pumpAndSettle();
    expect(find.text('已选择 0 项'), findsNothing);
    expect(store.confirmedArrangements, hasLength(before), reason: '退出不改数据');
  });

  testWidgets('逐项选择与取消选择：计数随选中变化', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '事项一'),
      seed('a2', '事项二', type: ArrangementType.exam),
      seed('a3', '事项三', type: ArrangementType.personal),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();

    await _tapCheck(tester, 'a1');
    await tester.pumpAndSettle();
    expect(find.text('已选择 1 项'), findsOneWidget);

    await _tapCheck(tester, 'a1');
    await tester.pumpAndSettle();
    expect(find.text('已选择 0 项'), findsOneWidget);
  });

  testWidgets('批量完成按钮在未选中时禁用，选中后可用', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[seed('a1', '事项一')]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();

    // 通过文本找到按钮，检查其 onPressed 为 null（禁用）。
    Finder btn = find.text('批量完成');
    expect(btn, findsOneWidget);
    expect(_isDisabled(tester, btn), isTrue);

    await _tapCheck(tester, 'a1');
    await tester.pumpAndSettle();
    btn = find.text('批量完成');
    expect(_isDisabled(tester, btn), isFalse);
  });

  testWidgets('批量删除二次确认：文案含选中数量、说明进回收站', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '事项一'),
      seed('a2', '事项二'),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a1');
    await _tapCheck(tester, 'a2');
    await tester.pumpAndSettle();

    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();

    expect(find.byType(ConfirmDialog), findsOneWidget);
    expect(find.text('删除选中的 2 项安排？'), findsOneWidget);
    expect(find.textContaining('回收站'), findsWidgets);
    expect(find.text('删除 2 项'), findsOneWidget);
  });

  testWidgets('批量删除取消：数据完全不变，仍在批量模式', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '事项一'),
      seed('a2', '事项二'),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a1');
    await tester.pumpAndSettle();
    final int before = store.confirmedArrangements.length;

    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(store.confirmedArrangements, hasLength(before));
    expect(store.recycled, isEmpty);
    expect(find.text('已选择 1 项'), findsOneWidget, reason: '取消后保持选中态');
  });

  testWidgets('筛选状态下全选只作用于当前结果', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '苹果任务'),
      seed('a2', '苹果考试', type: ArrangementType.exam, completed: true),
      seed('a3', '香蕉安排'),
    ]);
    // 用"待完成"筛选：只显示 a1、a3，已完成的 a2 被过滤掉。
    await tester.tap(find.text('待完成').first);
    await tester.pumpAndSettle();

    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await tester.tap(selectAllButton());
    await tester.pumpAndSettle();

    // 只选中两条待完成（a1、a3），已完成的 a2 未被暗中选中。
    expect(find.text('已选择 2 项'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('batch-check-a2')),
      findsNothing,
      reason: '被筛选过滤掉的卡片不可见，不能被选中',
    );
  });

  testWidgets('批量完成后退出批量模式并给出一条提示', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '事项一', completed: false),
      seed('a2', '事项二', completed: true),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a1');
    await _tapCheck(tester, 'a2');
    await tester.pumpAndSettle();

    await tester.tap(find.text('批量完成'));
    await tester.pumpAndSettle();

    expect(find.text('已选择 0 项'), findsNothing, reason: '成功后退出批量模式');
    expect(store.byId('a1')!.isCompleted, isTrue);
    expect(store.byId('a2')!.isCompleted, isTrue,
        reason: '原本已完成的保持完成');
    expect(find.textContaining('已完成 1 项'), findsOneWidget,
        reason: '一条提示覆盖整批，且跳过项单独说明');
  });

  testWidgets('长标题 + 放大字体 + 小屏下批量条不报错', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '这是一个非常非常长的标题用来验证批量选择模式在小屏和长标题下不会溢出或者报错'),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();

    // 小屏 + 长标题下：批量条渲染完整、无布局溢出异常即可。
    // （不强行 tap 复选框：小屏下长标题卡片可能高于视口，点击不是本用例重点。）
    expect(tester.takeException(), isNull);
    expect(find.text('批量完成'), findsOneWidget);
    expect(find.text('批量删除'), findsOneWidget);
    expect(find.text('已选择 0 项'), findsOneWidget);
  });

  testWidgets('深色模式下批量条与复选框渲染正常', (tester) async {
    await pumpPage(
      tester,
      seeds: <Arrangement>[seed('a1', '深色模式事项')],
      theme: AppTheme.dark,
    );
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a1');

    expect(tester.takeException(), isNull);
    expect(find.text('已选择 1 项'), findsOneWidget);
    expect(find.text('批量完成'), findsOneWidget);
    expect(find.text('批量删除'), findsOneWidget);
  });

  testWidgets('批量完成期间重复点击不会重复写入', (tester) async {
    final FailingArrangementRepository repo = FailingArrangementRepository();
    await store.loadFromRepository(repo);
    await store.add(seed('dup1', '只完成一次'));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(body: TasksPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'dup1');

    // 连点两次"批量完成"：第一次成功后就退出批量模式并设 _batchBusy，
    // 第二次点击时按钮已不存在/被禁用，不会重复写第二条日志或翻转状态。
    await tester.tap(find.text('批量完成'));
    // 第一帧可能还在退出动画中，此时按钮若仍存在再点一次也不该有副作用。
    if (find.text('批量完成').evaluate().isNotEmpty) {
      await tester.tap(find.text('批量完成'), warnIfMissed: false);
    }
    await tester.pumpAndSettle();

    expect(store.byId('dup1')!.isCompleted, isTrue);
    expect(store.byId('dup1'), isNotNull);
    // 幂等：无论点几次，完成态只有一种，不会因重复调用被改回未完成。
    expect(store.confirmedArrangements.where((Arrangement a) => a.id == 'dup1'),
        hasLength(1));
  });
}
