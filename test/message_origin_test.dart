import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/app/app_config.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/design_system/components/message_origin_view.dart';
import 'package:taskflow/features/tasks/presentation/widgets/arrangement_card.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_page.dart';
import 'package:taskflow/features/tasks/presentation/tasks_page.dart';
import 'package:taskflow/features/inbox/presentation/widgets/inbox_message_card.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/models/inbox_message.dart';
import 'package:taskflow/shared/models/task_item.dart';
import 'support/workbench_nav.dart';

/// V2.2：消息来源（应用 / 类型 / 群名 / 发送人）与任务端的一致性。
///
/// 这一组用例对应验收清单的八条：
/// 1. 群聊显示应用 + 群名 + 发送人；
/// 2. 私聊显示应用 + 发送人；
/// 3. 字段缺失时明确写「未知」，**不拿正文里的「学习委员：」当发送人**；
/// 4. 转成任务后任务卡片与详情显示同一份来源；
/// 5. 手动创建的任务不显示任何来源；
/// 6. 长群名在卡片上省略、在详情里完整；360dp + 1.35 倍字体 + 深色不溢出；
/// 7. 原有消息操作（筛选、转化、删除）不受影响——见 `inbox_*_test.dart`；
/// 8. 组件与测试记录同步更新——见 `docs/component_guide.md` 第七节。
void main() {
  setUp(() {
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
  });

  tearDown(() {
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    AppTicker.instance.resetForTest();
    AppClock.reset();
    AppConfig.themeMode.value = ThemeMode.system;
  });

  /// 收集箱的 AI 状态蓝点是无限循环动画，`pumpAndSettle` 永远等不到静止。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openInbox(WidgetTester tester) async {
    await tester.pumpWidget(const TaskFlowApp());
    await tester.pumpAndSettle();
    await openWorkbenchTab(tester, '消息');
    await settle(tester);
  }

  Finder cardOf(String text) => find.ancestor(
        of: find.text(text),
        matching: find.byType(InboxMessageCard),
      );

  /// 卡片里的来源行。
  ///
  /// 来源用 `Text.rich` 渲染（应用名加粗、占位词斜体），`find.text` 默认只匹配
  /// `Text.data`，对富文本得显式打开 `findRichText`。
  Finder originIn(Finder card, String label) => find.descendant(
        of: card,
        matching: find.text(label, findRichText: true),
      );

  // ---------------------------------------------------------------------
  // 一、文案口径（纯模型层，不依赖界面）
  // ---------------------------------------------------------------------

  group('来源文案口径', () {
    test('群聊：应用 · 群名 · 发送人', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '高数学习群',
        sender: '张三',
      );
      expect(origin.compactLabel, '微信 · 高数学习群 · 张三');
      expect(
        origin.parts.every((MessageOriginPart p) => !p.inferred),
        isTrue,
        reason: '三个字段都真读到了，不该有任何占位词',
      );
    });

    test('群聊缺发送人：明确写「发送人未知」，不留空', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '高数学习群',
      );
      expect(origin.compactLabel, '微信 · 高数学习群 · 发送人未知');
      expect(origin.parts.last.inferred, isTrue);
    });

    test('群聊缺群名：明确写「群聊名称未知」，不退化成私聊的样子', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        sender: '张三',
      );
      expect(origin.compactLabel, '微信 · 群聊名称未知 · 张三');
    });

    test('私聊：应用 + 发送人，不出现群名占位', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.direct,
        sender: '李四',
      );
      expect(origin.compactLabel, '微信 · 李四');
    });

    test('私聊缺发送人：仍然说清楚缺了什么', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.direct,
      );
      expect(origin.compactLabel, '微信 · 发送人未知');
    });

    test('其他来源：短信带发送方名称', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.sms,
        type: MessageSourceType.other,
        sender: '图书馆',
      );
      expect(origin.compactLabel, '短信 · 图书馆');
    });

    test('只有应用：不补任何占位词', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.campus,
        type: MessageSourceType.other,
      );
      expect(origin.compactLabel, '教务通知');
    });

    test('完全没有来源：来源未知', () async {
      expect(MessageOrigin.unknown.isEmpty, isTrue);
      expect(MessageOrigin.unknown.compactLabel, '来源未知');
      expect(MessageOrigin.unknown.parts.single.inferred, isTrue);
    });

    test('空白字符串不算「有值」', () async {
      const MessageOrigin origin = MessageOrigin(
        app: MessageSource.wechat,
        type: MessageSourceType.group,
        groupName: '   ',
        sender: '',
      );
      expect(origin.hasGroupName, isFalse);
      expect(origin.hasSender, isFalse);
      expect(origin.compactLabel, '微信 · 群聊名称未知 · 发送人未知');
    });
  });

  test('完成任务后来源不丢：copyWith 原样带过去', () async {
    const MessageOrigin origin = MessageOrigin(
      app: MessageSource.wechat,
      type: MessageSourceType.group,
      groupName: '高数学习群',
      sender: '张三',
    );
    final TaskItem task = TaskItem(
      id: 't1',
      title: '交高数作业',
      priority: TaskPriority.high,
      category: TaskCategory.homework,
      origin: origin,
    );

    final TaskItem done = task.copyWith(isCompleted: true);
    expect(done.isCompleted, isTrue);
    expect(done.origin, origin);
    expect(done.hasOrigin, isTrue);
  });

  test('手动任务没有来源：origin 为空，不生成任何占位', () async {
    final TaskItem manual = TaskItem(
      id: 't2',
      title: '买面包板',
      priority: TaskPriority.low,
      category: TaskCategory.personal,
    );
    expect(manual.origin, isNull);
    expect(manual.hasOrigin, isFalse);
  });

  // ---------------------------------------------------------------------
  // 二、消息卡片与详情
  // ---------------------------------------------------------------------

  testWidgets('群聊消息卡片：一行显示应用 · 群名 · 发送人',
      (WidgetTester tester) async {
    await openInbox(tester);

    final Finder card = cardOf('社团部长：明天下午五点前把活动策划发我');
    expect(card, findsOneWidget);
    expect(originIn(card, '微信 · 社团部长群 · 王宇'), findsOneWidget);
  });

  testWidgets('私聊消息卡片：显示应用 + 对方，不显示群名占位',
      (WidgetTester tester) async {
    await openInbox(tester);

    final Finder card = cardOf('班长：四级模拟考准考证记得打印');
    expect(card, findsOneWidget);
    expect(originIn(card, '微信 · 陈浩'), findsOneWidget);
  });

  testWidgets('缺发送人 / 缺群名 / 完全没来源：三种情况各自给明确提示',
      (WidgetTester tester) async {
    await openInbox(tester);

    // 正文里写着「辅导员：」，但发送人字段是空的 —— 必须写「发送人未知」，
    // 不能把那三个字当成人名。
    await tester.scrollUntilVisible(
      cardOf('辅导员：奖学金材料下周一前交到办公室'),
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    expect(
      originIn(cardOf('辅导员：奖学金材料下周一前交到办公室'),
          '微信 · 考研数学冲刺群 · 发送人未知'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      cardOf('赵敏：帮我在三教门口带一份实验报告'),
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    expect(
      originIn(cardOf('赵敏：帮我在三教门口带一份实验报告'),
          '微信 · 群聊名称未知 · 赵敏'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      cardOf('周三前把实验预习报告交到 3 号楼 205'),
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    expect(
      originIn(cardOf('周三前把实验预习报告交到 3 号楼 205'), '来源未知'),
      findsOneWidget,
    );
  });

  testWidgets('消息详情：四个字段逐行列出，长群名完整显示（卡片上才省略）',
      (WidgetTester tester) async {
    await openInbox(tester);

    const String summary = '学习委员：高数作业明天上课前交，别忘啦';
    final Finder card = cardOf(summary);
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(card);
    await settle(tester);

    final Finder block = find.byType(MessageOriginBlock);
    expect(block, findsOneWidget);

    // 四个标签都在，字段名与卡片上的一行文案能对上号。
    expect(find.descendant(of: block, matching: find.text('来源应用')),
        findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('来源类型')),
        findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('群名称')),
        findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('发送人')),
        findsOneWidget);

    // 13 个字的群名在详情里是完整的一整行（没有省略号）。
    expect(
      find.descendant(of: block, matching: find.text('2024级高数A班学习交流群')),
      findsOneWidget,
    );
    expect(find.descendant(of: block, matching: find.text('群聊')), findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('李静')), findsOneWidget);
  });

  testWidgets('来源未知的消息：详情不摆四行「未知」，一句话说清楚',
      (WidgetTester tester) async {
    await openInbox(tester);

    final Finder card = cardOf('周三前把实验预习报告交到 3 号楼 205');
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.tap(card);
    await settle(tester);

    expect(find.textContaining('来源未知：这条消息没有携带来源信息'), findsOneWidget);
    expect(find.text('来源应用'), findsNothing,
        reason: '四个字段一个都没有，列四行「未知」等于什么都没说');
  });

  // ---------------------------------------------------------------------
  // 三、消息转任务后的来源一致性
  // ---------------------------------------------------------------------

  testWidgets('转任务后：任务卡片与任务详情都显示与消息相同的来源',
      (WidgetTester tester) async {
    await openInbox(tester);

    const String summary = '社团部长：明天下午五点前把活动策划发我';
    const String taskTitle = '明天下午五点前把活动策划发我';
    const String originLabel = '微信 · 社团部长群 · 王宇';

    final Finder card = cardOf(summary);
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    await tester.ensureVisible(card);
    await settle(tester);

    // 右滑 → 面板 → 直接确认（任务名用预填值）。
    await tester.drag(card, const Offset(150, 0));
    await settle(tester);
    final Finder create = find.widgetWithText(PrimaryButton, '创建安排');
    await tester.ensureVisible(create);
    await settle(tester);
    await tester.tap(create);
    await settle(tester);

    // 词条落库，来源整块跟着走。
    final List<TaskItem> created = DemoTaskStore.instance.items
        .where((TaskItem t) => t.title == taskTitle)
        .toList(growable: false);
    expect(created, hasLength(1), reason: '确认之后应当建出一条任务');
    expect(created.single.origin?.compactLabel, originLabel,
        reason: '任务上的来源必须与消息同源，不能字段级搬运出偏差');

    // 任务页：卡片上的来源行
    await openWorkbenchTab(tester, '清单');
    await settle(tester);
    final Finder taskCard = find.ancestor(
      of: find.text(taskTitle),
      matching: find.byType(ArrangementCard),
    );
    await tester.scrollUntilVisible(
      taskCard,
      200,
      scrollable: pageScrollableOf(TasksPage),
    );
    await settle(tester);
    expect(
      find.descendant(
        of: taskCard,
        matching: find.text(originLabel, findRichText: true),
      ),
      findsOneWidget,
    );

    // 任务详情：来源卡片，四个字段齐全
    await tester.tap(taskCard);
    await tester.pumpAndSettle();
    expect(find.text('来源信息'), findsOneWidget);
    final Finder block = find.byType(MessageOriginBlock);
    expect(block, findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('社团部长群')),
        findsOneWidget);
    expect(find.descendant(of: block, matching: find.text('王宇')),
        findsOneWidget);
  });

  testWidgets('手动创建的任务：卡片与详情都不出现任何来源文案',
      (WidgetTester tester) async {
    await openInbox(tester);
    await openWorkbenchTab(tester, '清单');
    await settle(tester);

    // 用任务页顶部的快速添加输入框建一条，和消息没有任何关系。
    const String manualTitle = '买一块面包板';
    final Finder input = find.byType(TextField).first;
    await tester.enterText(input, manualTitle);
    await settle(tester);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);

    final Finder card = find.ancestor(
      of: find.text(manualTitle),
      matching: find.byType(ArrangementCard),
    );
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: pageScrollableOf(TasksPage),
    );
    await settle(tester);

    expect(
      find.descendant(of: card, matching: find.byType(MessageOriginLine)),
      findsNothing,
      reason: '手动任务没有来源，不该出现「来源未知」这种凭空冒出来的字样',
    );

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text('来源信息'), findsNothing);
    expect(find.byType(MessageOriginBlock), findsNothing);
  });

  // ---------------------------------------------------------------------
  // 四、紧凑空间：小屏 + 大字体 + 深色
  // ---------------------------------------------------------------------

  testWidgets('360dp + 1.35 倍字体 + 深色：长群名不溢出，详情仍能看到完整来源',
      (WidgetTester tester) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(360, 640) * 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.35;
    AppConfig.themeMode.value = ThemeMode.dark;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    await openInbox(tester);

    const String summary = '学习委员：高数作业明天上课前交，别忘啦';
    final Finder card = cardOf(summary);
    await tester.scrollUntilVisible(
      card,
      200,
      scrollable: pageScrollableOf(InboxPage),
    );
    await settle(tester);
    expect(tester.takeException(), isNull,
        reason: '卡片上的来源行必须能省略，而不是挤爆布局');

    await tester.tap(card);
    await settle(tester);
    expect(tester.takeException(), isNull,
        reason: '详情面板里的长群名要换行，不能溢出');
    expect(find.text('2024级高数A班学习交流群'), findsOneWidget);
  });
}
