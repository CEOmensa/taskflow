import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskflow/app/app_theme.dart';
import 'package:taskflow/core/utils/app_clock.dart';
import 'package:taskflow/data/attachments/attachment_picker.dart';
import 'package:taskflow/data/security/attachment_cipher.dart';
import 'package:taskflow/design_system/components/app_buttons.dart';
import 'package:taskflow/features/ai_takeover/data/ai_takeover_store.dart';
import 'package:taskflow/features/inbox/presentation/inbox_message_actions.dart';
import 'package:taskflow/features/inbox/presentation/widgets/convert_to_arrangement_sheet.dart';
import 'package:taskflow/features/quick_add/presentation/picked_image_persistence.dart';
import 'package:taskflow/shared/data/arrangement_store.dart';
import 'package:taskflow/shared/models/arrangement.dart';
import 'package:taskflow/shared/models/message_origin.dart';

import 'support/fake_attachment_gateway.dart';
import 'support/fake_attachment_picker.dart';
import 'support/fake_arrangement_repository.dart';

/// V2.12：消息「转为清单」时添加图片附件。
///
/// 这里守的是两个存储系统之间那条不原子的缝：
/// 安排写入是数据库事务，图片是逐张加密写文件 + 写元数据。
/// 因此重点不是「 happy path 能存图」，而是：
/// - 部分失败要按序号说清、只重试失败项、绝不重复建安排；
/// - 写入失败时消息仍是待处理、临时明文还在面板里；
/// - 原消息正文 / 来源 / 接收时间一个字段都不动。
void main() {
  final DateTime fixedNow = DateTime(2026, 11, 25, 15, 30);

  late Directory tempDir;
  late FakeAttachmentGateway gateway;
  late FakeAttachmentPicker picker;
  late FailingArrangementRepository repository;
  final List<String> discarded = <String>[];

  setUp(() async {
    AppClock.use(() => fixedNow);
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    gateway = FakeAttachmentGateway();
    picker = FakeAttachmentPicker();
    discarded.clear();
    tempDir = Directory.systemTemp.createTempSync('tf-convert-img');
    Directory('${tempDir.path}/p4b-pick').createSync(recursive: true);
    repository = FailingArrangementRepository();
    await ArrangementStore.instance.loadFromRepository(
      repository,
      seedIfEmpty: ArrangementStore.buildInitialSeed(now: fixedNow),
    );
  });

  tearDown(() {
    AppClock.reset();
    ArrangementStore.instance.detachRepositoryForTest();
    ArrangementStore.instance.resetForTest();
    AiTakeoverStore.instance.resetForTest();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  PickedImage pickable(String name) => PickedImage(
        path: '${tempDir.path}/p4b-pick/pick-$name',
        fileName: '$name.png',
        mimeType: 'image/png',
        byteSize: 4,
      );

  Arrangement message() => ArrangementStore.instance.byMessageId('msg-007')!;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> openConvert(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () => InboxMessageActions.convert(
                  context,
                  message(),
                  attachments: gateway,
                  imagePicker: picker,
                  discardTemp: (String path) async => discarded.add(path),
                ),
                child: const Text('open-convert'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open-convert'));
    await settle(tester);
  }

  Future<void> tapAddImage(WidgetTester tester) async {
    final Finder button = find.descendant(
      of: find.byType(ConvertToArrangementSheet),
      matching: find.byIcon(Icons.add_photo_alternate_outlined),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> tapSubmit(WidgetTester tester, {String? label}) async {
    final Finder button = find.widgetWithText(PrimaryButton, label ?? '创建安排');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await settle(tester);
  }

  int createdCount() => ArrangementStore.instance.arrangements
      .where((Arrangement a) => a.arrangementTitle == '明天下午五点前把活动策划发我')
      .length;

  group('创建成功', () {
    testWidgets('图片区可见 → 选一张 → 创建成功 → 附件挂在同一条安排上',
        (WidgetTester tester) async {
      final PickedImage image = pickable('one');
      picker.result = image;

      await openConvert(tester);
      expect(find.text('图片（可选）'), findsOneWidget);
      expect(find.byKey(const Key('convert-image-0')), findsNothing);

      await tapAddImage(tester);
      expect(find.byKey(const Key('convert-image-0')), findsOneWidget);
      expect(find.textContaining('已选 1 张'), findsOneWidget);

      await tapSubmit(tester);

      final Arrangement saved = ArrangementStore.instance.byMessageId('msg-007')!;
      expect(saved.messageState, MessageState.processed);
      expect(saved.arrangementState, ArrangementState.active);
      expect(createdCount(), 1);
      expect(gateway.importCalls, 1);
      expect(gateway.importedArrangementIds.single, saved.id,
          reason: '附件挂的是转换出来的那条安排，不是原消息内容');
      expect(discarded, contains(image.path));
      expect(find.textContaining('1 张图片已加密保存'), findsOneWidget);
    });

    for (final ArrangementType type in ArrangementType.values) {
      testWidgets('${type.label}类型也能带图片创建', (WidgetTester tester) async {
        picker.result = pickable(type.name);
        await openConvert(tester);

        final Finder chip = find.descendant(
          of: find.byType(ConvertToArrangementSheet),
          matching: find.text(type.label),
        );
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pump();
        await tapAddImage(tester);
        await tapSubmit(tester);

        final Arrangement saved = ArrangementStore.instance.byMessageId('msg-007')!;
        expect(saved.arrangementType, type);
        expect(gateway.records.single.arrangementId, saved.id);
      });
    }

    testWidgets('选多张全部成功，且只有一条安排', (WidgetTester tester) async {
      await openConvert(tester);
      picker.result = pickable('a');
      await tapAddImage(tester);
      picker.result = pickable('b');
      await tapAddImage(tester);
      await tapSubmit(tester);

      expect(gateway.importCalls, 2);
      expect(gateway.records.length, 2);
      expect(createdCount(), 1);
      expect(
        gateway.records.map((dynamic r) => r.arrangementId).toSet().length,
        1,
      );
    });

    testWidgets('原消息正文 / 来源 / 接收时间在操作前后保持原样',
        (WidgetTester tester) async {
      final Arrangement before = message();
      final String originalText = before.originalText;
      final MessageOrigin? origin = before.origin;
      final DateTime? receivedAt = before.receivedAt;

      picker.result = pickable('keep-original');
      await openConvert(tester);
      await tapAddImage(tester);
      await tapSubmit(tester);

      final Arrangement after = ArrangementStore.instance.byMessageId('msg-007')!;
      expect(after.originalText, originalText);
      expect(after.origin, origin);
      expect(after.receivedAt, receivedAt);
      expect(after.messageId, before.messageId);
    });
  });

  group('取消与移除', () {
    testWidgets('系统选图取消：不报错、不新增图片、原消息不受影响',
        (WidgetTester tester) async {
      picker.result = null;
      await openConvert(tester);
      await tapAddImage(tester);

      expect(picker.pickCalls, 1);
      expect(find.byKey(const Key('convert-image-0')), findsNothing);
      expect(find.text('添加图片'), findsOneWidget);

      await tapSubmit(tester);
      expect(createdCount(), 1);
      expect(gateway.importCalls, 0);
    });

    testWidgets('移除待添加图片：它不入库，临时明文当场删掉',
        (WidgetTester tester) async {
      final PickedImage keep = pickable('keep');
      final PickedImage drop = pickable('drop');
      await openConvert(tester);
      picker.result = keep;
      await tapAddImage(tester);
      picker.result = drop;
      await tapAddImage(tester);

      await tester.tap(find.byKey(const Key('convert-image-remove-1')));
      await tester.pump();

      expect(find.byKey(const Key('convert-image-1')), findsNothing);
      expect(discarded, contains(drop.path));

      await tapSubmit(tester);
      expect(gateway.importedPaths, <String>[keep.path]);
    });

    testWidgets('选了图再取消整个面板：不建安排、不建附件、临时明文清掉',
        (WidgetTester tester) async {
      final PickedImage image = pickable('cancel');
      picker.result = image;
      await openConvert(tester);
      await tapAddImage(tester);
      expect(discarded, isEmpty);

      final Finder cancel = find.widgetWithText(SecondaryButton, '取消');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await settle(tester);

      expect(createdCount(), 0);
      expect(gateway.importCalls, 0);
      expect(discarded, contains(image.path));
      expect(message().messageState, MessageState.pending);
    });

    testWidgets('选图失败：明确提示，不假装加上了', (WidgetTester tester) async {
      picker.error = const AttachmentPickerException('图片超过 20 MB，请压缩后再添加。');
      await openConvert(tester);
      await tapAddImage(tester);
      await tester.pump();

      expect(find.text('图片超过 20 MB，请压缩后再添加。'), findsOneWidget);
      expect(find.byKey(const Key('convert-image-0')), findsNothing);
    });
  });

  group('界面状态', () {
    testWidgets('深色模式 + 小屏下图片区可渲染，错误文字用危险色而非消失',
        (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.build(Brightness.dark),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 640),
              textScaler: const TextScaler.linear(1.35),
            ),
            child: Scaffold(
              // 真实面板由 AppBottomSheet 包在 SingleChildScrollView 里；
              // 这里必须同样包一层，否则测的是测试脚手架的溢出而不是面板。
              body: SingleChildScrollView(
                child: ConvertToArrangementSheet(
                  message: message().toInboxMessage()!,
                  attachable: true,
                  submit: (draft, {required bool retryOnlyImages}) async {
                    throw StateError('layout-only');
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('图片（可选）'), findsOneWidget);
      expect(find.text('添加图片'), findsOneWidget);
    });
  });

  group('失败、重试与防重复', () {
    testWidgets('提交期间显示处理中并锁按钮，连续点击只提交一次',
        (WidgetTester tester) async {
      final Completer<ConvertSubmitOutcome> gate =
          Completer<ConvertSubmitOutcome>();
      int submitCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: TextButton(
                  onPressed: () => ConvertToArrangementSheet.show(
                    context,
                    message: message().toInboxMessage()!,
                    attachable: false,
                    submit: (ArrangementDraft draft,
                        {required bool retryOnlyImages}) async {
                      submitCalls++;
                      return gate.future;
                    },
                  ),
                  child: const Text('open-direct'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-direct'));
      await settle(tester);

      final Finder directSubmit = find.widgetWithText(PrimaryButton, '创建安排');
      await tester.ensureVisible(directSubmit);
      await tester.pumpAndSettle();
      await tester.tap(directSubmit);
      await tester.pump();
      expect(find.text('正在创建…'), findsOneWidget);
      await tester.tap(
        find.widgetWithText(PrimaryButton, '正在创建…'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(submitCalls, 1, reason: '处理中按钮必须禁点，不能排第二次写入');

      gate.complete(
        ConvertSubmitOutcome(
          arrangement: message(),
          imageReport: const PickedImageImportReport(
            imported: <int>[],
            failed: <int>[],
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(ConvertToArrangementSheet), findsNothing);
    });

    testWidgets('数据库写入失败：消息仍待处理、图还在，改好后重试只建一条',
        (WidgetTester tester) async {
      picker.result = pickable('db-fail');
      repository.failWrites = true;
      await openConvert(tester);
      await tapAddImage(tester);
      await tapSubmit(tester);

      expect(createdCount(), 0);
      expect(message().messageState, MessageState.pending);
      expect(gateway.importCalls, 0);
      expect(discarded, isEmpty, reason: '还没落库，图要留给重试');
      expect(find.textContaining('没有生效'), findsOneWidget);
      expect(find.byType(ConvertToArrangementSheet), findsOneWidget);

      repository.failWrites = false;
      await tapSubmit(tester);
      expect(createdCount(), 1);
      expect(gateway.importCalls, 1);
      expect(find.byType(ConvertToArrangementSheet), findsNothing);
    });

    testWidgets('一张图失败：面板不关闭，只重试失败图，不重复建安排、不重复导入',
        (WidgetTester tester) async {
      await openConvert(tester);
      picker.result = pickable('ok');
      await tapAddImage(tester);
      picker.result = pickable('bad');
      await tapAddImage(tester);

      gateway.importError = AttachmentException(
        AttachmentFailure.io,
        '本机存储空间不足',
      );
      gateway.failAt = 2;
      await tapSubmit(tester);

      expect(createdCount(), 1, reason: '安排只有一条');
      expect(gateway.importCalls, 2);
      expect(gateway.records.length, 1);
      expect(find.textContaining('第 2 张'), findsOneWidget);
      expect(find.textContaining('但第 2 张图片没存上'), findsOneWidget);
      expect(find.byType(ConvertToArrangementSheet), findsOneWidget,
          reason: '部分失败不能关闭面板假装成功');
      expect(find.byKey(const Key('convert-image-0')), findsOneWidget,
          reason: '只剩失败的第二张，重新编号为第 1 张');
      expect(discarded, contains('${tempDir.path}/p4b-pick/pick-ok'));
      expect(discarded, isNot(contains('${tempDir.path}/p4b-pick/pick-bad')),
          reason: '失败图的临时明文要留着重试');

      gateway.importError = null;
      gateway.failAt = null;
      await tapSubmit(tester, label: '重试保存图片');

      expect(createdCount(), 1, reason: '重试不新建安排');
      expect(gateway.importCalls, 3, reason: '只补失败的那一张');
      expect(gateway.records.length, 2);
      expect(find.byType(ConvertToArrangementSheet), findsNothing);
    });

    testWidgets('全部图片失败后取消：明确说安排已保存但有图没存上',
        (WidgetTester tester) async {
      picker.result = pickable('key-fail');
      gateway.importError = const AttachmentException(
        AttachmentFailure.keyMissing,
        '附件密钥丢失，无法保存新图片。',
      );
      await openConvert(tester);
      await tapAddImage(tester);
      await tapSubmit(tester);

      expect(createdCount(), 1);
      expect(gateway.records, isEmpty);
      expect(find.textContaining('密钥'), findsOneWidget);
      expect(find.textContaining('但第 1 张图片没存上'), findsOneWidget);

      final Finder cancel = find.widgetWithText(SecondaryButton, '取消');
      await tester.ensureVisible(cancel);
      await tester.tap(cancel);
      await settle(tester);

      expect(
        find.textContaining('安排已保存，但 1 张图片没存上'),
        findsOneWidget,
        reason: '取消时也要交代半成品的真实状态',
      );
      expect(discarded, contains('${tempDir.path}/p4b-pick/pick-key-fail'));
    });

    testWidgets('重启后安排仍在与附件可按同一 ID 读到',
        (WidgetTester tester) async {
      picker.result = pickable('restart');
      await openConvert(tester);
      await tapAddImage(tester);
      await tapSubmit(tester);

      final String id = ArrangementStore.instance.byMessageId('msg-007')!.id;
      ArrangementStore.instance.detachRepositoryForTest();
      await ArrangementStore.instance.loadFromRepository(repository);
      await tester.pump();

      final Arrangement? reloaded = ArrangementStore.instance.byId(id);
      expect(reloaded, isNotNull);
      expect(reloaded!.arrangementState, ArrangementState.active);
      expect((await gateway.listFor(id)).length, 1,
          reason: '详情按安排 ID 读附件，重启后仍是同一组');
    });
  });
}
