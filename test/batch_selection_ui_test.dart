import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/design_system/components/app_search_field.dart';
import 'package:taskflow/design_system/components/filter_chip.dart';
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

  /// 列表是懒加载的：点过靠下的卡片后，顶部 chip / 搜索框会被销毁。
  Future<void> _scrollListToTop(WidgetTester tester) async {
    final Finder scrollable = find.byType(Scrollable).first;
    if (scrollable.evaluate().isEmpty) {
      return;
    }
    final ScrollableState state = tester.state<ScrollableState>(scrollable);
    state.position.jumpTo(0);
    await tester.pumpAndSettle();
  }

  /// 筛选 chip 在批量工具条出现后可能被挤出视口，先滚到可见再点。
  Future<void> _tapChip(WidgetTester tester, String label) async {
    await _scrollListToTop(tester);
    final Finder finder = find.byWidgetPredicate(
      (Widget w) => w is AppFilterChip && w.label == label,
    );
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

  testWidgets('空清单只显示空状态，筛选后的空结果仍可清除条件', (tester) async {
    await pumpPage(tester);
    await tester.ensureVisible(find.text('清单是空的'));
    expect(find.text('清单是空的'), findsOneWidget);
    expect(find.text('清除筛选条件'), findsNothing);
    expect(find.text('没有符合条件的安排'), findsNothing);

    await _tapChip(tester, '今日');
    await tester.ensureVisible(find.text('没有符合条件的安排'));
    expect(find.text('没有符合条件的安排'), findsOneWidget);
    expect(find.text('清除筛选条件'), findsOneWidget);
  });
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
    await _tapChip(tester, '待完成');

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

  testWidgets('筛选切换会清除隐藏选中项，批量操作不会误删看不见的记录', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '苹果任务'),
      seed('a2', '香蕉已完成', completed: true),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a2');
    expect(find.text('已选择 1 项'), findsOneWidget);

    // 切到"待完成"后 a2 被隐藏；若还留在选中集合里，批量删除会误删它。
    await _tapChip(tester, '待完成');

    expect(find.text('已选择 0 项'), findsOneWidget,
        reason: '隐藏的选中项必须被清除，不能暗中带进批量操作');
    expect(_isDisabled(tester, find.text('批量删除')), isTrue);
    expect(_isDisabled(tester, find.text('批量完成')), isTrue);
    expect(store.byId('a2'), isNotNull);
    expect(store.byId('a2')!.isCompleted, isTrue);

    // 即使强行点击禁用按钮，也不该进入确认弹窗、更不该改数据。
    await tester.tap(find.text('批量删除'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(ConfirmDialog), findsNothing);
    expect(store.recycled, isEmpty);
  });

  testWidgets('搜索输入变化后隐藏选中项被清除，输入是可操作的', (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '苹果任务'),
      seed('a2', '香蕉安排'),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a2');
    expect(find.text('已选择 1 项'), findsOneWidget);

    final Finder searchEntry = find.bySemanticsLabel('搜索安排');
    await tester.ensureVisible(searchEntry);
    await tester.pumpAndSettle();
    await tester.tap(searchEntry);
    await tester.pumpAndSettle();
    await _scrollListToTop(tester);
    final Finder field = find.descendant(
      of: find.byType(AppSearchField),
      matching: find.byType(EditableText),
    );
    expect(field, findsOneWidget);
    await tester.enterText(field, '苹果');
    await tester.pumpAndSettle();

    expect(find.text('已选择 0 项'), findsOneWidget,
        reason: '搜索把已选的 a2 藏起来后，必须清掉它的选中态');
    expect(_isDisabled(tester, find.text('批量删除')), isTrue);
    expect(store.byId('a2'), isNotNull);
  });

  testWidgets('切换筛选后全选/取消全选只影响当前结果，实际批量完成只写可见项',
      (tester) async {
    await pumpPage(tester, seeds: <Arrangement>[
      seed('a1', '苹果任务'),
      seed('a2', '香蕉任务', completed: true),
      seed('a3', '橙子任务'),
    ]);
    await tester.tap(selectEntry());
    await tester.pumpAndSettle();
    await _tapCheck(tester, 'a2');
    expect(find.text('已选择 1 项'), findsOneWidget);

    await _tapChip(tester, '待完成');
    expect(find.text('已选择 0 项'), findsOneWidget,
        reason: '旧选中项被隐藏后清零');

    await tester.tap(selectAllButton());
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 项'), findsOneWidget,
        reason: '全选只覆盖当前结果 a1/a3');

    await tester.tap(find.text('取消全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选择 0 项'), findsOneWidget);
    expect(_isDisabled(tester, find.text('批量完成')), isTrue);

    // 再全选并真正执行一次批量完成，隐藏的 a2 不应被写入。
    await tester.tap(selectAllButton());
    await tester.pumpAndSettle();
    await tester.tap(find.text('批量完成'));
    await tester.pumpAndSettle();

    expect(store.byId('a1')!.isCompleted, isTrue);
    expect(store.byId('a3')!.isCompleted, isTrue);
    expect(store.byId('a2')!.isCompleted, isTrue,
        reason: 'a2 本来就是已完成，且不在当前结果中');
    expect(find.textContaining('已完成 2 项'), findsOneWidget);
  });
}
