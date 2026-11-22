import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/core/utils/app_ticker.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/calendar/data/demo_calendar_store.dart';
import 'package:taskflow/features/inbox/data/demo_inbox_store.dart';
import 'package:taskflow/features/tasks/data/demo_task_store.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/calendar_event.dart';
import 'support/workbench_nav.dart';

/// V2.7 B7 第六节 + 第十二节「全自动模式」七条。
///
/// 种子里 8 条待处理消息的分类结果是固定的：
///
/// | 消息 | 内容要点 | 结果 |
/// |---|---|---|
/// | msg-002 | 高数作业明天交 | 任务（高）|
/// | msg-006 | 四级模拟考 | 考试（高）|
/// | msg-007 | 社团部长要活动策划 | 任务（高）|
/// | msg-008 | 辅导员要奖学金材料 | 任务（高）|
/// | msg-009 | 帮我带一份实验报告 | 任务（高）|
/// | msg-010 | 预习报告交到 3 号楼 | 任务（高）|
/// | msg-001 | 课程调整（没有要做的事）| 判不了 |
/// | msg-004 | 研讨间到期（地点 + 时间）| 判不了 |
///
/// 所以「全自动」会转 6 条、留 2 条。这个数字不是巧合，是种子与规则一起
/// 决定的；改种子或改词表时它应该跟着变，测试会立刻告诉你。
///
/// **B9 变化**：原来 msg-007 / msg-008 判不了（「社团 + 活动」两类冲突、
/// 「材料」不在词表里），msg-009 靠一个「报告」硬判成任务。规则改成
/// 「按信号强度、要能看到谁要求 / 承担了什么」之后：
/// - msg-007 有「部长要我交策划」→ 任务，正是指令里点名的那一类；
/// - msg-008 有「辅导员 + 材料 + 交到」→ 任务；
/// - msg-009 有「帮我…」这个明确的请求 → 任务；
/// - msg-001 / msg-004 仍然判不了（一条通知、一条到期提醒，没有要做的事）。
/// 这不是放宽断言，是把判错的改对：冲突情形改由
/// `type_rule_engine_test.dart` 用构造出来的句子覆盖。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 21, 9, 30);

  setUp(() {
    AppClock.use(() => fixedNow);
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  tearDown(() {
    AppClock.reset();
    AppTicker.instance.resetForTest();
    DemoTaskStore.instance.resetForTest();
    DemoInboxStore.instance.resetForTest();
    DemoCalendarStore.instance.resetForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
  });

  const List<String> highConfidenceIds = <String>[
    'msg-002',
    'msg-006',
    'msg-007',
    'msg-008',
    'msg-009',
    'msg-010',
  ];
  const List<String> lowConfidenceIds = <String>[
    'msg-001',
    'msg-004',
  ];

  group('全自动模式', () {
    test('高置信度消息自动转为清单', () async {
      final ({int drafted, int converted}) result =
          await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      expect(result.converted, 6);
      for (final String id in highConfidenceIds) {
        final Arrangement arrangement =
            ArrangementStore.instance.byMessageId(id)!;
        expect(arrangement.isActive, isTrue, reason: '$id 应当已转成安排');
        expect(arrangement.arrangementType, isNotNull);
      }
      // 类型要按规则来，不能全落成任务。
      expect(
        ArrangementStore.instance.byMessageId('msg-006')!.arrangementType,
        ArrangementType.exam,
      );
      expect(
        ArrangementStore.instance.byMessageId('msg-002')!.arrangementType,
        ArrangementType.task,
      );
    });

    test('低置信度消息仍留在待处理，并说明为什么判不了', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      final Set<String> pending = <String>{
        for (final Arrangement a in ArrangementStore.instance.pendingMessages)
          a.messageId!,
      };
      expect(pending, containsAll(lowConfidenceIds));
      expect(pending.length, 2, reason: '8 条里转了 6 条');

      for (final String id in lowConfidenceIds) {
        final AiDraft? draft = AiTakeoverStore.instance.draftOf(id);
        expect(draft, isNotNull, reason: '$id 应当有一份「判不了」的说明');
        expect(draft!.hasType, isFalse);
        expect(draft.reason, isNotEmpty);
        // 不生成 active 安排
        expect(ArrangementStore.instance.byMessageId(id)!.isActive, isFalse);
      }

      // 剩下的两条都是「原文里没有要做的事」，理由必须说清是「不做猜测」，
      // 而不是含糊地写一句「无法识别」。
      // （「两类冲突」的用例不在这批种子里了，改由 type_rule_engine_test
      //   用构造句子覆盖——种子里每一条现在都能判出确定的类型。）
      for (final String id in lowConfidenceIds) {
        expect(
          AiTakeoverStore.instance.draftOf(id)!.reason,
          contains('不做猜测'),
          reason: '$id 的说明要讲清为什么判不了',
        );
      }
    });

    test('自动转换后进入已处理二级列表', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      final Set<String> processed = <String>{
        for (final Arrangement a in ArrangementStore.instance.processedMessages)
          a.messageId!,
      };
      // 原来的 msg-003 / msg-005 已经在已处理里，加上新转的 6 条。
      expect(processed, containsAll(highConfidenceIds));
      expect(processed.length, 8);
      expect(ArrangementStore.instance.pendingMessageCount, 2);
    });

    test('清单、概览、日历同步出现', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      // 清单（任务投影）
      expect(DemoTaskStore.instance.byId('msg-002'), isNotNull);
      // 概览与清单共用 confirmedArrangements（概览只读这一处）
      expect(
        ArrangementStore.instance.confirmedArrangements
            .where((Arrangement a) => a.id == 'msg-010'),
        hasLength(1),
      );
      // 日历正式区（msg-010 有「周三前」→ 有日期）
      expect(DemoCalendarStore.instance.eventById('msg-010'), isNotNull);
      // 自动转换产出的是**正式**安排，不是日历上的虚线「AI 建议」块。
      // （种子里的两条 aiSuggestions 是 B6 迁移留下的，与这里无关。）
      expect(
        DemoCalendarStore.instance.aiSuggestionEvents
            .any((CalendarEvent e) => e.id == 'msg-010'),
        isFalse,
      );
    });

    test('来源和原文保持一致', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      final Arrangement converted =
          ArrangementStore.instance.byMessageId('msg-002')!;
      expect(converted.originalText, contains('高数作业'));
      expect(converted.messageSummary, '学习委员：高数作业明天上课前交，别忘啦');
      expect(converted.origin, isNotNull);
      expect(converted.origin!.groupName, '2024级高数A班学习交流群');
      expect(converted.origin!.sender, '李静');
      // 名称是去掉「学习委员：」之后的说法，不是全文。
      expect(converted.arrangementTitle, '高数作业明天上课前交，别忘啦');
    });

    test('同一消息不会重复生成安排', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);
      final int recordsAfterFirst = ArrangementStore.instance.all.length;

      // 再跑两遍（切模式也会触发一遍），一条都不能多。
      await AiTakeoverStore.instance.runPending();
      AiTakeoverStore.instance.setMode(AiTakeoverMode.confirm);
      AiTakeoverStore.instance.setMode(AiTakeoverMode.automatic);

      expect(ArrangementStore.instance.all.length, recordsAfterFirst);
      for (final String id in highConfidenceIds) {
        expect(
          ArrangementStore.instance.all
              .where((Arrangement a) => a.messageId == id)
              .length,
          1,
          reason: '$id 只能有一条记录',
        );
      }
    });

    test('AI 不会自动删除或永久删除消息', () async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      expect(ArrangementStore.instance.recycledCount, 0);
      expect(
        ArrangementStore.instance.messages.length,
        10,
        reason: '消息一条都不能少',
      );
      // 原来那两条已处理的消息也还在。
      expect(ArrangementStore.instance.byId('msg-005'), isNotNull);
      expect(ArrangementStore.instance.byId('msg-003'), isNotNull);
    });

    testWidgets('界面：清单里能看到 AI 自动加的那条', (WidgetTester tester) async {
      await AiTakeoverStore.instance.enable(mode: AiTakeoverMode.automatic);

      await tester.pumpWidget(const TaskFlowApp());
      await tester.pumpAndSettle();
      await openWorkbenchTab(tester, '清单');
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text('高数作业明天上课前交，别忘啦'),
        findsOneWidget,
        reason: '自动转换的结果必须真的出现在清单里',
      );
    });
  });
}
